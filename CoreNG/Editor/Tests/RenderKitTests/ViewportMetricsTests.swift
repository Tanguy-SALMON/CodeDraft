import XCTest
import AppKit
@testable import RenderKit

final class ViewportMetricsTests: XCTestCase {
    var m: ViewportMetrics!

    override func setUp() { m = ViewportMetrics() }

    // lineHeight must be positive
    func test_lineHeight_positive() {
        XCTAssertGreaterThan(m.lineHeight, 0)
    }

    // small file: scrollScale == 1, frameHeight == logical
    func test_frameHeight_small_file_no_scale() {
        let n = 100
        let (h, scale) = m.frameHeight(lineCount: n)
        XCTAssertEqual(scale, 1.0)
        XCTAssertEqual(h, CGFloat(n) * m.lineHeight, accuracy: 0.001)
    }

    // large file: scrollScale > 1, frameHeight capped at maxLayerHeight
    func test_frameHeight_large_file_capped() {
        let n = 10_000_000
        let (h, scale) = m.frameHeight(lineCount: n)
        XCTAssertEqual(h, m.maxLayerHeight, accuracy: 0.001)
        XCTAssertGreaterThan(scale, 1.0)
        let logical = CGFloat(n) * m.lineHeight
        XCTAssertEqual(scale, logical / m.maxLayerHeight, accuracy: 0.001)
    }

    // 1M lines still exceeds maxLayerHeight=10M? - depends on lineHeight
    // At 17px/line, 1M lines = 17M px > 10M
    func test_frameHeight_million_lines_behavior() {
        let n = 1_000_000
        let logical = CGFloat(n) * m.lineHeight
        let (h, scale) = m.frameHeight(lineCount: n)
        if logical > m.maxLayerHeight {
            XCTAssertEqual(h, m.maxLayerHeight, accuracy: 0.001)
            XCTAssertGreaterThan(scale, 1.0)
        } else {
            XCTAssertEqual(scale, 1.0)
        }
    }

    // visibleLineRange: at top, scale=1 should return lines starting from 0
    func test_visibleLineRange_at_top() {
        let rect = CGRect(x: 0, y: 0, width: 800, height: 800)
        let r = m.visibleLineRange(visibleRect: rect, lineCount: 10_000, scrollScale: 1.0, overdraw: 0)
        XCTAssertEqual(r.lowerBound, 0)
        XCTAssertGreaterThan(r.upperBound, 0)
        // should be roughly 800/lineHeight lines
        let expected = Int(ceil(800.0 / m.lineHeight))
        XCTAssertEqual(r.upperBound, expected)
    }

    // visibleLineRange: overdraw adds padding
    func test_visibleLineRange_overdraw_padding() {
        let rect = CGRect(x: 0, y: 0, width: 800, height: 800)
        let r0 = m.visibleLineRange(visibleRect: rect, lineCount: 10_000, scrollScale: 1.0, overdraw: 0)
        let r4 = m.visibleLineRange(visibleRect: rect, lineCount: 10_000, scrollScale: 1.0, overdraw: 4)
        XCTAssertLessThanOrEqual(r4.lowerBound, r0.lowerBound)
        XCTAssertGreaterThanOrEqual(r4.upperBound, r0.upperBound)
    }

    // visibleLineRange: clamped to lineCount
    func test_visibleLineRange_clamp_to_lineCount() {
        let rect = CGRect(x: 0, y: 0, width: 800, height: 800)
        let r = m.visibleLineRange(visibleRect: rect, lineCount: 5, scrollScale: 1.0, overdraw: 4)
        XCTAssertLessThanOrEqual(r.upperBound, 5)
    }

    // frameY / line round-trip: line(atFrameY(frameY(i))) == i
    func test_roundTrip_frameY_line() {
        for i in [0, 1, 5, 100, 999] {
            let y = m.frameY(forLine: i, scrollScale: 1.0)
            // add half lineHeight to land in the middle of the line
            let recovered = m.line(atFrameY: y + m.lineHeight * 0.5, scrollScale: 1.0, lineCount: 10_000)
            XCTAssertEqual(recovered, i, "round-trip failed for line \(i)")
        }
    }

    // frameY with scrollScale=2: positions are compressed
    func test_frameY_with_scale() {
        let y1 = m.frameY(forLine: 10, scrollScale: 1.0)
        let y2 = m.frameY(forLine: 10, scrollScale: 2.0)
        XCTAssertGreaterThan(y1, y2)  // higher scale = compressed
    }

    // lineRange(intersecting) with no overdraw covers only dirty area
    func test_lineRange_intersecting_subset() {
        // Show lines 10..20 in a 50-line doc
        let lineY0 = m.frameY(forLine: 10, scrollScale: 1.0)
        let lineY1 = m.frameY(forLine: 20, scrollScale: 1.0) + m.lineHeight
        let rect = CGRect(x: 0, y: lineY0, width: 800, height: lineY1 - lineY0)
        let r = m.lineRange(intersecting: rect, lineCount: 100, scrollScale: 1.0)
        XCTAssertEqual(r.lowerBound, 10)
        XCTAssertLessThanOrEqual(r.upperBound, 21)
    }

    // empty lineCount returns empty range
    func test_visibleLineRange_zero_lineCount() {
        let r = m.visibleLineRange(visibleRect: CGRect(x: 0, y: 0, width: 800, height: 800), lineCount: 0, scrollScale: 1.0)
        XCTAssertTrue(r.isEmpty)
    }
}
