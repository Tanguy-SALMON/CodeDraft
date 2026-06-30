import XCTest
@testable import Features

final class MinimapTests: XCTestCase {

    // MARK: - thumbRect logic

    func testThumbRectCoversFullHeightWhenAllVisible() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 200)
        let thumb = metrics.thumbRect(visibleStart: 0, visibleEnd: 100)
        XCTAssertEqual(thumb.minY, 0, "Thumb should start at top when all lines visible")
        XCTAssertEqual(thumb.height, 200, accuracy: 0.01, "Thumb should span full height")
    }

    func testThumbRectForFirstHalf() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 200)
        let thumb = metrics.thumbRect(visibleStart: 0, visibleEnd: 50)
        XCTAssertEqual(thumb.minY, 0, accuracy: 0.01, "Thumb should start at top")
        XCTAssertEqual(thumb.height, 100, accuracy: 0.01, "Thumb should be half the minimap height")
    }

    func testThumbRectForSecondHalf() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 200)
        let thumb = metrics.thumbRect(visibleStart: 50, visibleEnd: 100)
        XCTAssertEqual(thumb.minY, 100, accuracy: 0.01, "Thumb should start at midpoint")
        XCTAssertEqual(thumb.height, 100, accuracy: 0.01, "Thumb should be half the minimap height")
    }

    func testThumbRectForMiddleWindow() {
        let metrics = MinimapMetrics(totalLines: 200, minimapHeight: 400)
        let thumb = metrics.thumbRect(visibleStart: 50, visibleEnd: 150)
        XCTAssertEqual(thumb.minY, 100, accuracy: 0.01)
        XCTAssertEqual(thumb.height, 200, accuracy: 0.01)
    }

    func testThumbRectEmptyDocument() {
        let metrics = MinimapMetrics(totalLines: 0, minimapHeight: 200)
        let thumb = metrics.thumbRect(visibleStart: 0, visibleEnd: 0)
        XCTAssertEqual(thumb, .zero, "Empty document should produce zero rect")
    }

    // MARK: - scrollFraction

    func testScrollFractionTopClick() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let frac = metrics.scrollFraction(forClickY: 0)
        XCTAssertEqual(frac, 0.0, accuracy: 0.001, "Click at top should give fraction 0")
    }

    func testScrollFractionBottomClick() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let frac = metrics.scrollFraction(forClickY: 400)
        XCTAssertEqual(frac, 1.0, accuracy: 0.001, "Click at bottom should give fraction 1")
    }

    func testScrollFractionMiddleClick() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let frac = metrics.scrollFraction(forClickY: 200)
        XCTAssertEqual(frac, 0.5, accuracy: 0.001, "Click at middle should give fraction 0.5")
    }

    func testScrollFractionClampsAbove1() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let frac = metrics.scrollFraction(forClickY: 800)
        XCTAssertEqual(frac, 1.0, accuracy: 0.001, "Fraction above 1 should be clamped to 1")
    }

    func testScrollFractionClampsBelow0() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let frac = metrics.scrollFraction(forClickY: -100)
        XCTAssertEqual(frac, 0.0, accuracy: 0.001, "Fraction below 0 should be clamped to 0")
    }

    // MARK: - startLine from scroll fraction

    func testStartLineFromFractionZero() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let line = metrics.startLine(forScrollFraction: 0)
        XCTAssertEqual(line, 0, "Fraction 0 should map to line 0")
    }

    func testStartLineFromFractionHalf() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let line = metrics.startLine(forScrollFraction: 0.5)
        XCTAssertEqual(line, 50, "Fraction 0.5 should map to line 50 of 100")
    }

    func testStartLineFromFractionOne() {
        let metrics = MinimapMetrics(totalLines: 100, minimapHeight: 400)
        let line = metrics.startLine(forScrollFraction: 1.0)
        XCTAssertEqual(line, 100, "Fraction 1 should map to line 100 (last)")
    }
}
