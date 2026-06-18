"""
HostProxy — thin async façade for plugin → host JSON-RPC requests.

All public methods correspond to the host-side capabilities described in the
CodeDraft plugin wire protocol.  Each call sends a JSON-RPC request, registers
a Future, and awaits the reply.  Responses are routed back here by Plugin._loop
when it receives a JSON-RPC result frame.
"""

from __future__ import annotations

import asyncio
import threading
from typing import Any, BinaryIO

from .framing import write_frame
from .logger import log
from .types import (
    ApplyEditResult,
    DocumentInfo,
    GetTextResult,
    Range,
    TextEdit,
)


class HostProxy:
    """Async proxy for all plugin → host requests.

    Call :meth:`BufferProxy` / :meth:`UIProxy` / etc. via the *ctx* object
    passed into every command / runner handler.

    Do not instantiate directly — Plugin creates one instance and hands a
    reference to the context object.
    """

    def __init__(self, out_stream: BinaryIO, write_lock: threading.Lock) -> None:
        self._out = out_stream
        self._lock = write_lock          # serialise concurrent writes
        self._id_counter = 0
        self._pending: dict[int, asyncio.Future[Any]] = {}
        self._loop: asyncio.AbstractEventLoop | None = None

    # ------------------------------------------------------------------
    # Internal plumbing
    # ------------------------------------------------------------------

    def attach_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        """Called by Plugin once the event loop is running."""
        self._loop = loop

    def _next_id(self) -> int:
        self._id_counter += 1
        return self._id_counter

    def _send_request(self, method: str, params: Any) -> asyncio.Future[Any]:
        """Send a JSON-RPC request and return a Future for its result."""
        assert self._loop is not None, "HostProxy used before event loop attached"
        req_id = self._next_id()
        fut: asyncio.Future[Any] = self._loop.create_future()
        self._pending[req_id] = fut

        msg: dict[str, Any] = {
            "jsonrpc": "2.0",
            "id": req_id,
            "method": method,
            "params": params,
        }
        with self._lock:
            write_frame(msg, self._out)
        log(f"→ host request id={req_id} method={method!r}", level="DEBUG")
        return fut

    def deliver_response(self, msg: dict[str, Any]) -> None:
        """Called from the reader thread when a JSON-RPC response arrives.

        Resolves or rejects the matching Future on the event loop thread.
        """
        req_id = msg.get("id")
        fut = self._pending.pop(req_id, None)
        if fut is None:
            log(f"Unexpected response id={req_id}", level="WARN")
            return

        assert self._loop is not None
        if "error" in msg:
            err = msg["error"]
            self._loop.call_soon_threadsafe(
                fut.set_exception, RuntimeError(f"Host error: {err}")
            )
        else:
            self._loop.call_soon_threadsafe(fut.set_result, msg.get("result"))

    def cancel_all(self, reason: str = "shutdown") -> None:
        """Cancel all pending Futures — called during graceful shutdown."""
        for fut in self._pending.values():
            if not fut.done():
                assert self._loop is not None
                self._loop.call_soon_threadsafe(
                    fut.cancel,
                    f"HostProxy cancelled: {reason}",
                )
        self._pending.clear()

    # ------------------------------------------------------------------
    # buffer/* methods
    # ------------------------------------------------------------------

    async def get_text(self, uri: str) -> GetTextResult:
        """Fetch the current text of *uri* from the host.

        Returns :class:`GetTextResult` with ``text`` and ``version``.
        """
        fut = self._send_request("buffer/getText", {"uri": uri})
        result = await fut
        return GetTextResult(text=result["text"], version=result["version"])

    async def apply_edit(
        self,
        uri: str,
        version: int,
        edits: list[TextEdit],
    ) -> ApplyEditResult:
        """Apply *edits* to the buffer at *uri*.

        If the host returns ``{applied: false}`` (stale version), the caller
        should re-fetch via :meth:`get_text` before retrying.
        """
        fut = self._send_request(
            "buffer/applyEdit",
            {
                "uri": uri,
                "version": version,
                "edits": [e.to_dict() for e in edits],
            },
        )
        result = await fut
        return ApplyEditResult(applied=bool(result["applied"]))

    # ------------------------------------------------------------------
    # editor/* methods
    # ------------------------------------------------------------------

    async def get_selection(self, uri: str) -> list[dict[str, Any]]:
        """Return the current selection list for *uri*.

        Each item is a raw dict with ``{start, end}`` position keys.
        """
        fut = self._send_request("editor/getSelection", {"uri": uri})
        result = await fut
        return result.get("selections", [])

    # ------------------------------------------------------------------
    # ui/* methods
    # ------------------------------------------------------------------

    async def show_message(self, level: str, text: str) -> None:
        """Show *text* in the host UI at *level* (``"info"``, ``"warn"``, ``"error"``).

        The result value is ignored (host may return None / {}).
        """
        fut = self._send_request("ui/showMessage", {"level": level, "text": text})
        await fut  # wait for ACK so we know the host processed it

    # ------------------------------------------------------------------
    # host/* methods
    # ------------------------------------------------------------------

    async def get_document_list(self) -> list[DocumentInfo]:
        """Return all open documents known to the host."""
        fut = self._send_request("host/getDocumentList", {})
        result = await fut
        return [DocumentInfo.from_dict(d) for d in (result or [])]


# ---------------------------------------------------------------------------
# Convenience context object handed to handlers
# ---------------------------------------------------------------------------

class CommandContext:
    """Passed as *ctx* to every command / runner handler.

    Attributes:
        buffer: Proxy for ``buffer/*`` host methods.
        editor: Proxy for ``editor/*`` host methods.
        ui: Proxy for ``ui/*`` host methods.
        host: Proxy for ``host/*`` host methods.
        document_uri: The URI that was active when the command fired,
                      or the URI passed via ``runner/run``. May be empty
                      string for commands that are not document-scoped.
        syntax_name: Syntax name for ``runner/run`` requests; empty string
                     for plain command invocations.
    """

    def __init__(
        self,
        proxy: HostProxy,
        document_uri: str = "",
        syntax_name: str = "",
    ) -> None:
        self._proxy = proxy
        self.document_uri = document_uri
        self.syntax_name = syntax_name

        # Namespace shorthands — same object, different attribute names.
        self.buffer = _BufferNS(proxy, document_uri)
        self.editor = _EditorNS(proxy, document_uri)
        self.ui = _UINS(proxy)
        self.host = _HostNS(proxy)


class _BufferNS:
    """``ctx.buffer.*`` shorthand — pre-fills *uri* from the context."""

    def __init__(self, proxy: HostProxy, default_uri: str) -> None:
        self._p = proxy
        self._uri = default_uri

    async def get_text(self, uri: str | None = None) -> GetTextResult:
        """Fetch buffer text; defaults to the document that triggered the command."""
        return await self._p.get_text(uri or self._uri)

    async def apply_edit(
        self,
        version: int,
        edits: list[TextEdit],
        uri: str | None = None,
    ) -> ApplyEditResult:
        """Apply edits; defaults to the document that triggered the command."""
        return await self._p.apply_edit(uri or self._uri, version, edits)


class _EditorNS:
    def __init__(self, proxy: HostProxy, default_uri: str) -> None:
        self._p = proxy
        self._uri = default_uri

    async def get_selection(self, uri: str | None = None) -> list[dict[str, Any]]:
        return await self._p.get_selection(uri or self._uri)


class _UINS:
    def __init__(self, proxy: HostProxy) -> None:
        self._p = proxy

    async def show_message(self, level: str, text: str) -> None:
        await self._p.show_message(level, text)

    # Convenience wrappers
    async def info(self, text: str) -> None:
        await self._p.show_message("info", text)

    async def warn(self, text: str) -> None:
        await self._p.show_message("warn", text)

    async def error(self, text: str) -> None:
        await self._p.show_message("error", text)


class _HostNS:
    def __init__(self, proxy: HostProxy) -> None:
        self._p = proxy

    async def get_document_list(self) -> list[DocumentInfo]:
        return await self._p.get_document_list()
