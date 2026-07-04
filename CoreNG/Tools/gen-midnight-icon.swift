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

// ---- glyph -----------------------------------------------------------------
// Two designs live here; pick with the 2nd CLI arg (default "cmatrix"):
//   ellipsis : "{…}" braces + three cyan dots top-left, plus a bottom-right echo dot
//   cmatrix  : the classic open white "C" + a 2×3 cyan dot matrix, tucked top-left,
//              no dangling/trailing dot
let design = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "cmatrix"
let white = col(1, 1, 1)
let cyan  = col(0.102, 0.980, 0.851)   // #1afad9

func dot(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: CGColor) {
    let rect = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: side * 0.32, cornerHeight: side * 0.32, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
}

// "{…} Corner Echo" — braces top-left + one cyan echo dot bottom-right (v7 concept).
func drawEllipsis() {
    let glyph = [
        ".##...##.",
        ".#.....#.",
        ".#.....#.",
        "#..***..#",
        ".#.....#.",
        ".#.....#.",
        ".##...##.",
    ]
    let dotSize: CGFloat = 7, gap: CGFloat = 3.5
    let cols = 9, rows = glyph.count
    let leftMargin: CGFloat = 28, topMargin: CGFloat = 36
    let gx0 = leftMargin + dotSize / 2
    let gy0 = topMargin + dotSize / 2
    for r in 0..<rows {
        let line = Array(glyph[r])
        for c in 0..<cols {
            let ch = c < line.count ? line[c] : " "
            guard ch == "#" || ch == "*" else { continue }
            let x = gx0 + CGFloat(c) * (dotSize + gap)
            let y = gy0 + CGFloat(r) * (dotSize + gap)
            dot(x, y, dotSize, ch == "*" ? cyan : white)
        }
    }
    dot(150, 150, 13, cyan)   // the bottom-right echo dot
}

// The classic open white "C" + a 2×3 cyan dot matrix, scaled from the original
// StatusBarLogo (SVG viewBox origin 160,235) and placed in the top-left quarter.
// The trailing 7th ("dangling") dot is dropped. SVG y-down maps onto the icon's y-down field.
func drawCMatrix() {
    let svgMinX: CGFloat = 175, svgMinY: CGFloat = 250   // visual bbox top-left (incl. stroke)
    let svgW: CGFloat = 945                                // full width incl. the trailing dot
    let targetX: CGFloat = 28, targetY: CGFloat = 34, targetW: CGFloat = 95
    let k = targetW / svgW
    func m(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: targetX + (x - svgMinX) * k, y: targetY + (y - svgMinY) * k)
    }
    // open "C" (opens to the right, toward the dots)
    ctx.saveGState()
    ctx.setStrokeColor(white)
    ctx.setLineWidth(195 * k)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: m(477.5, 347.5))
    ctx.addLine(to: m(407.5, 347.5))
    ctx.addArc(tangent1End: m(272.5, 347.5), tangent2End: m(272.5, 482.5), radius: 135 * k)
    ctx.addLine(to: m(272.5, 667.5))
    ctx.addArc(tangent1End: m(272.5, 802.5), tangent2End: m(407.5, 802.5), radius: 135 * k)
    ctx.addLine(to: m(477.5, 802.5))
    ctx.strokePath()
    ctx.restoreGState()
    // dot matrix — 2×3 grid plus the trailing dot. Filled with a blue → dark-blue gradient
    // clipped to the union of the dot shapes, so the whole matrix reads as one gradient sweep.
    let dots: [(CGFloat, CGFloat, CGFloat)] = [
        (625, 258, 130), (815, 258, 130),
        (625, 505, 130), (815, 505, 130), (1010, 515, 110),   // trailing dot
        (625, 752, 130), (815, 752, 130),
    ]
    let dotsPath = CGMutablePath()
    for (x, y, s) in dots {
        let c = m(x + s / 2, y + s / 2)
        let side = s * k
        let rect = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        dotsPath.addPath(CGPath(roundedRect: rect, cornerWidth: side * 0.32, cornerHeight: side * 0.32, transform: nil))
    }
    ctx.saveGState()
    ctx.addPath(dotsPath)
    ctx.clip()
    let bb = dotsPath.boundingBox
    let matrixGrad = CGGradient(colorsSpace: cs,
                                colors: [col(0.102, 0.980, 0.851),   // cyan #1AFAD9
                                         col(0.090, 0.259, 0.820)]   // royal blue #1742D1
                                        as CFArray,
                                locations: [0, 1])!
    ctx.drawLinearGradient(matrixGrad,
                           start: CGPoint(x: bb.minX, y: bb.minY),   // top-left (lighter)
                           end: CGPoint(x: bb.maxX, y: bb.maxY),     // bottom-right (darker)
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

switch design {
case "ellipsis": drawEllipsis()
default:         drawCMatrix()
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
