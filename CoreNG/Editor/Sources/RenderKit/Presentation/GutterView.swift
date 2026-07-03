import AppKit
import BufferKit

@MainActor
public final class GutterView: NSView {
    weak var documentView: DocumentView?
    var metrics: ViewportMetrics?
    var primaryCaretLine: () -> Int = { 0 }
    weak var markerProvider: GutterMarkerProvider?

    override public var isFlipped: Bool { true }

    // Match the editor font size so line heights align.
    let font: NSFont = NSFont(name: "SFMono-Regular", size: 11)
        ?? NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    let markerLaneWidth: CGFloat = 14
    let padding: CGFloat = 8

    var requiredWidth: CGFloat {
        // At least 3-digit width + lanes + padding; updates as doc grows.
        let lc = documentView?.cachedLineCount ?? 1
        let digits = max(3, Int(floor(log10(Double(max(1, lc)))) + 1))
        let charW = ("0" as NSString).size(withAttributes: [.font: font]).width
        return markerLaneWidth + CGFloat(digits) * charW + padding * 2
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard let m = metrics, let dv = documentView else { return }
        // Use a slightly lighter gutter background that adapts to the appearance.
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()

        // Right-edge separator — 1px, subtle.
        let sep = NSBezierPath()
        sep.move(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.minY))
        sep.line(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
        NSColor.separatorColor.setStroke()
        sep.lineWidth = 1
        sep.stroke()

        let clip = dv.enclosingScrollView?.contentView

        // Same pure clip-origin mapping as the document view's own passes — the gutter can
        // never disagree with the text about which line sits at which Y.
        var lineRange = dv.visibleLines(overdraw: 1)
        if lineRange.isEmpty && dv.cachedLineCount <= 1 { lineRange = 0..<1 }   // always show line 1
        let caretLine = primaryCaretLine()

        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let caretAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "SFMono-Regular", size: 11).map { NSFontManager.shared.convert($0, toHaveTrait: .boldFontMask) }
                ?? NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]

        for line in lineRange {
            // Local (non-compressed) Y, matching DocumentView's own line positions exactly —
            // frameY alone would overlap gutter numbers the same way it overlapped the text
            // (see DocumentView.localY) once a huge file compresses `scrollScale`.
            let docY = dv.localY(forLine: line)
            let y = docY - (clip?.bounds.minY ?? 0)
            let lh = m.lineHeight

            if line == caretLine {
                let band = NSRect(x: 0, y: y, width: bounds.width - 1, height: lh)
                NSColor.selectedTextBackgroundColor.withAlphaComponent(0.12).setFill()
                band.fill()
            }

            let label = "\(line + 1)" as NSString
            let attrs = line == caretLine ? caretAttrs : numAttrs
            let size = label.size(withAttributes: attrs)
            let x = bounds.maxX - padding - size.width
            let ty = y + (lh - size.height) / 2
            label.draw(at: NSPoint(x: x, y: ty), withAttributes: attrs)

            if let mp = markerProvider {
                for marker in mp.markers(forLine: line) {
                    let ms = (marker.symbol as NSString).size(withAttributes: numAttrs)
                    let mx = markerLaneWidth / 2 - ms.width / 2
                    (marker.symbol as NSString).draw(at: NSPoint(x: mx, y: ty), withAttributes: [.font: font, .foregroundColor: marker.color])
                }
            }
        }
    }
}
