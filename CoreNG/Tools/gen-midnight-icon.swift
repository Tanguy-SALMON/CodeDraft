// gen-midnight-icon.swift — render the "Midnight" CodeDraft app icon to a 1024² PNG.
//
// Mirrors concept #4 from icon-suggestions.html: a near-black superellipse squircle
// (radial #26262e→#0f0f13, top-lit) with the white "C + code-grid" mark and one cyan
// (#1afad9) accent block. Pure CoreGraphics/ImageIO — no external deps.
//
//   swift Tools/gen-midnight-icon.swift Resources/app-icon.png
//
import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

let SIZE = 1024
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app-icon.png"
let cs = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(data: nil, width: SIZE, height: SIZE, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("CGContext")
}

// Work in a 200×200, y-down field (matches the SVG concept coords).
let s = CGFloat(SIZE) / 200.0
ctx.translateBy(x: 0, y: CGFloat(SIZE))
ctx.scaleBy(x: s, y: -s)
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high

func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}
func rad(_ d: CGFloat) -> CGFloat { d * .pi / 180 }

// Apple-style superellipse squircle in a `size`×`size` box.
func squircle(_ size: CGFloat, n: CGFloat = 5, steps: Int = 256) -> CGPath {
    let p = CGMutablePath(); let c = size / 2
    for i in 0...steps {
        let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(steps)
        let ct = cos(t), st = sin(t)
        let x = c + c * (ct < 0 ? -1 : 1) * pow(abs(ct), 2 / n)
        let y = c + c * (st < 0 ? -1 : 1) * pow(abs(st), 2 / n)
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
    }
    p.closeSubpath(); return p
}

// ---- background (clipped to the squircle; corners stay transparent) ----
ctx.saveGState()
ctx.addPath(squircle(200)); ctx.clip()

let bg = CGGradient(colorsSpace: cs,
                    colors: [col(0.149, 0.149, 0.180), col(0.059, 0.059, 0.075)] as CFArray,
                    locations: [0, 1])!
ctx.drawRadialGradient(bg, startCenter: CGPoint(x: 100, y: 4), startRadius: 0,
                       endCenter: CGPoint(x: 100, y: 70), endRadius: 235,
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// subtle top gloss
let gloss = CGGradient(colorsSpace: cs,
                       colors: [col(1, 1, 1, 0.13), col(1, 1, 1, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 100, y: 0), end: CGPoint(x: 100, y: 96), options: [])
ctx.restoreGState()

// ---- glyph: "Echo" — white open "C" + three cyan dots mirroring its curve ----
// (Concept "Echo" from logo-suggestions-v3.html: the dots answer the C with a reverse arc.)
let white = col(1, 1, 1)
let cyan  = col(0.102, 0.980, 0.851)   // #1afad9

// open "C" (opens to the right, toward the dots). Vertical half-gap h at radius r sets the
// opening half-angle = asin(h/r); the arc sweeps the long way round, leaving the right open.
let cx: CGFloat = 78, cy: CGFloat = 100, r: CGFloat = 34, h: CGFloat = 26
let theta = asin(h / r) * 180 / .pi
ctx.saveGState()
ctx.setStrokeColor(white)
ctx.setLineWidth(17)
ctx.setLineCap(.round)
ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r,
           startAngle: rad(theta), endAngle: rad(360 - theta), clockwise: false)
ctx.strokePath()
ctx.restoreGState()

// three cyan rounded-square dots forming a small reverse-arc that echoes the C
func dot(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: CGColor) {
    let rect = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: side * 0.32, cornerHeight: side * 0.32, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
}
for (x, y) in [(140, 82), (156, 100), (140, 118)] {
    dot(CGFloat(x), CGFloat(y), 13, cyan)
}

// ---- export PNG ----
guard let img = ctx.makeImage() else { fatalError("makeImage") }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("dest")
}
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("finalize") }
print("wrote \(outPath) (\(SIZE)×\(SIZE))")
