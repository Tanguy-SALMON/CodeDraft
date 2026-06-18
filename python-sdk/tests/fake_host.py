"""
FakeHost — a synchronous test driver that speaks the CodeDraft plugin protocol
to a real plugin subprocess.

Usage::

    with FakeHost(["python3", "main.py"]) as host:
        host.do_handshake(plugin_name="Echo")
        reply = host.send_command("echo.say", {"text": "hello"})
        # Pump until the plugin calls ui/showMessage
        call = host.expect_request("ui/showMessage")
        host.reply_ok(call["id"], {})
"""

from __future__ import annotations

import json
import subprocess
import sys
import threading
from typing import Any

# ---------------------------------------------------------------------------
# Framing helpers (duplicated here so tests have zero SDK dep)
# ---------------------------------------------------------------------------

_HEADER_SEP = b"\r\n\r\n"


def _encode_frame(msg: dict[str, Any]) -> bytes:
    body = json.dumps(msg, ensure_ascii=False).encode("utf-8")
    header = f"Content-Length: {len(body)}\r\n\r\n".encode("ascii")
    return header + body


def _read_frame(stream) -> dict[str, Any] | None:
    """Read one LSP frame from *stream* (blocking).  Returns None on EOF."""
    buf = bytearray()
    while True:
        chunk = stream.read(1)
        if not chunk:
            return None
        buf.extend(chunk)
        sep_idx = buf.find(_HEADER_SEP)
        if sep_idx == -1:
            continue
        header_bytes = bytes(buf[:sep_idx])
        body_start = sep_idx + len(_HEADER_SEP)
        content_length: int | None = None
        for line in header_bytes.split(b"\r\n"):
            if line.lower().startswith(b"content-length:"):
                content_length = int(line.split(b":", 1)[1].strip())
        if content_length is None:
            raise ValueError(f"Missing Content-Length: {header_bytes!r}")
        # Read remaining body bytes
        while len(buf) - body_start < content_length:
            more = stream.read(content_length - (len(buf) - body_start))
            if not more:
                return None
            buf.extend(more)
        body = bytes(buf[body_start : body_start + content_length])
        return json.loads(body.decode("utf-8"))


# ---------------------------------------------------------------------------
# FakeHost
# ---------------------------------------------------------------------------

class FakeHost:
    """Drives a plugin subprocess for testing.

    Starts the subprocess, performs the protocol handshake, and provides
    methods to send requests, receive incoming plugin→host requests, and reply.
    """

    def __init__(self, cmd: list[str], timeout: float = 10.0) -> None:
        self._cmd = cmd
        self._timeout = timeout
        self._proc: subprocess.Popen | None = None
        self._id_counter = 0
        # Incoming messages from plugin (plugin→host requests + RPC results)
        self._inbox: list[dict[str, Any]] = []
        self._inbox_cv = threading.Condition()
        self._reader_thread: threading.Thread | None = None
        self._stderr_thread: threading.Thread | None = None

    # ------------------------------------------------------------------
    # Context manager
    # ------------------------------------------------------------------

    def __enter__(self) -> "FakeHost":
        self._proc = subprocess.Popen(
            self._cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        # Background thread: read plugin stdout into inbox
        self._reader_thread = threading.Thread(
            target=self._reader_loop, daemon=True, name="fake-host-reader"
        )
        self._reader_thread.start()
        # Background thread: drain stderr to our stderr (so test output is visible)
        self._stderr_thread = threading.Thread(
            target=self._stderr_drain, daemon=True, name="fake-host-stderr"
        )
        self._stderr_thread.start()
        return self

    def __exit__(self, *_) -> None:
        if self._proc:
            try:
                self._proc.stdin.close()
            except Exception:
                pass
            try:
                self._proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self._proc.kill()

    # ------------------------------------------------------------------
    # Background reader
    # ------------------------------------------------------------------

    def _reader_loop(self) -> None:
        assert self._proc is not None
        while True:
            try:
                msg = _read_frame(self._proc.stdout)
            except Exception as exc:
                sys.stderr.write(f"[fake-host reader error] {exc}\n")
                break
            if msg is None:
                break
            with self._inbox_cv:
                self._inbox.append(msg)
                self._inbox_cv.notify_all()

    def _stderr_drain(self) -> None:
        assert self._proc is not None
        for line in self._proc.stderr:
            sys.stderr.buffer.write(b"[plugin stderr] " + line)
            sys.stderr.buffer.flush()

    # ------------------------------------------------------------------
    # Send helpers
    # ------------------------------------------------------------------

    def _next_id(self) -> int:
        self._id_counter += 1
        return self._id_counter

    def send_msg(self, msg: dict[str, Any]) -> None:
        """Write a raw framed message to the plugin's stdin."""
        assert self._proc is not None
        frame = _encode_frame(msg)
        self._proc.stdin.write(frame)
        self._proc.stdin.flush()

    def send_request(self, method: str, params: Any = None) -> int:
        """Send a JSON-RPC request; return its id."""
        req_id = self._next_id()
        self.send_msg({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params or {}})
        return req_id

    def send_notification(self, method: str, params: Any = None) -> None:
        """Send a JSON-RPC notification (no id, no reply expected)."""
        self.send_msg({"jsonrpc": "2.0", "method": method, "params": params or {}})

    def reply_ok(self, req_id: int, result: Any) -> None:
        """Send a successful reply to a plugin→host request."""
        self.send_msg({"jsonrpc": "2.0", "id": req_id, "result": result})

    def reply_error(self, req_id: int, code: int, message: str) -> None:
        """Send an error reply to a plugin→host request."""
        self.send_msg({
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": code, "message": message},
        })

    # ------------------------------------------------------------------
    # Receive helpers
    # ------------------------------------------------------------------

    def expect_message(
        self,
        predicate=None,
        timeout: float | None = None,
    ) -> dict[str, Any]:
        """Block until an inbox message satisfies *predicate* (or any message if None).

        Raises TimeoutError if nothing arrives in time.
        """
        deadline = (timeout or self._timeout)
        with self._inbox_cv:
            import time
            t0 = time.monotonic()
            while True:
                for i, msg in enumerate(self._inbox):
                    if predicate is None or predicate(msg):
                        del self._inbox[i]
                        return msg
                elapsed = time.monotonic() - t0
                remaining = deadline - elapsed
                if remaining <= 0:
                    raise TimeoutError(
                        f"No matching message in {deadline}s. "
                        f"Inbox: {self._inbox!r}"
                    )
                self._inbox_cv.wait(timeout=min(remaining, 0.1))

    def expect_result(self, req_id: int, timeout: float | None = None) -> Any:
        """Wait for the JSON-RPC result for *req_id*."""
        msg = self.expect_message(
            predicate=lambda m: m.get("id") == req_id and "result" in m,
            timeout=timeout,
        )
        return msg["result"]

    def expect_request(self, method: str, timeout: float | None = None) -> dict[str, Any]:
        """Wait for the plugin to send a request with the given *method*."""
        return self.expect_message(
            predicate=lambda m: m.get("method") == method,
            timeout=timeout,
        )

    # ------------------------------------------------------------------
    # High-level helpers
    # ------------------------------------------------------------------

    def do_handshake(self, plugin_name: str = "TestPlugin") -> dict[str, Any]:
        """Perform the full initialize / initialized handshake.

        Returns the plugin's initialize result dict.
        """
        req_id = self.send_request(
            "initialize",
            {
                "protocolVersion": "1.0",
                "hostVersion": "1.0.0-test",
                "capabilities": {"readBuffer": True, "applyEdits": True},
            },
        )
        result = self.expect_result(req_id)
        # Send initialized notification
        self.send_notification("initialized", {})
        return result

    def send_command(
        self, command_id: str, args: dict[str, Any] | None = None
    ) -> int:
        """Send a command/execute request. Returns the request id."""
        return self.send_request(
            "command/execute",
            {"commandId": command_id, "args": args or {}},
        )

    def send_shutdown(self) -> None:
        """Send the shutdown notification."""
        self.send_notification("shutdown")
