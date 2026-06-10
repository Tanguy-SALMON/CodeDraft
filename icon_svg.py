#!/usr/bin/env python3
"""Render every preset as a self-contained SVG icon tile in the *bordered* style.

Construction (bottom -> top):
  1. full gradient fill (edge to edge)
  2. black body inset slightly -> a rim of the gradient shows = gradient border
     the C+dots mark is knocked out of the black -> the gradient shows through it
  3. a soft inner shadow along the inner edge of the border for depth

Same gradient drives both the border ring and the mark.

    python3 icon_svg.py          # writes icon_previews/*.svg + index.html
"""
import base64, pathlib, re
from icon_bg import PRESETS

MUSHROOM = pathlib.Path("CodeDraft/Resources/AppIcon.icon/Assets/Mushroom.png")
OUT = pathlib.Path("icon_previews")

SIZE = 512
RX = round(SIZE * 0.2237)          # outer corner radius (macOS-ish)
BORDER = round(SIZE * 0.038)       # gradient border thickness (even, all sides)
IN_RX = RX - BORDER                # concentric inner corner
BODY = SIZE - 2 * BORDER
INSET = SIZE * 0.10                # mark placement
IMG = SIZE - 2 * INSET


def srgb_to_css(stop: str) -> str:
    """'srgb:r,g,b,a' (0–1 floats) -> 'rgba(R,G,B,A)'."""
    _, nums = stop.split(":")
    r, g, b, a = (float(x) for x in nums.split(","))
    return f"rgba({round(r*255)},{round(g*255)},{round(b*255)},{a})"


def slug(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def svg(stops, b64):
    top, bottom = srgb_to_css(stops[0]), srgb_to_css(stops[1])
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">
  <defs>
    <linearGradient id="grad" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/>
    </linearGradient>
    <clipPath id="round"><rect width="{SIZE}" height="{SIZE}" rx="{RX}" ry="{RX}"/></clipPath>
    <clipPath id="body"><rect x="{BORDER}" y="{BORDER}" width="{BODY}" height="{BODY}" rx="{IN_RX}" ry="{IN_RX}"/></clipPath>

    <!-- mark as a solid-black silhouette (used to knock it out of the black body) -->
    <filter id="blacksil" x="0" y="0" width="100%" height="100%">
      <feFlood flood-color="#000"/>
      <feComposite in2="SourceGraphic" operator="in"/>
    </filter>
    <filter id="soft" x="-20%" y="-20%" width="140%" height="140%">
      <feGaussianBlur stdDeviation="6"/>
    </filter>

    <!-- black body shows in the inset area, minus the mark (which stays gradient) -->
    <mask id="knockout">
      <rect x="{BORDER}" y="{BORDER}" width="{BODY}" height="{BODY}" rx="{IN_RX}" ry="{IN_RX}" fill="#fff"/>
      <image x="{INSET}" y="{INSET}" width="{IMG}" height="{IMG}"
             href="data:image/png;base64,{b64}" filter="url(#blacksil)"/>
    </mask>
  </defs>

  <g clip-path="url(#round)">
    <!-- 1. full gradient (becomes the border ring + the mark) -->
    <rect width="{SIZE}" height="{SIZE}" fill="url(#grad)"/>
    <!-- 2. black body with the mark knocked out -->
    <rect width="{SIZE}" height="{SIZE}" fill="#0a0a0c" mask="url(#knockout)"/>
    <!-- 3. soft inner shadow hugging the inner edge of the border -->
    <g clip-path="url(#body)">
      <rect x="{BORDER}" y="{BORDER}" width="{BODY}" height="{BODY}" rx="{IN_RX}" ry="{IN_RX}"
            fill="none" stroke="#000" stroke-width="16" opacity="0.5"
            filter="url(#soft)"/>
    </g>
  </g>
</svg>
"""


def main():
    OUT.mkdir(exist_ok=True)
    b64 = base64.b64encode(MUSHROOM.read_bytes()).decode()

    cards = []
    for num, (name, stops) in PRESETS.items():
        fname = f"{num:02d}_{slug(name)}.svg"
        (OUT / fname).write_text(svg(stops, b64))
        cards.append(
            f'<figure><img src="{fname}" width="160" height="160">'
            f'<figcaption>{num}. {name}</figcaption></figure>'
        )

    (OUT / "index.html").write_text(f"""<!doctype html><meta charset="utf-8">
<title>Icon — bordered style</title>
<style>
 body{{background:#1e1e1e;color:#ddd;font:14px -apple-system,sans-serif;margin:24px}}
 .grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:20px}}
 figure{{margin:0;text-align:center}}
 img{{display:block;margin:0 auto 6px}}
 figcaption{{font-size:12px;color:#aaa}}
 h1{{font-weight:600}}
</style>
<h1>App icon — gradient border + knockout mark</h1>
<p style="color:#888">Pick a number, then tell me — I'll apply it to the real <code>icon.json</code> and rebuild.</p>
<div class="grid">{''.join(cards)}</div>
""")

    print(f"Wrote {len(PRESETS)} SVGs + index.html to {OUT}/")


if __name__ == "__main__":
    main()
