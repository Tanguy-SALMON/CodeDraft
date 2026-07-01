import AppKit

public struct ViewportMetrics {
    public let lineHeight: CGFloat
    public let maxLayerHeight: CGFloat = 10_000_000

    /// Default line-spacing multiple applied to the natural font height — a bit airier than the
    /// tight default so long dumps stay legible. Overridable per surface.
    public static let lineSpacing: CGFloat = 1.45

    public init(font: NSFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                lineSpacing: CGFloat = ViewportMetrics.lineSpacing) {
        lineHeight = ceil((font.ascender - font.descender + font.leading) * lineSpacing)
    }

    public func frameHeight(lineCount n: Int) -> (height: CGFloat, scrollScale: CGFloat) {
        let logical = CGFloat(n) * lineHeight
        if logical <= maxLayerHeight {
            return (logical, 1.0)
        }
        return (maxLayerHeight, logical / maxLayerHeight)
    }

    public func visibleLineRange(visibleRect: CGRect, lineCount: Int, scrollScale: CGFloat, overdraw: Int = 4) -> Range<Int> {
        guard lineCount > 0 else { return 0..<0 }
        let lo = max(0, Int((visibleRect.minY * scrollScale) / lineHeight) - overdraw)
        let hi = min(lineCount, Int(ceil(visibleRect.maxY * scrollScale / lineHeight)) + overdraw)
        guard lo < hi else { return 0..<0 }
        return lo..<hi
    }

    public func frameY(forLine line: Int, scrollScale: CGFloat) -> CGFloat {
        CGFloat(line) * lineHeight / scrollScale
    }

    public func line(atFrameY y: CGFloat, scrollScale: CGFloat, lineCount: Int) -> Int {
        let l = Int((y * scrollScale) / lineHeight)
        return min(max(0, l), max(0, lineCount - 1))
    }

    public func lineRange(intersecting rect: CGRect, lineCount: Int, scrollScale: CGFloat) -> Range<Int> {
        guard lineCount > 0 else { return 0..<0 }
        let lo = max(0, Int((rect.minY * scrollScale) / lineHeight))
        let hi = min(lineCount, Int(ceil(rect.maxY * scrollScale / lineHeight)))
        guard lo < hi else { return 0..<0 }
        return lo..<hi
    }
}
