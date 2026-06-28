//
//  main.swift  —  CodeDraft app-icon generator
//
//  Renders the CodeDraft website logo (see logo.html / index.html) to the macOS
//  app-icon PNG set. Every value mirrors the site's CSS + inline SVG so the app
//  icon is provably the same mark:
//
//    • rainbow conic ring  →  SwiftUI AngularGradient over the 8 site stops
//    • blurred rainbow halo →  same gradient, scaled out + .blur()
//    • dark core            →  RadialGradient #1d1726 → #100c17, lit top-left
//    • glyph                →  the exact SVG "C" arc + 2×3 rounded-dot matrix
//
//  Usage:  xcrun swiftc -O main.swift -o icongen && ./icongen <out-dir>
//  Emits  icon_<n>x<n>[@2x].png  for the standard mac appiconset sizes.
//
//  © 2026 Tanguy Salmon — Apache-2.0

import SwiftUI
import AppKit

// MARK: - Palette (verbatim from the site's --rb conic stops)

private func hex(_ s: String) -> Color {
    let v = UInt32(s, radix: 16) ?? 0
    return Color(.sRGB,
                 red: Double((v >> 16) & 0xff) / 255,
                 green: Double((v >> 8) & 0xff) / 255,
                 blue: Double(v & 0xff) / 255,
                 opacity: 1)
}

private let rainbow: [Color] = [
    "ff5e7e", "ff9d3e", "ffd23e", "4ade80",
    "38bdf8", "8b8bff", "c97bf4", "ff5e7e",
].map(hex)

private let coreTop = hex("1d1726")
private let coreBottom = hex("100c17")

/// The original bold glyph (heavy "C" + staggered dot matrix), shared with the
/// menu-bar StatusBarIcon. Loaded from glyph.png next to this source; it's a
/// dark-on-transparent master, tinted white via template rendering.
private let glyphImage: NSImage = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("glyph.png")
    let image = NSImage(contentsOf: url) ?? NSImage()
    image.isTemplate = true
    return image
}()


// MARK: - The glyph (exact SVG geometry, viewBox 0 0 100 100)

/// The open "C" arc: `M44 33 A 19 19 0 1 0 44 67` — a 19-radius arc, large sweep,
/// bulging left so the gap faces the dot matrix on the right.
private struct CGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 100        // unit → point scale
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        // Arc centre derived from the two endpoints (44,33)→(44,67), r=19.
        let center = p(52.4853, 50)
        path.addArc(center: center, radius: 19 * s,
                    startAngle: .degrees(180 + 63.435),   // endpoint (44,33)
                    endAngle: .degrees(180 - 63.435),      // endpoint (44,67)
                    clockwise: true)                       // major arc, bulging left
        return path
    }
}

/// The 2×3 grid of rounded dots (8×8, rx 2.4) at x∈{58,74}, y∈{32,46,60}.
private struct DotMatrix: View {
    let side: CGFloat
    var body: some View {
        let s = side / 100
        ForEach(Array([CGFloat(32), 46, 60].enumerated()), id: \.offset) { _, y in
            ForEach([CGFloat(58), 74], id: \.self) { x in
                RoundedRectangle(cornerRadius: 2.4 * s, style: .continuous)
                    .frame(width: 8 * s, height: 8 * s)
                    .position(x: (x + 4) * s, y: (y + 4) * s)
            }
        }
    }
}


// MARK: - The icon

private struct IconView: View {
    let side: CGFloat

    var body: some View {
        // All metrics are the site's, expressed as fractions of the 34px logo tile.
        let tile = side * 0.80
        let tileRadius = tile * 9 / 34
        let frame = tile * 2.8 / 34          // rainbow border thickness (fatter = glowier band)
        let coreSize = tile - 2 * frame
        let coreRadius = tile * 7 / 34
        let glyphBox = coreSize * 0.98       // master PNG has built-in padding
        let haloInset = tile * 3 / 34
        let haloSize = tile + 2 * haloInset
        let haloRadius = tile * 11 / 34
        let haloBlur = tile * 7 / 34

        // +30° so the rainbow "horizon" sits on a diagonal, not straight up.
        let conicRotation = 30.0
        let ring = AngularGradient(gradient: Gradient(colors: rainbow),
                                   center: .center,
                                   startAngle: .degrees(-90 + conicRotation),
                                   endAngle: .degrees(270 + conicRotation))

        ZStack {
            // Glow — layered saturated bloom so the rainbow reads as a bright neon
            // halo (normal blend keeps the colour vivid; no whitening).
            // 1) wide soft bloom; 2) tighter, denser rim hugging the tile.
            RoundedRectangle(cornerRadius: haloRadius, style: .continuous)
                .fill(ring)
                .frame(width: haloSize, height: haloSize)
                .blur(radius: haloBlur)
                .opacity(0.55)
            RoundedRectangle(cornerRadius: tileRadius * 1.06, style: .continuous)
                .fill(ring)
                .frame(width: tile * 1.10, height: tile * 1.10)
                .blur(radius: haloBlur * 0.5)
                .opacity(0.8)

            // Rainbow ring (the .ring layer) — full tile, dark core sits 2px inside.
            RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                .fill(ring)
                .frame(width: tile, height: tile)

            // Dark core (the .core layer): radial gradient lit from top-left.
            RoundedRectangle(cornerRadius: coreRadius, style: .continuous)
                .fill(RadialGradient(gradient: Gradient(colors: [coreTop, coreBottom]),
                                     center: UnitPoint(x: 0.30, y: 0.22),
                                     startRadius: 0,
                                     endRadius: coreSize * 0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: coreRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.06), lineWidth: max(1, side / 512))
                )
                .frame(width: coreSize, height: coreSize)

            // Glyph — the original bold "C" + staggered dot matrix from the master
            // PNG, tinted white, so the dock icon matches the menu-bar StatusBarIcon.
            Image(nsImage: glyphImage)
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(.white)
                .frame(width: glyphBox, height: glyphBox)
        }
        .frame(width: side, height: side)
    }
}


// MARK: - Render

@MainActor
private func renderPNG(side: CGFloat, to url: URL) {
    let renderer = ImageRenderer(content: IconView(side: side).frame(width: side, height: side))
    renderer.scale = 1
    renderer.isOpaque = false
    guard let cg = renderer.cgImage else {
        FileHandle.standardError.write(Data("failed to render \(Int(side))\n".utf8))
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: cg)
    rep.size = NSSize(width: side, height: side)
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try? data.write(to: url)
    print("wrote \(url.lastPathComponent)  (\(Int(side))px)")
}

let outDir = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: ".")

// (filename, pixel side) for the standard mac appiconset.
let targets: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

MainActor.assumeIsolated {
    for (name, side) in targets {
        renderPNG(side: side, to: outDir.appendingPathComponent(name))
    }
}
