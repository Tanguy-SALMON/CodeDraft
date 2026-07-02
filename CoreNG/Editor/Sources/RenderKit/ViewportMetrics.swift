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

    /// Real lines needed to cover `heightPoints` at natural (uncompressed) line height. Used to
    /// bound `visibleLineRange`/`lineRange(intersecting:)` — see the note on `frameY` for why the
    /// naive `rect.maxY * scrollScale / lineHeight` formula overcounts once `scrollScale > 1`.
    private func naturalRowCount(for heightPoints: CGFloat) -> Int {
        Int(ceil(heightPoints / lineHeight))
    }

    /// Shared implementation for `visibleLineRange`/`lineRange(intersecting:)`: a natural-height-
    /// sized consecutive real-line window anchored to the given (possibly compressed) rect.
    ///
    /// Near the bottom of a compressed (`scrollScale > 1`) document, anchoring forward from the
    /// compressed `minY` formula falls short of the file's true last line by a whole screen's
    /// worth of *real* lines: the clip view can only scroll until its bottom edge reaches the
    /// document's (capped) total height, so its top edge is a full screen short of that edge —
    /// and at high compression that missing screen represents far more real lines than the
    /// natural window shows. Special-casing "scrolled to the very bottom" to anchor backward from
    /// `lineCount` (rather than forward from the undershooting `minY` estimate) is what lets a
    /// Cmd+End jump actually land on the file's real last lines instead of stalling ~1,000+ lines
    /// short of them.
    private func naturalRange(minY: CGFloat, maxY: CGFloat, lineCount: Int, scrollScale: CGFloat, pad: Int) -> Range<Int> {
        guard lineCount > 0 else { return 0..<0 }
        let rows = naturalRowCount(for: maxY - minY) + 2 * pad
        let (totalHeight, _) = frameHeight(lineCount: lineCount)
        if maxY >= totalHeight - 1 {
            let hi = lineCount
            return max(0, hi - rows)..<hi
        }
        let lo = max(0, Int((minY * scrollScale) / lineHeight) - pad)
        let hi = min(lineCount, lo + rows)
        guard lo < hi else { return 0..<0 }
        return lo..<hi
    }

    public func visibleLineRange(visibleRect: CGRect, lineCount: Int, scrollScale: CGFloat, overdraw: Int = 4) -> Range<Int> {
        naturalRange(minY: visibleRect.minY, maxY: visibleRect.maxY,
                     lineCount: lineCount, scrollScale: scrollScale, pad: overdraw)
    }

    /// The line's position in the (possibly compressed) SCROLLBAR coordinate space — i.e. where a
    /// line sits within the document view's total (capped) frame height. This is the right
    /// function for anything that must stay consistent with `frameHeight`'s total (scrollbar
    /// sizing, mapping a scroll offset to an approximate line). It is **NOT** safe to use directly
    /// as the on-screen draw position of an individual line once `scrollScale > 1`: consecutive
    /// lines would only be `lineHeight / scrollScale` apart — a fraction of a line height — so
    /// drawing full-size glyphs at that spacing makes many lines overlap (`DocumentView.localY`
    /// is the function that corrects this for drawing/hit-testing).
    func frameY(forLine line: Int, scrollScale: CGFloat) -> CGFloat {
        CGFloat(line) * lineHeight / scrollScale
    }

    /// Inverse of `frameY` — only meaningful in the same compressed scrollbar space (e.g. mapping
    /// a scrollbar drag to an approximate target line). See `DocumentView.line(atLocalY:)` for the
    /// point-accurate inverse used by mouse hit-testing.
    func line(atFrameY y: CGFloat, scrollScale: CGFloat, lineCount: Int) -> Int {
        let l = Int((y * scrollScale) / lineHeight)
        return min(max(0, l), max(0, lineCount - 1))
    }

    public func lineRange(intersecting rect: CGRect, lineCount: Int, scrollScale: CGFloat) -> Range<Int> {
        naturalRange(minY: rect.minY, maxY: rect.maxY, lineCount: lineCount, scrollScale: scrollScale, pad: 0)
    }
}
