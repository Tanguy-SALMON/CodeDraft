#!/usr/bin/env python3
"""
Standalone test harness for the CodeDraft plugin SDK.

Run with:  python3 run_tests.py
       or: python3 -m pytest run_tests.py (requires pytest installed)

Tests cover:
  - LSP frame reader: partial reads, multiple frames in one buffer,
    frames whose body contains \\r\\n\\r\\n, unicode/emoji payloads.
  - Stdout guard: no accidental stdout writes.
  - Full handshake with a real plugin subprocess.
  - command/execute routing (echo plugin, wordcount plugin).
  - Plugin→host request/response cycle (buffer/getText, ui/showMessage).
  - Stale-version handling (buffer/applyEdit returns applied:false).
  - Graceful shutdown on 'shutdown' notification.
  - Graceful shutdown on stdin EOF.
"""

from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import textwrap
import threading
import time
import unittest

# ---------------------------------------------------------------------------
# Path setup — make SDK importable
# ---------------------------------------------------------------------------
_HERE = os.path.dirname(os.path.abspath(__file__))
_SDK = os.path.join(_HERE, "..")
_EXAMPLES = os.path.join(_HERE, "..", "..", "examples")
if _SDK not in sys.path:
    sys.path.insert(0, _SDK)
if _EXAMPLES not in sys.path:
    sys.path.insert(0, _EXAMPLES)

from fake_host import FakeHost, _encode_frame, _read_frame
from codedraft_plugin.framing import FrameReader, write_frame


# ---------------------------------------------------------------------------
# Helper: build a plugin process command
# ---------------------------------------------------------------------------
_PYTHON = sys.executable


def _plugin_cmd(subdir: str) -> list[str]:
    plugin_main = os.path.join(_EXAMPLES, subdir, "main.py")
    return [_PYTHON, plugin_main]


# ---------------------------------------------------------------------------
# Unit tests — FrameReader
# ---------------------------------------------------------------------------

class TestFrameReader(unittest.TestCase):
    """Tests for the LSP frame reader in isolation (no subprocess)."""

    def _stream(self, data: bytes) -> io.BytesIO:
        return io.BytesIO(data)

    def _encode_one(self, payload: dict) -> bytes:
        return _encode_frame(payload)

    # ------------------------------------------------------------------
    # Basic round-trip
    # ------------------------------------------------------------------

    def test_single_frame(self):
        msg = {"jsonrpc": "2.0", "method": "ping", "params": {}}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        result = reader.read_one()
        self.assertEqual(result, msg)

    def test_empty_after_single(self):
        msg = {"id": 1, "result": "ok"}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        reader.read_one()  # consume
        result = reader.read_one()  # EOF
        self.assertIsNone(result)

    # ------------------------------------------------------------------
    # Multiple frames concatenated in one buffer
    # ------------------------------------------------------------------

    def test_two_frames_concatenated(self):
        m1 = {"id": 1, "method": "a"}
        m2 = {"id": 2, "method": "b"}
        raw = self._encode_one(m1) + self._encode_one(m2)
        reader = FrameReader(self._stream(raw))
        self.assertEqual(reader.read_one(), m1)
        self.assertEqual(reader.read_one(), m2)
        self.assertIsNone(reader.read_one())

    def test_many_frames_concatenated(self):
        msgs = [{"id": i, "data": "x" * i} for i in range(20)]
        raw = b"".join(self._encode_one(m) for m in msgs)
        reader = FrameReader(self._stream(raw))
        for expected in msgs:
            self.assertEqual(reader.read_one(), expected)

    # ------------------------------------------------------------------
    # Partial reads — small chunk size forces re-assembly
    # ------------------------------------------------------------------

    def test_single_frame_small_chunks(self):
        msg = {"jsonrpc": "2.0", "id": 99, "result": {"ok": True}}
        raw = self._encode_one(msg)
        # Feed 3 bytes at a time
        reader = FrameReader(self._stream(raw), chunk_size=3)
        result = reader.read_one()
        self.assertEqual(result, msg)

    def test_two_frames_tiny_chunks(self):
        m1 = {"a": 1}
        m2 = {"b": 2}
        raw = self._encode_one(m1) + self._encode_one(m2)
        reader = FrameReader(self._stream(raw), chunk_size=1)
        self.assertEqual(reader.read_one(), m1)
        self.assertEqual(reader.read_one(), m2)

    # ------------------------------------------------------------------
    # Frame body contains \r\n\r\n (the separator bytes)
    # ------------------------------------------------------------------

    def test_body_contains_separator_bytes(self):
        """Body that includes the literal framing separator must not confuse the reader."""
        # A JSON string whose value contains \r\n\r\n
        msg = {"text": "before\r\n\r\nafter", "nested": {"also": "fine\r\n\r\n"}}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        result = reader.read_one()
        self.assertEqual(result["text"], "before\r\n\r\nafter")
        self.assertEqual(result["nested"]["also"], "fine\r\n\r\n")

    def test_body_starts_with_separator(self):
        msg = {"x": "\r\n\r\nleading"}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        self.assertEqual(reader.read_one(), msg)

    # ------------------------------------------------------------------
    # Unicode and emoji payloads
    # ------------------------------------------------------------------

    def test_unicode_body(self):
        msg = {"text": "こんにちは世界 — héllo wörld"}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        self.assertEqual(reader.read_one(), msg)

    def test_emoji_body(self):
        msg = {"emoji": "🎉✨🚀💡🍄", "count": 5}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        self.assertEqual(reader.read_one(), msg)

    def test_mixed_unicode_and_separator(self):
        """Body with both emoji and the \\r\\n\\r\\n separator."""
        msg = {"text": "🍄\r\n\r\n🎉", "val": 42}
        raw = self._encode_one(msg)
        reader = FrameReader(self._stream(raw))
        self.assertEqual(reader.read_one(), msg)

    # ------------------------------------------------------------------
    # Iterator protocol
    # ------------------------------------------------------------------

    def test_iterator(self):
        msgs = [{"i": i} for i in range(5)]
        raw = b"".join(self._encode_one(m) for m in msgs)
        reader = FrameReader(self._stream(raw))
        collected = list(reader)
        self.assertEqual(collected, msgs)

    # ------------------------------------------------------------------
    # write_frame round-trip
    # ------------------------------------------------------------------

    def test_write_read_roundtrip(self):
        buf = io.BytesIO()
        original = {"method": "test", "params": {"key": "val\r\n\r\n🔥"}}
        write_frame(original, buf)
        buf.seek(0)
        reader = FrameReader(buf)
        result = reader.read_one()
        self.assertEqual(result, original)


# ---------------------------------------------------------------------------
# Unit test — stdout guard
# ---------------------------------------------------------------------------

class TestStdoutGuard(unittest.TestCase):

    def test_guard_raises_on_write(self):
        from codedraft_plugin.framing import _StdoutGuard
        guard = _StdoutGuard()
        with self.assertRaises(RuntimeError) as ctx:
            guard.write("oops")
        self.assertIn("stdout is the protocol channel", str(ctx.exception))

    def test_guard_raises_on_fileno(self):
        from codedraft_plugin.framing import _StdoutGuard
        guard = _StdoutGuard()
        with self.assertRaises(RuntimeError):
            guard.fileno()


# ---------------------------------------------------------------------------
# Integration tests — echo plugin subprocess
# ---------------------------------------------------------------------------

class TestEchoPlugin(unittest.TestCase):
    """Runs the echo/main.py plugin as a real subprocess."""

    def test_handshake_returns_protocol_version(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            result = host.do_handshake()
            self.assertEqual(result["protocolVersion"], "1.0")

    def test_handshake_contributes_echo_command(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            result = host.do_handshake()
            commands = result["contributes"].get("commands", [])
            self.assertIn("echo.say", commands)

    def test_echo_say_shows_message(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            host.do_handshake()
            cmd_id = host.send_command("echo.say", {"text": "hello world"})
            # Plugin should call ui/showMessage
            req = host.expect_request("ui/showMessage")
            self.assertEqual(req["params"]["text"], "hello world")
            self.assertEqual(req["params"]["level"], "info")
            # Reply so plugin can complete
            host.reply_ok(req["id"], {})
            # Wait for the command result
            result = host.expect_result(cmd_id)
            self.assertIsNotNone(result)

    def test_echo_say_default_text(self):
        """When no 'text' arg is provided, a default message is shown."""
        with FakeHost(_plugin_cmd("echo")) as host:
            host.do_handshake()
            cmd_id = host.send_command("echo.say", {})
            req = host.expect_request("ui/showMessage")
            self.assertIn("no text provided", req["params"]["text"])
            host.reply_ok(req["id"], {})
            host.expect_result(cmd_id)

    def test_shutdown_notification(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            host.do_handshake()
            host.send_shutdown()
            # Plugin should exit cleanly within timeout
            assert host._proc is not None
            host._proc.wait(timeout=5)
            self.assertEqual(host._proc.returncode, 0)

    def test_stdin_eof_causes_clean_exit(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            host.do_handshake()
            # Close stdin — plugin should detect EOF and exit
            host._proc.stdin.close()
            host._proc.wait(timeout=5)
            self.assertEqual(host._proc.returncode, 0)

    def test_unknown_command_returns_error(self):
        with FakeHost(_plugin_cmd("echo")) as host:
            host.do_handshake()
            req_id = host.send_request(
                "command/execute",
                {"commandId": "nonexistent.cmd", "args": {}},
            )
            msg = host.expect_message(
                predicate=lambda m: m.get("id") == req_id and "error" in m
            )
            self.assertIn("Unknown command", msg["error"]["message"])


# ---------------------------------------------------------------------------
# Integration tests — wordcount plugin subprocess
# ---------------------------------------------------------------------------

class TestWordCountPlugin(unittest.TestCase):
    """Runs the wordcount/main.py plugin as a real subprocess."""

    _SAMPLE_TEXT = "Hello world\nThis is a test\nThree lines here"

    def test_handshake_contributes_wordcount_command(self):
        with FakeHost(_plugin_cmd("wordcount")) as host:
            result = host.do_handshake()
            commands = result["contributes"].get("commands", [])
            self.assertIn("wordcount.count", commands)

    def test_handshake_requires_readbuffer(self):
        with FakeHost(_plugin_cmd("wordcount")) as host:
            result = host.do_handshake()
            caps = result["contributes"].get("requiresCapabilities", [])
            self.assertIn("readBuffer", caps)

    def test_wordcount_fetches_buffer_and_shows_stats(self):
        with FakeHost(_plugin_cmd("wordcount")) as host:
            host.do_handshake()
            cmd_id = host.send_command("wordcount.count", {})

            # Plugin should call buffer/getText
            get_text_req = host.expect_request("buffer/getText")
            host.reply_ok(get_text_req["id"], {
                "text": self._SAMPLE_TEXT,
                "version": 1,
            })

            # Plugin should call ui/showMessage with stats
            show_msg_req = host.expect_request("ui/showMessage")
            text = show_msg_req["params"]["text"]
            # Should contain word, char, line counts
            self.assertIn("9", text)   # 9 words
            host.reply_ok(show_msg_req["id"], {})

            host.expect_result(cmd_id)

    def test_wordcount_empty_document(self):
        with FakeHost(_plugin_cmd("wordcount")) as host:
            host.do_handshake()
            cmd_id = host.send_command("wordcount.count", {})

            get_text_req = host.expect_request("buffer/getText")
            host.reply_ok(get_text_req["id"], {"text": "", "version": 1})

            show_msg_req = host.expect_request("ui/showMessage")
            text = show_msg_req["params"]["text"]
            self.assertIn("0", text)  # 0 words
            host.reply_ok(show_msg_req["id"], {})
            host.expect_result(cmd_id)


# ---------------------------------------------------------------------------
# Integration tests — framing stress (via a synthetic plugin)
# ---------------------------------------------------------------------------

def _stress_plugin_src() -> str:
    """Return the stress plugin source with the absolute SDK path baked in."""
    return textwrap.dedent(f"""\
        import sys
        sys.path.insert(0, {_SDK!r})
        from codedraft_plugin import Plugin, log

        plugin = Plugin(name="StressTest")

        @plugin.command("stress.echo")
        async def stress_echo(ctx, args):
            msg = args.get("msg", "")
            await ctx.ui.info(msg)

        plugin.run()
    """)


class TestFramingStress(unittest.TestCase):
    """Stress tests: large frames, unicode, separator-bytes in body."""

    def _make_temp_plugin(self) -> str:
        import tempfile
        tmp = tempfile.NamedTemporaryFile(
            mode="w", suffix=".py", delete=False
        )
        tmp.write(_stress_plugin_src())
        tmp.close()
        return tmp.name

    def test_large_unicode_frame(self):
        """Send a command with a 50KB unicode payload."""
        plugin_path = self._make_temp_plugin()
        try:
            with FakeHost([_PYTHON, plugin_path]) as host:
                host.do_handshake()
                big_text = "こんにちは🎉" * 5000  # ~50KB encoded
                cmd_id = host.send_command("stress.echo", {"msg": big_text})
                req = host.expect_request("ui/showMessage")
                self.assertEqual(req["params"]["text"], big_text)
                host.reply_ok(req["id"], {})
                host.expect_result(cmd_id)
        finally:
            os.unlink(plugin_path)

    def test_frame_body_with_separator_bytes(self):
        """Body payload contains \\r\\n\\r\\n — framing must not be confused."""
        plugin_path = self._make_temp_plugin()
        try:
            with FakeHost([_PYTHON, plugin_path]) as host:
                host.do_handshake()
                tricky = "A\r\n\r\nB\r\n\r\nC"
                cmd_id = host.send_command("stress.echo", {"msg": tricky})
                req = host.expect_request("ui/showMessage")
                self.assertEqual(req["params"]["text"], tricky)
                host.reply_ok(req["id"], {})
                host.expect_result(cmd_id)
        finally:
            os.unlink(plugin_path)

    def test_multiple_sequential_commands(self):
        """Send 10 sequential commands; all must complete in order."""
        plugin_path = self._make_temp_plugin()
        try:
            with FakeHost([_PYTHON, plugin_path]) as host:
                host.do_handshake()
                for i in range(10):
                    msg = f"message-{i}-{'🚀' * (i + 1)}"
                    cmd_id = host.send_command("stress.echo", {"msg": msg})
                    req = host.expect_request("ui/showMessage")
                    self.assertEqual(req["params"]["text"], msg)
                    host.reply_ok(req["id"], {})
                    host.expect_result(cmd_id)
        finally:
            os.unlink(plugin_path)


# ---------------------------------------------------------------------------
# Integration test — stale version on applyEdit
# ---------------------------------------------------------------------------

def _edit_plugin_src() -> str:
    """Return the edit plugin source with absolute SDK path."""
    return textwrap.dedent(f"""\
        import sys
        sys.path.insert(0, {_SDK!r})
        from codedraft_plugin import Plugin, TextEdit, Range, Position, log

        plugin = Plugin(name="EditPlugin", requires_capabilities=["applyEdits", "readBuffer"])

        @plugin.command("edit.insertHello")
        async def insert_hello(ctx, args):
            result = await ctx.buffer.get_text()
            edit = TextEdit(
                range=Range(Position(0, 0), Position(0, 0)),
                new_text="Hello "
            )
            apply = await ctx.buffer.apply_edit(result.version, [edit])
            if apply.applied:
                await ctx.ui.info("Edit applied!")
            else:
                await ctx.ui.warn("Stale version — edit not applied")

        plugin.run()
    """)


class TestApplyEditStaleVersion(unittest.TestCase):

    def _make_temp_plugin(self, src: str) -> str:
        import tempfile
        tmp = tempfile.NamedTemporaryFile(mode="w", suffix=".py", delete=False)
        tmp.write(src)
        tmp.close()
        return tmp.name

    def test_edit_applied_true(self):
        plugin_path = self._make_temp_plugin(_edit_plugin_src())
        try:
            with FakeHost([_PYTHON, plugin_path]) as host:
                host.do_handshake()
                cmd_id = host.send_command("edit.insertHello", {})
                # Reply to buffer/getText
                get_req = host.expect_request("buffer/getText")
                host.reply_ok(get_req["id"], {"text": "world", "version": 7})
                # Reply to buffer/applyEdit — success
                apply_req = host.expect_request("buffer/applyEdit")
                self.assertEqual(apply_req["params"]["version"], 7)
                host.reply_ok(apply_req["id"], {"applied": True})
                # Plugin shows "Edit applied!"
                show_req = host.expect_request("ui/showMessage")
                self.assertIn("applied", show_req["params"]["text"])
                self.assertEqual(show_req["params"]["level"], "info")
                host.reply_ok(show_req["id"], {})
                host.expect_result(cmd_id)
        finally:
            os.unlink(plugin_path)

    def test_edit_stale_version(self):
        plugin_path = self._make_temp_plugin(_edit_plugin_src())
        try:
            with FakeHost([_PYTHON, plugin_path]) as host:
                host.do_handshake()
                cmd_id = host.send_command("edit.insertHello", {})
                get_req = host.expect_request("buffer/getText")
                host.reply_ok(get_req["id"], {"text": "world", "version": 3})
                apply_req = host.expect_request("buffer/applyEdit")
                # Return stale
                host.reply_ok(apply_req["id"], {"applied": False})
                show_req = host.expect_request("ui/showMessage")
                self.assertIn("Stale", show_req["params"]["text"])
                self.assertEqual(show_req["params"]["level"], "warn")
                host.reply_ok(show_req["id"], {})
                host.expect_result(cmd_id)
        finally:
            os.unlink(plugin_path)


# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

def main() -> int:
    loader = unittest.TestLoader()
    suite = loader.loadTestsFromModule(sys.modules[__name__])
    runner = unittest.TextTestRunner(verbosity=2, stream=sys.stderr)
    result = runner.run(suite)
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
