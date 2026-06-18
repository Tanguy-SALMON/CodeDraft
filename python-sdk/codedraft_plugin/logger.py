"""
Stderr-only logger for CodeDraft plugins.

Usage::

    from codedraft_plugin.logger import log
    log("hello from plugin")          # → stderr
    log("debug detail", level="DEBUG")
"""

from __future__ import annotations

import sys
from datetime import datetime, timezone
from typing import TextIO


# The one place that may write to a real file descriptor.
# All other modules must import `log` from here.
_STDERR: TextIO = sys.__stderr__  # keep a reference before any guard installs


def log(message: str, level: str = "INFO", *, file: TextIO | None = None) -> None:
    """Write *message* to stderr (never stdout).

    :param message: Human-readable log line.
    :param level: Severity label — INFO, DEBUG, WARN, ERROR (default INFO).
    :param file: Override destination (tests may pass a StringIO here).
    """
    dest = file if file is not None else _STDERR
    ts = datetime.now(tz=timezone.utc).strftime("%H:%M:%S.%f")[:-3]
    dest.write(f"[{ts}] [{level}] {message}\n")
    dest.flush()
