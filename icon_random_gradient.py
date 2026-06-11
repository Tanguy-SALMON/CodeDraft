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


def srgb(h: float, s: float, v: float) -> str:
    """HSV (0-1) -> 'srgb:r,g,b,1.00' string used by Icon Composer."""
    r, g, b = colorsys.hsv_to_rgb(h % 1.0, s, v)
    return f"srgb:{r:.2f},{g:.2f},{b:.2f},1.00"


def random_gradient() -> list[str]:
    """A vivid, harmonious top->bottom gradient (two analogous stops)."""
    hue = random.random()                          # base hue anywhere on the wheel
    delta = random.uniform(25, 70) / 360.0         # analogous spread, keeps it cohesive
    if random.random() < 0.5:
        delta = -delta

    top = srgb(hue, random.uniform(0.85, 1.0), random.uniform(0.92, 1.0))
    bottom = srgb(hue + delta, random.uniform(0.88, 1.0), random.uniform(0.80, 0.96))
    return [top, bottom]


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
