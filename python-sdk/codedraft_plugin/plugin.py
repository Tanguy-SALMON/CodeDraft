"""
Plugin — the top-level class every plugin author instantiates.

Example::

    from codedraft_plugin import Plugin

    plugin = Plugin(name="Word Count")

    @plugin.command("wordcount.count")
    async def count(ctx, args):
        result = await ctx.buffer.get_text()
        await ctx.ui.info(f"{len(result.text.split())} words")

    plugin.run()
"""

from __future__ import annotations

import asyncio
import sys
import threading
from typing import Any, Callable, Coroutine

from .framing import FrameReader, install_stdout_guard, write_frame
from .host_proxy import CommandContext, HostProxy
from .logger import log
# Event param types are available via codedraft_plugin.types for type annotations


# ---------------------------------------------------------------------------
# Protocol constants
# ---------------------------------------------------------------------------

PROTOCOL_VERSION = "1.0"


# ---------------------------------------------------------------------------
# Plugin class
# ---------------------------------------------------------------------------

class Plugin:
    """Top-level plugin object.

    :param name: Human-readable plugin name (used in logs).
    :param version: Plugin version string (e.g. ``"1.0.0"``).
    :param description: Optional short description for the manifest.
    :param requires_capabilities: Capabilities this plugin requires from the host
        (e.g. ``["readBuffer", "applyEdits"]``).
    """

    def __init__(
        self,
        name: str,
        version: str = "1.0.0",
        description: str = "",
        requires_capabilities: list[str] | None = None,
    ) -> None:
        self.name = name
        self.version = version
        self.description = description
        self._requires_capabilities: list[str] = requires_capabilities or []

        # Handler registries
        self._commands: dict[str, Callable[..., Coroutine[Any, Any, Any]]] = {}
        self._runners: dict[str, Callable[..., Coroutine[Any, Any, Any]]] = {}
        self._event_handlers: dict[str, list[Callable[..., Coroutine[Any, Any, Any]]]] = {}

        # I/O — set in run()
        self._in_stream = sys.stdin.buffer
        self._out_stream = sys.stdout.buffer  # captured before stdout guard

        # Write serialisation lock (reader thread + async tasks both write)
        self._write_lock = threading.Lock()

        # Shutdown flag
        self._shutdown_event: asyncio.Event | None = None

        # Host capability set received during handshake
        self.host_capabilities: dict[str, Any] = {}
        # Host version string
        self.host_version: str = ""

    # ------------------------------------------------------------------
    # Decorator API
    # ------------------------------------------------------------------

    def command(self, command_id: str):
        """Register an async handler for *command_id*.

        The decorated function receives ``(ctx: CommandContext, args: dict)``.
        """
        def decorator(fn: Callable[..., Coroutine[Any, Any, Any]]):
            self._commands[command_id] = fn
            return fn
        return decorator

    def runner(self, syntax_name: str):
        """Register an async runner for files whose syntax matches *syntax_name*.

        The decorated function receives ``(ctx: CommandContext)``.
        """
        def decorator(fn: Callable[..., Coroutine[Any, Any, Any]]):
            self._runners[syntax_name] = fn
            return fn
        return decorator

    def on_event(self, event: str):
        """Register an async handler for a host notification event.

        *event* is one of:
        - ``"didChangeTextDocument"``
        - ``"didChangeSelection"``
        - ``"didSaveTextDocument"``
        """
        def decorator(fn: Callable[..., Coroutine[Any, Any, Any]]):
            self._event_handlers.setdefault(event, []).append(fn)
            return fn
        return decorator

    # ------------------------------------------------------------------
    # Entry point
    # ------------------------------------------------------------------

    def run(
        self,
        in_stream=None,
        out_stream=None,
    ) -> None:
        """Block and run the plugin's stdio loop.

        Installs the stdout guard, performs the handshake, then dispatches
        messages until the host sends ``shutdown`` or stdin closes.

        :param in_stream: Override for reading (defaults to ``sys.stdin.buffer``).
        :param out_stream: Override for writing (defaults to the real stdout buffer,
            captured before the guard installs).
        """
        # Capture the real stdout buffer before the guard kills sys.stdout.
        real_out = out_stream if out_stream is not None else sys.stdout.buffer
        self._out_stream = real_out

        if in_stream is not None:
            self._in_stream = in_stream

        # Guard stdout against accidental text writes.
        install_stdout_guard()

        log(f"Plugin '{self.name}' starting up")
        asyncio.run(self._async_main())
        log(f"Plugin '{self.name}' exited cleanly")

    # ------------------------------------------------------------------
    # Async internals
    # ------------------------------------------------------------------

    async def _async_main(self) -> None:
        self._shutdown_event = asyncio.Event()
        loop = asyncio.get_running_loop()

        # Message queue: the blocking reader daemon thread pushes frames here;
        # the async loop drains them.  A sentinel value of None signals EOF/shutdown.
        msg_queue: asyncio.Queue[dict[str, Any] | None] = asyncio.Queue()

        reader = FrameReader(self._in_stream)
        proxy = HostProxy(self._out_stream, self._write_lock)
        proxy.attach_loop(loop)

        # ------------------------------------------------------------------
        # Synchronous handshake — must complete before starting the loop.
        # ------------------------------------------------------------------

        # Read the first frame (blocking) — must be "initialize".
        init_msg = reader.read_one()
        if init_msg is None:
            log("stdin closed before initialize — aborting", level="ERROR")
            return
        if init_msg.get("method") != "initialize":
            log(
                f"Expected 'initialize', got {init_msg.get('method')!r} — aborting",
                level="ERROR",
            )
            return

        params = init_msg.get("params", {})
        self.host_version = params.get("hostVersion", "")
        self.host_capabilities = params.get("capabilities", {})
        log(
            f"Handshake: hostVersion={self.host_version!r} "
            f"caps={self.host_capabilities}"
        )

        # Build the contributes map from registered handlers.
        contributes: dict[str, Any] = {}
        if self._commands:
            contributes["commands"] = list(self._commands.keys())
        if self._runners:
            contributes["runners"] = list(self._runners.keys())
        if self._requires_capabilities:
            contributes["requiresCapabilities"] = self._requires_capabilities

        init_reply: dict[str, Any] = {
            "jsonrpc": "2.0",
            "id": init_msg["id"],
            "result": {
                "protocolVersion": PROTOCOL_VERSION,
                "contributes": contributes,
            },
        }
        with self._write_lock:
            write_frame(init_reply, self._out_stream)
        log("Sent initialize reply")

        # Read the next frame (blocking) — should be "initialized" notification.
        initialized_msg = reader.read_one()
        if initialized_msg is None or initialized_msg.get("method") != "initialized":
            log(
                f"Expected 'initialized' notification, got {initialized_msg!r}",
                level="WARN",
            )
            # Non-fatal — if it's a real message, push it to the queue.
            if initialized_msg is not None:
                msg_queue.put_nowait(initialized_msg)

        log("Handshake complete — entering message loop")

        # ------------------------------------------------------------------
        # Start the daemon reader thread.
        # It blocks on read_one() and pushes frames onto msg_queue.
        # Being a daemon thread, it is killed automatically when the process
        # exits — we never need to join it.
        # ------------------------------------------------------------------
        _loop_done = threading.Event()

        def _reader_thread_fn() -> None:
            try:
                while True:
                    msg = reader.read_one()
                    if _loop_done.is_set():
                        break  # loop already shut down — discard
                    try:
                        loop.call_soon_threadsafe(msg_queue.put_nowait, msg)
                    except RuntimeError:
                        break  # loop closed between check and call
                    if msg is None:
                        break
            except Exception as exc:
                if not _loop_done.is_set():
                    log(f"Reader thread error: {exc}", level="ERROR")
                    try:
                        loop.call_soon_threadsafe(msg_queue.put_nowait, None)
                    except RuntimeError:
                        pass

        t = threading.Thread(target=_reader_thread_fn, daemon=True, name="plugin-io")
        t.start()

        # ------------------------------------------------------------------
        # Async message dispatch loop.
        # ------------------------------------------------------------------
        while True:
            msg = await msg_queue.get()
            if msg is None:
                log("stdin closed — initiating shutdown")
                self._shutdown_event.set()
                break
            await self._dispatch(msg, proxy)
            if self._shutdown_event.is_set():
                break

        _loop_done.set()  # signal the reader thread to stop posting to the loop
        proxy.cancel_all()
        log("Shutdown complete")

    async def _reader_loop(self, reader: FrameReader, proxy: HostProxy) -> None:
        """Unused stub — kept for API stability."""
        pass  # pragma: no cover

    async def _dispatch(self, msg: dict[str, Any], proxy: HostProxy) -> None:
        """Route an incoming message to the right handler."""
        msg_id = msg.get("id")
        method = msg.get("method")

        # JSON-RPC response (reply to a plugin→host request)
        if method is None and msg_id is not None:
            proxy.deliver_response(msg)
            return

        # Notification or request from host
        if method == "shutdown":
            log("Received shutdown notification")
            self._shutdown_event.set()
            return

        if method == "command/execute":
            asyncio.create_task(
                self._handle_command(msg, proxy), name=f"cmd-{msg_id}"
            )
            return

        if method == "runner/run":
            asyncio.create_task(
                self._handle_runner(msg, proxy), name=f"run-{msg_id}"
            )
            return

        if method in (
            "event/didChangeTextDocument",
            "event/didChangeSelection",
            "event/didSaveTextDocument",
        ):
            asyncio.create_task(
                self._handle_event(method, msg), name=f"evt-{method}"
            )
            return

        log(f"Unknown method {method!r} — ignoring", level="WARN")

    async def _handle_command(self, msg: dict[str, Any], proxy: HostProxy) -> None:
        msg_id = msg.get("id")
        params = msg.get("params", {})
        command_id: str = params.get("commandId", "")
        args: dict[str, Any] = params.get("args") or {}

        handler = self._commands.get(command_id)
        if handler is None:
            log(f"No handler for command {command_id!r}", level="WARN")
            self._send_error(
                msg_id, -32601, f"Unknown command: {command_id}"
            )
            return

        ctx = CommandContext(proxy, document_uri=args.get("uri", ""))
        try:
            result = await handler(ctx, args)
        except Exception as exc:
            log(f"Command {command_id!r} raised: {exc}", level="ERROR")
            self._send_error(msg_id, -32000, str(exc))
            return

        if msg_id is not None:
            self._send_result(msg_id, result)

    async def _handle_runner(self, msg: dict[str, Any], proxy: HostProxy) -> None:
        msg_id = msg.get("id")
        params = msg.get("params", {})
        document_uri: str = params.get("documentUri", "")
        syntax_name: str = params.get("syntaxName", "")

        handler = self._runners.get(syntax_name)
        if handler is None:
            # Fall back to a wildcard runner if any
            handler = self._runners.get("*")
        if handler is None:
            log(f"No runner for syntax {syntax_name!r}", level="WARN")
            self._send_error(msg_id, -32601, f"No runner for syntax: {syntax_name}")
            return

        ctx = CommandContext(proxy, document_uri=document_uri, syntax_name=syntax_name)
        try:
            result = await handler(ctx)
        except Exception as exc:
            log(f"Runner for {syntax_name!r} raised: {exc}", level="ERROR")
            self._send_error(msg_id, -32000, str(exc))
            return

        if msg_id is not None:
            self._send_result(msg_id, result)

    async def _handle_event(self, method: str, msg: dict[str, Any]) -> None:
        # Strip the "event/" prefix for the handler lookup key.
        event_name = method.removeprefix("event/")
        handlers = self._event_handlers.get(event_name, [])
        params = msg.get("params", {})
        for handler in handlers:
            try:
                await handler(params)
            except Exception as exc:
                log(f"Event handler for {event_name!r} raised: {exc}", level="ERROR")

    # ------------------------------------------------------------------
    # Response helpers
    # ------------------------------------------------------------------

    def _send_result(self, req_id: Any, result: Any) -> None:
        reply: dict[str, Any] = {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": result if result is not None else {},
        }
        with self._write_lock:
            write_frame(reply, self._out_stream)

    def _send_error(self, req_id: Any, code: int, message: str) -> None:
        if req_id is None:
            return  # can't reply to a notification
        reply: dict[str, Any] = {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": code, "message": message},
        }
        with self._write_lock:
            write_frame(reply, self._out_stream)
