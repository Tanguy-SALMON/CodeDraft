#!/usr/bin/env python3
"""
Echo plugin — minimal CodeDraft plugin example.

Demonstrates:
  - Plugin setup and command registration.
  - Receiving args from the host.
  - Calling ui/showMessage back to the host.

Run:   (called by CodeDraft as a subprocess — not directly)
       python3 main.py
"""

import sys
import os

# Make the SDK importable when running from within the examples tree.
_SDK_PATH = os.path.join(os.path.dirname(__file__), "..", "..", "python-sdk")
if _SDK_PATH not in sys.path:
    sys.path.insert(0, _SDK_PATH)

from codedraft_plugin import Plugin, log

plugin = Plugin(
    name="Echo",
    version="1.0.0",
    description="Echoes args back to the user via a message dialog.",
)


@plugin.command("echo.say")
async def echo_say(ctx, args):
    """Show the 'text' arg (or a default) as an info message."""
    text = args.get("text", "(no text provided)")
    log(f"echo.say called with text={text!r}")
    await ctx.ui.info(text)


if __name__ == "__main__":
    plugin.run()
