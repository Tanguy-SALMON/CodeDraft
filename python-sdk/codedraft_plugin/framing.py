"""
LSP-style framing: Content-Length: N\\r\\n\\r\\n + N bytes UTF-8 JSON.

Every public write goes through write_frame(); reads go through FrameReader.
Neither touches stdout directly — callers pass explicit file objects so the
SDK can ensure stdout is never used for logging.
"""

from __future__ import annotations

import json
import sys
from typing import Any, BinaryIO


# ---------------------------------------------------------------------------
# Stdout guard
# ---------------------------------------------------------------------------

class _StdoutGuard:
    """Replacement for sys.stdout that raises on any write attempt."""

    def write(self, s: str) -> int:  # noqa: D102
        raise RuntimeError(
            "Plugin code attempted to write to stdout directly. "
            "stdout is the protocol channel — use log() or write to sys.stderr."
        )

    def flush(self) -> None:  # noqa: D102
        pass

    def fileno(self) -> int:
        raise RuntimeError("stdout is the protocol channel — do not access its fd.")


def install_stdout_guard() -> None:
    """Replace sys.stdout with a guard that raises on any write.

    Call once at plugin startup before any user code runs.
    """
    sys.stdout = _StdoutGuard()  # type: ignore[assignment]


# ---------------------------------------------------------------------------
# Frame writer
# ---------------------------------------------------------------------------

def write_frame(message: dict[str, Any], stream: BinaryIO) -> None:
    """Encode *message* as JSON and write one LSP-framed message to *stream*.

    Thread-safety: callers are responsible for serialising concurrent writes.
    """
    body = json.dumps(message, ensure_ascii=False).encode("utf-8")
    header = f"Content-Length: {len(body)}\r\n\r\n".encode("ascii")
    stream.write(header + body)
    stream.flush()


# ---------------------------------------------------------------------------
# Frame reader
# ---------------------------------------------------------------------------

_HEADER_SEP = b"\r\n\r\n"
_HEADER_PREFIX = b"Content-Length:"


class FrameReader:
    """Buffered reader that reassembles LSP frames from a raw byte stream.

    Usage::

        reader = FrameReader(sys.stdin.buffer)
        for message in reader:
            ...   # message is a dict (already JSON-decoded)
    """

    def __init__(self, stream: BinaryIO, chunk_size: int = 4096) -> None:
        self._stream = stream
        self._chunk_size = chunk_size
        self._buf = bytearray()
        # Prefer read1() on BufferedIOBase (returns immediately with available bytes)
        # over read() which blocks until the requested count is satisfied.
        self._read_available = getattr(stream, "read1", None) or stream.read
        # Raw file descriptor for os.read() — avoids holding the BufferedReader
        # lock during blocking reads (prevents SIGABRT at interpreter shutdown).
        try:
            self._fd: int | None = stream.fileno()
        except Exception:
            self._fd = None

    # ------------------------------------------------------------------
    # Public iterator interface
    # ------------------------------------------------------------------

    def __iter__(self):  # noqa: D105
        return self

    def __next__(self) -> dict[str, Any]:
        msg = self._read_one()
        if msg is None:
            raise StopIteration
        return msg

    def read_one(self) -> dict[str, Any] | None:
        """Block until one complete frame is available, then return it.

        Returns *None* on EOF (stream closed / stdin closed).
        """
        return self._read_one()

    # ------------------------------------------------------------------
    # Internal
    # ------------------------------------------------------------------

    def _read_one(self) -> dict[str, Any] | None:
        """Read bytes until we can extract one complete frame."""
        while True:
            # Try to parse a complete frame from the current buffer.
            result = self._try_parse()
            if result is not None:
                return result

            # Need more data.
            # Use os.read() on the raw fd when available — this avoids holding
            # the BufferedReader's internal lock, which would cause SIGABRT if
            # the interpreter tries to finalize the buffer while this thread is
            # blocked here (daemon thread scenario).
            if self._fd is not None:
                import os
                try:
                    chunk = os.read(self._fd, self._chunk_size)
                except OSError:
                    chunk = b""
            else:
                chunk = self._read_available(self._chunk_size)
            if not chunk:
                # EOF — return whatever is left (likely nothing), then None.
                if self._buf:
                    result = self._try_parse(eof=True)
                    if result is not None:
                        return result
                return None
            self._buf.extend(chunk)

    def _try_parse(self, eof: bool = False) -> dict[str, Any] | None:
        """Attempt to extract one frame from self._buf.

        Returns the parsed dict on success, None if more data is needed.
        """
        # Find the header/body separator.
        sep_idx = self._buf.find(_HEADER_SEP)
        if sep_idx == -1:
            return None

        header_bytes = self._buf[:sep_idx]
        body_start = sep_idx + len(_HEADER_SEP)

        # Parse Content-Length from header lines.
        content_length: int | None = None
        for line in header_bytes.split(b"\r\n"):
            if line.lower().startswith(b"content-length:"):
                try:
                    content_length = int(line.split(b":", 1)[1].strip())
                except (ValueError, IndexError):
                    pass

        if content_length is None:
            raise ValueError(
                f"LSP frame missing Content-Length header: {header_bytes!r}"
            )

        # Check we have the full body.
        if body_start + content_length > len(self._buf):
            if eof:
                raise EOFError(
                    f"EOF before complete frame body (need {content_length} bytes, "
                    f"have {len(self._buf) - body_start})"
                )
            return None

        body = bytes(self._buf[body_start : body_start + content_length])
        # Advance the buffer past this frame.
        del self._buf[: body_start + content_length]

        return json.loads(body.decode("utf-8"))
