#!/usr/bin/env python3
"""
Word Count plugin — CodeDraft plugin example.

Demonstrates:
  - Declaring the ``readBuffer`` capability requirement.
  - Fetching the active document's text via ``buffer/getText``.
  - Returning stats to the user via ``ui/showMessage``.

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
    name="Word Count",
    version="1.0.0",
    description="Counts words, characters, and lines in the active document.",
    requires_capabilities=["readBuffer"],
)


@plugin.command("wordcount.count")
async def word_count(ctx, args):
    """Fetch buffer text, compute stats, and display them."""
    # args may carry a 'uri' key; ctx.buffer.get_text() falls back to the
    # document URI already embedded in the context.
    result = await ctx.buffer.get_text()
    text = result.text

    words = len(text.split()) if text.strip() else 0
    chars = len(text)
    lines = text.count("\n") + (1 if text and not text.endswith("\n") else 0)

    log(f"wordcount: {words} words, {chars} chars, {lines} lines")

    summary = f"{words} words · {chars} characters · {lines} lines"
    await ctx.ui.info(summary)


if __name__ == "__main__":
    plugin.run()
