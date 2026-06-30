import AppKit
import CoreText

struct InvisiblesRenderer {
    static let spaceGlyph = "·"
    static let tabGlyph = "→"
    static let newlineGlyph = "¬"

    func draw(line: RenderLine, origin: CGPoint, lineHeight: CGFloat, font: NSFont, in ctx: CGContext) {
        let color = NSColor.tertiaryLabelColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let text = line.text
        let lineAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]

        for (i, scalar) in text.unicodeScalars.enumerated() {
            let glyph: String?
            switch scalar.value {
            case 0x20: glyph = Self.spaceGlyph
            case 0x09: glyph = Self.tabGlyph
            case 0x0A: glyph = Self.newlineGlyph
            default: glyph = nil
            }
            guard let g = glyph else { continue }

            let prefix = String(text.unicodeScalars.prefix(i))
            let byteCol = prefix.utf8.count
            let x = origin.x + line.xOffset(forByteColumn: byteCol, attrs: lineAttrs)
            let y = origin.y + (lineHeight - font.ascender + font.descender) / 2
            (g as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
    }
}
