import XCTest
import CoreGraphics
@testable import RenderKit

// Clean-room huge-file viewer: pure geometry math for LargeTextView.
// Guards the two regimes (exact / compressed) and the no-overlap invariant that
// the OLD viewport component failed.
final class LargeLineGeometryTests: XCTestCase {

    // MARK: Normal (uncompressed) regime — exact mapping

    func test_normal_isNotCompressed_andExactAbsoluteY() {
        let g = LargeLineGeometry(lineCount: 100, lineHeight: 16, topInset: 4)
        XCTAssertFalse(g.isCompressed)
        XCTAssertEqual(g.rawContentHeight, 8 + 100 * 16, accuracy: 0.001)
        XCTAssertEqual(g.frameHeight, g.rawContentHeight, accuracy: 0.001)
        XCTAssertEqual(g.absoluteY(forLine: 0), 4, accuracy: 0.001)
        XCTAssertEqual(g.absoluteY(forLine: 10), 4 + 160, accuracy: 0.001)
    }

    func test_normal_layout_returnsVisibleWindow_atAbsoluteY() {
        let g = LargeLineGeometry(lineCount: 100, lineHeight: 16, topInset: 4)
        let (range, firstY) = g.layout(clipOriginY: 100, clipHeight: 200, overdraw: 0)
        // first = floor((100-4)/16) = 6 ; last = ceil((300-4)/16) = 19
        XCTAssertEqual(range.lowerBound, 6)
        XCTAssertEqual(range.upperBound, 19)
        XCTAssertEqual(firstY, g.absoluteY(forLine: 6), accuracy: 0.001)
    }

    func test_normal_layout_clampsToDocumentBounds_withOverdraw() {
        let g = LargeLineGeometry(lineCount: 100, lineHeight: 16, topInset: 4)
        let (range, _) = g.layout(clipOriginY: 0, clipHeight: 100, overdraw: 8)
        XCTAssertEqual(range.lowerBound, 0, "overdraw must never go negative")
        XCTAssertLessThanOrEqual(range.upperBound, 100, "never past last line")
    }

    func test_emptyDocument_yieldsEmptyRange() {
        let g = LargeLineGeometry(lineCount: 0, lineHeight: 16)
        let (range, firstY) = g.layout(clipOriginY: 0, clipHeight: 200, overdraw: 8)
        XCTAssertTrue(range.isEmpty)
        XCTAssertEqual(firstY, g.topInset, accuracy: 0.001)
    }

    // MARK: Compressed regime — frame capped, proportional mapping, no overlap

    private func compressed() -> LargeLineGeometry {
        // 2M lines * 16pt = 32M > 12M cap -> compressed
        LargeLineGeometry(lineCount: 2_000_000, lineHeight: 16, topInset: 4, maxFrameHeight: 12_000_000)
    }

    func test_compressed_flagsAndFrameCap() {
        let g = compressed()
        XCTAssertTrue(g.isCompressed)
        XCTAssertEqual(g.frameHeight, 12_000_000, accuracy: 0.001)
    }

    func test_compressed_top_showsFirstLine() {
        let g = compressed()
        let (range, firstY) = g.layout(clipOriginY: 0, clipHeight: 800, overdraw: 0)
        XCTAssertEqual(range.lowerBound, 0)
        XCTAssertEqual(firstY, 0, accuracy: 0.001, "window anchored at clip top")
    }

    func test_compressed_bottom_reachesTrueLastLine() {
        let g = compressed()
        let clipH: CGFloat = 800
        let maxOrigin = g.frameHeight - clipH
        let (range, _) = g.layout(clipOriginY: maxOrigin, clipHeight: clipH, overdraw: 0)
        let visibleCount = Int((clipH / 16).rounded(.up))
        XCTAssertEqual(range.lowerBound, g.lineCount - visibleCount,
                       "scrolled to bottom must land on the last screenful")
        XCTAssertLessThanOrEqual(range.upperBound, g.lineCount)
    }

    // The invariant the OLD component violated: in compressed mode the drawn window
    // is always anchored at the clip origin and never exceeds the visible screenful,
    // so lines can never overlap regardless of scroll position.
    func test_compressed_neverOverlaps_atAnyScroll() {
        let g = compressed()
        let clipH: CGFloat = 900
        let maxOrigin = g.frameHeight - clipH
        for step in 0...20 {
            let y = maxOrigin * CGFloat(step) / 20
            let (range, firstY) = g.layout(clipOriginY: y, clipHeight: clipH, overdraw: 8)
            XCTAssertEqual(firstY, y, accuracy: 0.001)
            let visibleCount = Int((clipH / 16).rounded(.up))
            XCTAssertLessThanOrEqual(range.count, visibleCount + 8 + 1)
            XCTAssertGreaterThanOrEqual(range.lowerBound, 0)
            XCTAssertLessThanOrEqual(range.upperBound, g.lineCount)
        }
    }

    func test_clipOriginRoundTrip_normal_isMonotonic() {
        let g = LargeLineGeometry(lineCount: 100, lineHeight: 16, topInset: 4)
        let a = g.clipOriginY(toShowLine: 10, clipHeight: 200)
        let b = g.clipOriginY(toShowLine: 50, clipHeight: 200)
        XCTAssertLessThan(a, b, "revealing a later line scrolls further down")
    }
}
