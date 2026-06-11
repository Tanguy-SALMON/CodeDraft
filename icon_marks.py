#!/usr/bin/env python3
"""Render several golden-ratio reshapes of the C+dots mark as bordered icon tiles.

Like icon_svg.py, but instead of varying the gradient it varies the MARK geometry,
so you can pick a shape by number. Writes icon_previews/mark_NN.svg + marks.html.

    python3 icon_marks.py        # then open icon_previews/marks.html
"""
import pathlib

PHI = 1.6180339887
N = 1024
OUT = pathlib.Path("icon_previews")
RX = round(N * 0.2237)
BORDER = round(N * 0.0095)            # the slim border we settled on
IN_RX = RX - BORDER
BODY = N - 2 * BORDER

# fixed gradient for every tile, so the eye compares SHAPE, not colour
TOP, BOTTOM = "rgb(150,240,90)", "rgb(40,160,40)"


def mark(p):
    """Return the SVG (black) for the C + dot-matrix from a params dict."""
    P = p["P"]
    s = round(P * p["sRatio"])          # dot side  (golden: 1/phi)
    rd = round(s * p["rdPct"])
    s2 = round(s * p["trail"])          # trailing dot
    rd2 = round(s2 * p["rdPct"])
    Cx, Cw, Ch, T, rc, G = p["Cx"], p["Cw"], p["Ch"], p["T"], p["rc"], p["G"]
    dx, dy = p.get("dx", 0), p.get("dy", 0)
    Ccy = N / 2
    Cy = Ccy - Ch / 2
    col1 = Cx + Cw + G + s / 2
    col2, col3 = col1 + P, col1 + 2 * P
    rT, rM, rB = Ccy - P, Ccy, Ccy + P

    clL, clR = Cx + T / 2, Cx + Cw - T / 2
    clT, clB = Cy + T / 2, Cy + Ch - T / 2
    cpath = (f"M{clR},{clT} L{clL+rc},{clT} Q{clL},{clT} {clL},{clT+rc} "
             f"L{clL},{clB-rc} Q{clL},{clB} {clL+rc},{clB} L{clR},{clB}")

    def d(cx, cy, side, r):
        return f'<rect x="{cx-side/2}" y="{cy-side/2}" width="{side}" height="{side}" rx="{r}" fill="#000"/>'

    dots = "".join([
        d(col1, rT, s, rd), d(col2, rT, s, rd),
        d(col1, rM, s, rd), d(col2, rM, s, rd), d(col3, rM, s2, rd2),
        d(col1, rB, s, rd), d(col2, rB, s, rd),
    ])
    return (f'<g transform="translate({dx},{dy})">'
            f'<path d="{cpath}" fill="none" stroke="#000" stroke-width="{T}" '
            f'stroke-linecap="round" stroke-linejoin="round"/>{dots}</g>')


def tile(params):
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{N}" height="{N}" viewBox="0 0 {N} {N}">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{TOP}"/><stop offset="1" stop-color="{BOTTOM}"/>
    </linearGradient>
    <mask id="ko">
      <rect x="{BORDER}" y="{BORDER}" width="{BODY}" height="{BODY}" rx="{IN_RX}" fill="#fff"/>
      {mark(params)}
    </mask>
  </defs>
  <rect width="{N}" height="{N}" rx="{RX}" fill="url(#g)"/>
  <rect width="{N}" height="{N}" fill="#0a0a0c" mask="url(#ko)"/>
</svg>
"""


# --- the variants -------------------------------------------------------------
BASE = dict(P=150, sRatio=1/PHI, rdPct=0.30, trail=1/PHI, Cx=160, Cw=300, Ch=452, T=110, rc=70, G=70, dx=-30)

VARIANTS = [
    ("Baseline — close to today",
     dict(BASE, P=150, Cw=320, Ch=520, T=122, rc=58, G=58, dx=0)),
    ("Golden grid — dot=P/φ, gap=P/φ²",
     dict(BASE)),
    ("Golden C — thickness = dot·φ",
     dict(BASE, T=round(round(150/PHI)*PHI), rc=92, Ch=470, dx=-20)),
    ("Bold C / tighter keypad",
     dict(BASE, P=132, Cw=340, Ch=486, T=132, rc=52, G=54, dx=-18)),
    ("Airy — φ margins, smaller mark",
     dict(BASE, P=138, Cw=276, Ch=410, T=98, rc=64, G=82, dx=-18)),
    ("Motion — trailing dot = s/φ²",
     dict(BASE, trail=1/(PHI*PHI), dx=-24)),
]


def main():
    OUT.mkdir(exist_ok=True)
    cards = []
    for i, (label, params) in enumerate(VARIANTS, 1):
        fn = f"mark_{i:02d}.svg"
        (OUT / fn).write_text(tile(params))
        s = round(params["P"] * params["sRatio"])
        meta = f'C {params["Cw"]}×{params["Ch"]} t{params["T"]} · dot {s} · pitch {params["P"]} · gap {params["G"]}'
        cards.append(f'<figure><img src="{fn}" width="190" height="190">'
                     f'<figcaption><b>{i}. {label}</b><br><span>{meta}</span></figcaption></figure>')

    (OUT / "marks.html").write_text(f"""<!doctype html><meta charset="utf-8">
<title>Icon mark — golden-ratio reshapes</title>
<style>
 body{{background:#15161a;color:#e6e7ea;font:14px -apple-system,system-ui,sans-serif;margin:28px}}
 h1{{font-weight:600;margin:0 0 4px}}
 p{{color:#8b8d94;margin:0 0 22px}}
 .grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:24px}}
 figure{{margin:0;text-align:center;background:#1c1d22;border:1px solid #2c2e35;border-radius:14px;padding:16px}}
 img{{display:block;margin:0 auto 10px;border-radius:14px}}
 figcaption b{{color:#9fe6a0}}
 figcaption span{{color:#8b8d94;font-size:11px;font-variant-numeric:tabular-nums}}
</style>
<h1>App icon — golden-ratio mark reshapes</h1>
<p>Same colour everywhere on purpose — compare the <b>shape</b>. Tell me a number and I'll bake it into the real icon and rebuild.</p>
<div class="grid">{''.join(cards)}</div>
""")
    print(f"Wrote {len(VARIANTS)} mark SVGs + marks.html to {OUT}/")


if __name__ == "__main__":
    main()
