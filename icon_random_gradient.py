#!/usr/bin/env python3
"""Repaint the app-icon background with a fresh, vivid random gradient.

Run on every build (wired into build_app.sh). Only the `fill` gradient of
AppIcon.icon/icon.json is touched — the BorderKnockout.png mark layer and
everything else are preserved, so the bordered logo style stays intact.

The gradient is an *analogous* two-tone (hues within ~25-70° of each other) at
high saturation/brightness, so it always reads as electric and never muddy or
so dark that the bordered mark vanishes.

Usage:  python3 icon_random_gradient.py
"""
from __future__ import annotations

import colorsys
import json
import random
import sys
from pathlib import Path

ICON_JSON = Path("CodeDraft/Resources/AppIcon.icon/icon.json")


def _rgb(h: float, s: float, v: float) -> tuple[float, float, float]:
    """HSV (0-1) -> linear-friendly sRGB float triple (0-1)."""
    return colorsys.hsv_to_rgb(h % 1.0, s, v)


def _srgb(rgb: tuple[float, float, float]) -> str:
    """sRGB float triple -> 'srgb:r,g,b,1.00' string used by Icon Composer."""
    r, g, b = rgb
    return f"srgb:{r:.2f},{g:.2f},{b:.2f},1.00"


def _luminance(rgb: tuple[float, float, float]) -> float:
    """WCAG relative luminance of an sRGB triple — perceived brightness."""
    def lin(c: float) -> float:
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def random_gradient() -> list[str]:
    """A vivid, harmonious top->bottom gradient (two analogous stops).

    The top stop is always brighter than the bottom one (higher relative
    luminance, not just HSV value), so the icon always reads as lit from
    above. Hue/saturation make equal "value" look unequally bright, hence
    the perceived-luminance comparison rather than a value comparison.
    """
    hue = random.random()                          # base hue anywhere on the wheel
    delta = random.uniform(25, 70) / 360.0         # analogous spread, keeps it cohesive
    if random.random() < 0.5:
        delta = -delta

    # Two analogous stops as (hue, saturation, value) so we can re-tune them.
    top_hsv = (hue, random.uniform(0.85, 1.0), random.uniform(0.92, 1.0))
    bottom_hsv = (hue + delta, random.uniform(0.88, 1.0), random.uniform(0.80, 0.96))

    # Put the brighter color on top (by perceived luminance, not HSV value).
    if _luminance(_rgb(*top_hsv)) < _luminance(_rgb(*bottom_hsv)):
        top_hsv, bottom_hsv = bottom_hsv, top_hsv

    # Darken the bottom until there is a clear luminance gap, so the
    # top-bright/bottom-dark direction always reads. The value floor keeps the
    # bottom from going muddy and hiding the bordered mark.
    top = _rgb(*top_hsv)
    bh, bs, bv = bottom_hsv
    while _luminance(top) - _luminance(_rgb(bh, bs, bv)) < 0.04 and bv > 0.35:
        bv -= 0.03
    bottom = _rgb(bh, bs, bv)

    return [_srgb(top), _srgb(bottom)]


def main() -> int:
    if not ICON_JSON.is_file():
        print(f"==> gradient skip: {ICON_JSON} not found")
        return 0

    data = json.loads(ICON_JSON.read_text())
    stops = random_gradient()
    data["fill"] = {"linear-gradient": stops}
    ICON_JSON.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")

    print(f"==> icon gradient: {stops[0]}  ->  {stops[1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
