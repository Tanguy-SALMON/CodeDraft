import XCTest
@testable import RenderKit

final class WrapControllerTests: XCTestCase {
    var config: PresentationConfig!
    var wc: WrapController!

    override func setUp() {
        config = PresentationConfig()
        wc = WrapController(config: config)
    }

    // wrap OFF -> infinite container width
    func test_containerWidth_wrapOff_infinite() {
        config.softWrap = false
        let w = wc.containerWidth(viewport: 800, gutter: 50)
        XCTAssertEqual(w, .greatestFiniteMagnitude)
    }

    // wrap ON -> finite width = viewport - gutter
    func test_containerWidth_wrapOn_finite() {
        config.softWrap = true
        let w = wc.containerWidth(viewport: 800, gutter: 50)
        XCTAssertEqual(w, 750)
    }

    // wrap ON with small gutter
    func test_containerWidth_wrapOn_smallGutter() {
        config.softWrap = true
        let w = wc.containerWidth(viewport: 600, gutter: 30)
        XCTAssertEqual(w, 570)
    }

    // cachedRows returns nil before recording
    func test_cachedRows_nil_initially() {
        XCTAssertNil(wc.cachedRows(line: 5))
    }

    // recordVisualRows stores count
    func test_recordVisualRows_stores() {
        wc.recordVisualRows(line: 3, count: 2)
        XCTAssertEqual(wc.cachedRows(line: 3), 2)
    }

    // averageRows starts at 1.0
    func test_averageRows_initial() {
        XCTAssertEqual(wc.averageRows, 1.0)
    }

    // averageRows updates with recorded data
    func test_averageRows_updates() {
        wc.recordVisualRows(line: 0, count: 3)
        wc.recordVisualRows(line: 1, count: 1)
        XCTAssertEqual(wc.averageRows, 2.0, accuracy: 0.001)
    }

    // reset clears cache
    func test_reset_clears() {
        wc.recordVisualRows(line: 0, count: 5)
        wc.reset()
        XCTAssertNil(wc.cachedRows(line: 0))
        XCTAssertEqual(wc.averageRows, 1.0)
    }

    // estimatedHeight with single rows = lineCount * lineHeight
    func test_estimatedHeight_no_wrap() {
        let h = wc.estimatedHeight(lineCount: 100, lineHeight: 17)
        XCTAssertEqual(h, 1700, accuracy: 0.001)
    }

    // estimatedHeight with recorded multi-row lines
    func test_estimatedHeight_with_wrap() {
        wc.recordVisualRows(line: 0, count: 4)
        wc.recordVisualRows(line: 1, count: 4)
        // averageRows = 4
        let h = wc.estimatedHeight(lineCount: 10, lineHeight: 17)
        XCTAssertEqual(h, 10 * 4 * 17, accuracy: 0.001)
    }
}
