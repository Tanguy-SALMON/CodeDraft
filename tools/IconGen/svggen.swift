//
//  svggen.swift  —  emits logo.svg, a faithful, editable SVG of the CodeDraft mark.
//
//  Mirrors logo.html: conic rainbow ring (built as wedge segments so it renders in
//  ANY SVG viewer, not just browsers), blurred halo, dark radial core, and the
//  EXACT website glyph paths (the "C" arc + 2×3 dot matrix). Every part is a
//  labelled <g id="…"> so elements can be kept/removed individually.
//
//  Usage:  xcrun swiftc -O svggen.swift -o svggen && ./svggen > ../../logo.svg
//
//  © 2026 Tanguy Salmon — Apache-2.0

import Foundation

// 8 conic stops, verbatim from the site's --rb (first == last, seamless).
let stops: [(Double, Double, Double)] = [
    (0xff, 0x5e, 0x7e), (0xff, 0x9d, 0x3e), (0xff, 0xd2, 0x3e), (0x4a, 0xde, 0x80),
    (0x38, 0xbd, 0xf8), (0x8b, 0x8b, 0xff), (0xc9, 0x7b, 0xf4), (0xff, 0x5e, 0x7e),
]

func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// Interpolated rainbow colour at fraction f∈[0,1) across the 7 intervals.
func color(_ f: Double) -> String {
    let x = max(0, min(0.9999, f)) * 7
    let i = Int(x), t = x - Double(i)
    let (r0, g0, b0) = stops[i], (r1, g1, b1) = stops[i + 1]
    return String(format: "#%02x%02x%02x",
                  Int(lerp(r0, r1, t).rounded()),
                  Int(lerp(g0, g1, t).rounded()),
                  Int(lerp(b0, b1, t).rounded()))
}

// ── Geometry (1024 canvas, fractions from the 34px tile) ──────────────────
let S = 1024.0, c = 512.0
let tile = S * 0.80, tileOrigin = (S - tile) / 2
let tileR = tile * 9 / 34
let frame = tile * 2.8 / 34                                   // fatter = glowier band
let coreSize = tile - 2 * frame, coreOrigin = (S - coreSize) / 2
let coreR = tile * 7 / 34
let glyph = coreSize * 22 / 30, glyphOrigin = (S - glyph) / 2
let halo = tile * (1 + 6 / 34), haloOrigin = (S - halo) / 2
let haloR = tile * 11 / 34
let mid = tile * 1.10, midOrigin = (S - mid) / 2             // tighter, denser glow rim
let midR = tileR * 1.06

// ── Rainbow wedge fan (conic), drawn from centre out past the corners ─────
let N = 144, R = 820.0
let conicRotation = 30.0   // +30° so the rainbow "horizon" sits on a diagonal
var wedges = ""
for i in 0..<N {
    let a0 = (-90 + conicRotation + Double(i) / Double(N) * 360) * .pi / 180
    let a1 = (-90 + conicRotation + Double(i + 1) / Double(N) * 360 + 0.6) * .pi / 180  // overlap kills seams
    let x0 = c + R * cos(a0), y0 = c + R * sin(a0)
    let x1 = c + R * cos(a1), y1 = c + R * sin(a1)
    let fill = color((Double(i) + 0.5) / Double(N))
    wedges += String(format: "      <polygon points=\"%.1f,%.1f %.2f,%.2f %.2f,%.2f\" fill=\"%@\"/>\n",
                     c, c, x0, y0, x1, y1, fill)
}

func f2(_ v: Double) -> String { String(format: "%.2f", v) }

// ── Emit ──────────────────────────────────────────────────────────────────
print("""
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <!-- CodeDraft logo — faithful to logo.html. Each element is a labelled group. -->
  <defs>
    <clipPath id="tileClip"><rect x="\(f2(tileOrigin))" y="\(f2(tileOrigin))" width="\(f2(tile))" height="\(f2(tile))" rx="\(f2(tileR))"/></clipPath>
    <clipPath id="haloClip"><rect x="\(f2(haloOrigin))" y="\(f2(haloOrigin))" width="\(f2(halo))" height="\(f2(halo))" rx="\(f2(haloR))"/></clipPath>
    <clipPath id="midClip"><rect x="\(f2(midOrigin))" y="\(f2(midOrigin))" width="\(f2(mid))" height="\(f2(mid))" rx="\(f2(midR))"/></clipPath>
    <filter id="haloBlur" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="90"/>
    </filter>
    <filter id="midBlur" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="45"/>
    </filter>
    <radialGradient id="coreGrad" cx="0.30" cy="0.22" r="0.92">
      <stop offset="0" stop-color="#1d1726"/>
      <stop offset="0.70" stop-color="#100c17"/>
      <stop offset="1" stop-color="#100c17"/>
    </radialGradient>
    <g id="rainbowFan">
\(wedges)    </g>
  </defs>

  <!-- background (remove this rect for a transparent logo) -->
  <rect id="background" width="1024" height="1024" fill="#0e0e14"/>

  <!-- 1 · rainbow halo — layered saturated bloom (wide soft + tighter dense rim) -->
  <use id="halo" href="#rainbowFan" clip-path="url(#haloClip)" filter="url(#haloBlur)" opacity="0.55"/>
  <use id="halo-rim" href="#rainbowFan" clip-path="url(#midClip)" filter="url(#midBlur)" opacity="0.8"/>

  <!-- 2 · rainbow ring (full conic; the dark core sits 2px inside, leaving the frame) -->
  <use id="rainbow-ring" href="#rainbowFan" clip-path="url(#tileClip)"/>

  <!-- 3 · dark core -->
  <g id="dark-core">
    <rect x="\(f2(coreOrigin))" y="\(f2(coreOrigin))" width="\(f2(coreSize))" height="\(f2(coreSize))" rx="\(f2(coreR))" fill="url(#coreGrad)"/>
    <rect x="\(f2(coreOrigin))" y="\(f2(coreOrigin))" width="\(f2(coreSize))" height="\(f2(coreSize))" rx="\(f2(coreR))" fill="none" stroke="#ffffff" stroke-opacity="0.06" stroke-width="2"/>
  </g>

  <!-- 4 · glyph (EXACT website paths, viewBox 0..100, scaled into the core) -->
  <g id="glyph" transform="translate(\(f2(glyphOrigin)),\(f2(glyphOrigin))) scale(\(f2(glyph / 100)))" fill="#ffffff">
    <g id="glyph-C" fill="none" stroke="#ffffff" stroke-width="9" stroke-linecap="round">
      <path d="M44 33 A 19 19 0 1 0 44 67"/>
    </g>
    <g id="glyph-dots">
      <rect x="58" y="32" width="8" height="8" rx="2.4"/>
      <rect x="74" y="32" width="8" height="8" rx="2.4"/>
      <rect x="58" y="46" width="8" height="8" rx="2.4"/>
      <rect x="74" y="46" width="8" height="8" rx="2.4"/>
      <rect x="58" y="60" width="8" height="8" rx="2.4"/>
      <rect x="74" y="60" width="8" height="8" rx="2.4"/>
    </g>
  </g>
</svg>
""")
