#!/usr/bin/env python3
"""Golden-ratio 'D1' mark reshapes on the same bordered tile (for MyD1 / SQLAgent).

Sibling of icon_marks.py: same tile construction, but the mark is a bold letter D
plus the digit 1. Writes icon_previews/d1_NN.svg + d1.html.

    python3 icon_marks_d1.py     # then open icon_previews/d1.html
"""
import pathlib

PHI = 1.6180339887
N = 1024
OUT = pathlib.Path("icon_previews")
RX = round(N * 0.2237)
BORDER = round(N * 0.0095)
IN_RX = RX - BORDER
BODY = N - 2 * BORDER
TOP, BOTTOM = "rgb(255,176,54)", "rgb(231,88,18)"   # MyD1 orange


def rrect(x, y, w, h, rtl, rtr, rbr, rbl):
    rtl = min(rtl, w / 2, h / 2); rtr = min(rtr, w / 2, h / 2)
    rbr = min(rbr, w / 2, h / 2); rbl = min(rbl, w / 2, h / 2)
    return (f"M{x+rtl},{y} H{x+w-rtr} A{rtr},{rtr} 0 0 1 {x+w},{y+rtr} "
            f"V{y+h-rbr} A{rbr},{rbr} 0 0 1 {x+w-rbr},{y+h} H{x+rbl} "
            f"A{rbl},{rbl} 0 0 1 {x},{y+h-rbl} V{y+rtl} A{rtl},{rtl} 0 0 1 {x+rtl},{y} Z")


def letter_D(Dx, Dy, Dw, Dh, T, rL):
    """Filled D = outer rounded shape minus inner counter (even-odd)."""
    rR = Dh / 2
    outer = rrect(Dx, Dy, Dw, Dh, rL, rR, rR, rL)
    ix, iy, iw, ih = Dx + T, Dy + T, Dw - 2 * T, Dh - 2 * T
    inner = rrect(ix, iy, iw, ih, max(rL - T, 10), ih / 2, ih / 2, max(rL - T, 10))
    return f'<path fill-rule="evenodd" fill="#000" d="{outer} {inner}"/>'


def digit_1(cx, top, h, stem, flagW, flagDrop, foot):
    r = stem / 2
    parts = [f'<path fill="#000" d="{rrect(cx - stem/2, top, stem, h, r, r, r, r)}"/>']
    # top flag: a thick rounded stub angling up-left into the stem top
    parts.append(f'<line x1="{cx - flagW}" y1="{top + flagDrop}" x2="{cx}" y2="{top + r}" '
                 f'stroke="#000" stroke-width="{stem*0.86:.0f}" stroke-linecap="round"/>')
    if foot:
        fw = stem * 2.0
        parts.append(f'<line x1="{cx - fw/2}" y1="{top + h}" x2="{cx + fw/2}" y2="{top + h}" '
                     f'stroke="#000" stroke-width="{stem:.0f}" stroke-linecap="round"/>')
    return "".join(parts)


def dots(x0, P, s, rd, s2, rd2, cy):
    """Small two-column keypad + trailing dot, for the family-resemblance variants."""
    def d(cx, cyy, side, r):
        return f'<rect x="{cx-side/2}" y="{cyy-side/2}" width="{side}" height="{side}" rx="{r}" fill="#000"/>'
    c1, c2, c3 = x0, x0 + P, x0 + 2 * P
    rT, rM, rB = cy - P, cy, cy + P
    return "".join([d(c1, rT, s, rd), d(c2, rT, s, rd),
                    d(c1, rM, s, rd), d(c2, rM, s, rd), d(c3, rM, s2, rd2),
                    d(c1, rB, s, rd), d(c2, rB, s, rd)])


def mark(p):
    g = [letter_D(p["Dx"], N/2 - p["Dh"]/2, p["Dw"], p["Dh"], p["T"], p["rL"])]
    oneCx = p["Dx"] + p["Dw"] + p["G"] + p["stem"] / 2 + p["flagW"]
    g.append(digit_1(oneCx, N/2 - p["h1"]/2, p["h1"], p["stem"], p["flagW"], p["flagDrop"], p.get("foot", False)))
    if p.get("dots"):
        s = round(p["P"] / PHI)
        g.append(dots(oneCx + p["stem"]/2 + p["G"] + s/2, p["P"], s, round(s*0.30),
                      round(s/PHI), round(s/PHI*0.30), N/2))
    return f'<g transform="translate({p.get("dx",0)},0)">{"".join(g)}</g>'


def tile(p):
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{N}" height="{N}" viewBox="0 0 {N} {N}">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{TOP}"/><stop offset="1" stop-color="{BOTTOM}"/>
    </linearGradient>
    <mask id="ko">
      <rect x="{BORDER}" y="{BORDER}" width="{BODY}" height="{BODY}" rx="{IN_RX}" fill="#fff"/>
      {mark(p)}
    </mask>
  </defs>
  <rect width="{N}" height="{N}" rx="{RX}" fill="url(#g)"/>
  <rect width="{N}" height="{N}" fill="#0a0a0c" mask="url(#ko)"/>
</svg>
"""


BASE = dict(Dx=165, Dw=360, Dh=460, T=112, rL=64, G=64,
            h1=420, stem=104, flagW=78, flagDrop=86, dx=-40)

VARIANTS = [
    ("D1 clean", dict(BASE)),
    ("Golden — D width = 1 block · φ", dict(BASE, Dw=384, Dh=470, T=116, h1=440, stem=108, dx=-46)),
    ("Family — D1 + keypad dots", dict(BASE, Dw=330, T=104, G=56, dots=True, P=132, dx=-70)),
    ("Bold D, slim 1", dict(BASE, Dw=380, T=132, rL=58, h1=430, stem=86, flagW=66, dx=-44)),
    ("Serif 1 (with foot)", dict(BASE, foot=True, h1=430, stem=104, dx=-44)),
    ("Tall & tight", dict(BASE, Dh=500, Dw=336, T=110, h1=470, stem=102, G=52, dx=-34)),
]


def main():
    OUT.mkdir(exist_ok=True)
    cards = []
    for i, (label, p) in enumerate(VARIANTS, 1):
        fn = f"d1_{i:02d}.svg"
        (OUT / fn).write_text(tile(p))
        meta = f'D {p["Dw"]}×{p["Dh"]} t{p["T"]} · 1 h{p["h1"]} stem{p["stem"]}' + (" · +dots" if p.get("dots") else "") + (" · foot" if p.get("foot") else "")
        cards.append(f'<figure><img src="{fn}" width="190" height="190">'
                     f'<figcaption><b>{i}. {label}</b><br><span>{meta}</span></figcaption></figure>')
    (OUT / "d1.html").write_text(f"""<!doctype html><meta charset="utf-8">
<title>MyD1 icon — D1 reshapes</title>
<style>
 body{{background:#15161a;color:#e6e7ea;font:14px -apple-system,system-ui,sans-serif;margin:28px}}
 h1{{font-weight:600;margin:0 0 4px}} p{{color:#8b8d94;margin:0 0 22px}}
 .grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:24px}}
 figure{{margin:0;text-align:center;background:#1c1d22;border:1px solid #2c2e35;border-radius:14px;padding:16px}}
 img{{display:block;margin:0 auto 10px;border-radius:14px}}
 figcaption b{{color:#ffcf8a}} figcaption span{{color:#8b8d94;font-size:11px;font-variant-numeric:tabular-nums}}
</style>
<h1>MyD1 icon — golden-ratio “D1” marks</h1>
<p>Same family as CodeDraft (bordered gradient + slim border). Tell me a number and I'll bake it.</p>
<div class="grid">{''.join(cards)}</div>
""")
    print(f"Wrote {len(VARIANTS)} D1 SVGs + d1.html to {OUT}/")


if __name__ == "__main__":
    main()
