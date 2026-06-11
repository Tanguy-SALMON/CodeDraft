#!/usr/bin/env python3
"""Build the *bordered* app icon into the real AppIcon.icon.

Layers (Icon Composer):
  • background fill  = the preset's color gradient  (shows as the border + the mark)
  • one flat layer   = BorderKnockout.png — a black superellipse, inset to reveal the
                       gradient border, with the C+dots mark knocked out (transparent)

The knockout PNG is preset-independent; only the fill changes per preset.

    python3 icon_build.py 1      # apply preset 1 (Electric cyan→blue)
    python3 icon_build.py revert # restore the pristine icon (.icon_orig.json)

Requires rsvg-convert on PATH (resolved via the login shell, no hardcoded paths).
"""
import base64, json, pathlib, re, subprocess, sys, os
from icon_bg import PRESETS

ICON_DIR = pathlib.Path("CodeDraft/Resources/AppIcon.icon")
ICON = ICON_DIR / "icon.json"
ASSETS = ICON_DIR / "Assets"
MUSHROOM = ASSETS / "Mushroom.png"
OUTLINE = ASSETS / "Outline.svg"
KNOCKOUT = ASSETS / "BorderKnockout.png"
ORIG = pathlib.Path(".icon_orig.json")

N = 1024
BORDER = round(N * 0.0095)        # very thin gradient border ring (~75% slimmer than the original 0.038)
S = (N - 2 * BORDER) / N          # concentric inset scale for the superellipse
INSET = N * 0.10
IMG = N - 2 * INSET


def squircle_path() -> str:
    return re.search(r'd="([^"]+)"', OUTLINE.read_text()).group(1)


def rsvg(svg_text: str, out: pathlib.Path):
    """Rasterize SVG to PNG via rsvg-convert (found through the login shell)."""
    which = subprocess.run([os.environ.get("SHELL", "/bin/zsh"), "-ilc", "command -v rsvg-convert"],
                           capture_output=True, text=True)
    tool = which.stdout.strip()
    if not tool:
        sys.exit("rsvg-convert not found on PATH — can't rasterize the knockout.")
    subprocess.run([tool, "-w", str(N), "-h", str(N), "-o", str(out), "/dev/stdin"],
                   input=svg_text.encode(), check=True)


def build_knockout():
    d = squircle_path()
    b64 = base64.b64encode(MUSHROOM.read_bytes()).decode()
    xform = f"translate({BORDER},{BORDER}) scale({S:.5f})"
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="{N}" height="{N}" viewBox="0 0 {N} {N}">
  <defs>
    <filter id="blacksil" x="0" y="0" width="100%" height="100%">
      <feFlood flood-color="#000"/><feComposite in2="SourceGraphic" operator="in"/>
    </filter>
    <filter id="soft" x="-20%" y="-20%" width="140%" height="140%">
      <feGaussianBlur stdDeviation="12"/>
    </filter>
    <mask id="ko">
      <path transform="{xform}" d="{d}" fill="#fff"/>
      <image x="{INSET}" y="{INSET}" width="{IMG}" height="{IMG}"
             href="data:image/png;base64,{b64}" filter="url(#blacksil)"/>
    </mask>
    <clipPath id="body"><path transform="{xform}" d="{d}"/></clipPath>
  </defs>
  <rect width="{N}" height="{N}" fill="#0a0a0c" mask="url(#ko)"/>
  <g clip-path="url(#body)">
    <path transform="{xform}" d="{d}" fill="none" stroke="#000"
          stroke-width="34" opacity="0.5" filter="url(#soft)"/>
  </g>
</svg>
"""
    rsvg(svg, KNOCKOUT)


def icon_json(stops):
    return {
        "fill": {"linear-gradient": stops},
        "groups": [
            {
                "blur-material": 0,
                "hidden": False,
                "layers": [
                    {
                        "blend-mode": "normal",
                        "fill": "automatic",
                        "glass": False,
                        "hidden": False,
                        "image-name": "BorderKnockout.png",
                        "name": "BorderKnockout",
                        "opacity": 1,
                        "position": {"scale": 1, "translation-in-points": [0, 0]},
                    }
                ],
                "name": "Object",
                "shadow": {"kind": "layer-color", "opacity": 0},
                "specular": False,
                "translucency": {"enabled": False, "value": 0},
            }
        ],
        "supported-platforms": {"squares": "shared"},
    }


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "1"

    if arg == "revert":
        if not ORIG.exists():
            sys.exit("No .icon_orig.json backup — nothing to revert.")
        ICON.write_text(ORIG.read_text())
        KNOCKOUT.unlink(missing_ok=True)
        print("Reverted icon.json to pristine; removed BorderKnockout.png.")
        return

    try:
        num = int(arg)
        name, stops = PRESETS[num]
    except (ValueError, KeyError):
        sys.exit(f"Unknown preset '{arg}'. Run: python3 icon_bg.py list")

    build_knockout()
    ICON.write_text(json.dumps(icon_json(stops), indent=2) + "\n")
    print(f"Applied bordered #{num} — {name}. Rebuild to see it.")


if __name__ == "__main__":
    main()
