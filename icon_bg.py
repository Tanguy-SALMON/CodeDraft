#!/usr/bin/env python3
"""Swap the app-icon background ('fill') to test presets, with easy revert.

Usage:
    python3 icon_bg.py list           # show all presets
    python3 icon_bg.py 5              # apply preset 5 to icon.json
    python3 icon_bg.py revert         # restore the original background
"""
import json, sys, pathlib

ICON = pathlib.Path("CodeDraft/Resources/AppIcon.icon/icon.json")
BACKUP = pathlib.Path(".icon_bg_backup.json")

# name -> [top stop, bottom stop]  (sRGB "srgb:r,g,b,a")
PRESETS = {
    # --- Electric / neon ---
    1:  ("Electric cyan→blue",      ["srgb:0.00,0.90,1.00,1.00", "srgb:0.00,0.40,1.00,1.00"]),
    2:  ("Electric magenta→violet", ["srgb:1.00,0.00,0.85,1.00", "srgb:0.55,0.00,1.00,1.00"]),
    3:  ("Electric lime→green",     ["srgb:0.70,1.00,0.00,1.00", "srgb:0.00,0.90,0.40,1.00"]),
    4:  ("Electric orange→pink",    ["srgb:1.00,0.45,0.00,1.00", "srgb:1.00,0.00,0.50,1.00"]),
    5:  ("Electric yellow→orange",  ["srgb:1.00,0.95,0.00,1.00", "srgb:1.00,0.50,0.00,1.00"]),
    6:  ("Electric blue→violet",    ["srgb:0.10,0.30,1.00,1.00", "srgb:0.60,0.10,1.00,1.00"]),
    7:  ("Hot pink→red",            ["srgb:1.00,0.10,0.60,1.00", "srgb:1.00,0.10,0.20,1.00"]),

    # --- Theme green (app accent) ---
    8:  ("Bright theme green",      ["srgb:0.15,0.85,0.40,1.00", "srgb:0.05,0.55,0.25,1.00"]),
    9:  ("Mint→teal",               ["srgb:0.40,1.00,0.70,1.00", "srgb:0.00,0.60,0.55,1.00"]),
    10: ("Emerald",                 ["srgb:0.00,0.80,0.50,1.00", "srgb:0.00,0.45,0.35,1.00"]),
    11: ("Lime theme",              ["srgb:0.55,0.90,0.20,1.00", "srgb:0.20,0.60,0.10,1.00"]),
    12: ("Forest",                  ["srgb:0.20,0.70,0.35,1.00", "srgb:0.05,0.35,0.20,1.00"]),
    13: ("Green→cyan blend",        ["srgb:0.10,0.85,0.50,1.00", "srgb:0.00,0.70,0.70,1.00"]),
    14: ("Soft sage",               ["srgb:0.60,0.85,0.55,1.00", "srgb:0.30,0.60,0.35,1.00"]),

    # --- Dark backgrounds ---
    15: ("Charcoal",                ["srgb:0.12,0.12,0.14,1.00", "srgb:0.05,0.05,0.06,1.00"]),
    16: ("Dark green-black",        ["srgb:0.06,0.12,0.09,1.00", "srgb:0.02,0.05,0.03,1.00"]),
    17: ("Deep navy",               ["srgb:0.07,0.09,0.18,1.00", "srgb:0.02,0.03,0.08,1.00"]),
    18: ("Dark slate + green tint", ["srgb:0.10,0.13,0.12,1.00", "srgb:0.04,0.08,0.06,1.00"]),
    19: ("Graphite",                ["srgb:0.18,0.18,0.20,1.00", "srgb:0.08,0.08,0.09,1.00"]),
    20: ("Dark purple-black",       ["srgb:0.11,0.07,0.15,1.00", "srgb:0.04,0.02,0.06,1.00"]),
    21: ("Black + green glow base", ["srgb:0.04,0.10,0.07,1.00", "srgb:0.00,0.02,0.01,1.00"]),
    22: ("Midnight teal",           ["srgb:0.05,0.13,0.14,1.00", "srgb:0.01,0.05,0.06,1.00"]),
}


def load():
    return json.loads(ICON.read_text())


def save(data):
    ICON.write_text(json.dumps(data, indent=2) + "\n")


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "list"

    if arg == "list":
        for i, (name, stops) in PRESETS.items():
            print(f"{i:>2}  {name}")
        return

    if arg == "revert":
        if not BACKUP.exists():
            sys.exit("No backup found — nothing to revert.")
        data = load()
        data["fill"] = json.loads(BACKUP.read_text())
        save(data)
        print("Reverted to original background.")
        return

    try:
        num = int(arg)
        name, stops = PRESETS[num]
    except (ValueError, KeyError):
        sys.exit(f"Unknown preset '{arg}'. Run: python3 icon_bg.py list")

    data = load()
    if not BACKUP.exists():
        BACKUP.write_text(json.dumps(data["fill"]))  # save original once
    data["fill"] = {"linear-gradient": stops}
    save(data)
    print(f"Applied #{num} — {name}. Rebuild to see it.")


if __name__ == "__main__":
    main()
