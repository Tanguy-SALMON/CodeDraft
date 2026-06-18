"""
codedraft_plugin — Python SDK for CodeDraft out-of-process plugins.

Typical usage::

    from codedraft_plugin import Plugin

    plugin = Plugin(name="My Plugin")

    @plugin.command("myplugin.hello")
    async def hello(ctx, args):
        await ctx.ui.info("Hello from My Plugin!")

    plugin.run()

Protocol:
    JSON-RPC 2.0 over stdin/stdout, framed with LSP Content-Length headers.
    All logging MUST go to stderr — never write to stdout directly.
    Use the :func:`log` helper provided here.

Public API:

:class:`Plugin`
    Top-level plugin object. Registers commands, runners, and event handlers.

:func:`log`
    Stderr-safe logger. Always use this instead of ``print()``.

:class:`CommandContext`
    Passed to every command/runner handler.  Provides ``.buffer``, ``.editor``,
    ``.ui``, and ``.host`` sub-namespaces for host RPC calls.

:class:`TextEdit` / :class:`Range` / :class:`Position`
    Data types for buffer edits and positions.

:class:`GetTextResult` / :class:`ApplyEditResult` / :class:`DocumentInfo`
    Return types from host RPC calls.
"""

from .host_proxy import CommandContext
from .logger import log
from .plugin import Plugin
from .types import (
    ApplyEditResult,
    DocumentInfo,
    GetTextResult,
    Position,
    Range,
    TextEdit,
)

__all__ = [
    "Plugin",
    "CommandContext",
    "log",
    "TextEdit",
    "Range",
    "Position",
    "GetTextResult",
    "ApplyEditResult",
    "DocumentInfo",
]

__version__ = "1.0.0"
