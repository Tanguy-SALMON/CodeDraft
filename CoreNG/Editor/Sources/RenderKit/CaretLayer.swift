import AppKit

// Pure geometry for caret + selection drawing. Free functions so they are
// headless-testable (CaretGeometryTests) and allocation-free on the draw path.
enum CaretGeometry {

    @inline(__always)
    static func caretWidth(backingScale: CGFloat) -> CGFloat {
        backingScale >= 2 ? 1.5 : 1
    }

    // Caret rect for a line/x. x already includes leadingInset.
    @inline(__always)
    static func caretRect(lineY: CGFloat, x: CGFloat, lineHeight: CGFloat, backingScale: CGFloat) -> CGRect {
        CGRect(x: x, y: lineY, width: caretWidth(backingScale: backingScale), height: lineHeight)
    }

    // One selection-rect for the portion of `selRange` that lies on line [lineStart,lineEnd).
    // Returns nil if the selection does not intersect the line.
    // x0/x1 are resolved by the caller from the line layout (CTLine offsets).
    @inline(__always)
    static func selectionRectOnLine(
        selRange: Range<Int>,
        lineStart: Int,
        lineEnd: Int,
        lineY: CGFloat,
        lineHeight: CGFloat,
        x0: CGFloat,
        x1: CGFloat
    ) -> CGRect? {
        guard selRange.lowerBound < lineEnd && selRange.upperBound > lineStart else { return nil }
        return CGRect(x: x0, y: lineY, width: max(x1 - x0, 2), height: lineHeight)
    }

    // Union rect spanning two line indices, for dirty-rect invalidation of a
    // selection change (covers anything between old & new selection bounds).
    @inline(__always)
    static func invalidationRect(fromLineY y0: CGFloat, toLineY y1: CGFloat, lineHeight: CGFloat, width: CGFloat) -> CGRect {
        let lo = min(y0, y1)
        let hi = max(y0, y1) + lineHeight
        return CGRect(x: 0, y: lo, width: width, height: hi - lo)
    }
}
