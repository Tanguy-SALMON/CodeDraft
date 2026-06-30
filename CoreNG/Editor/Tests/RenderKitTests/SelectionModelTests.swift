import XCTest
@testable import RenderKit

final class SelectionModelTests: XCTestCase {

    func test_isCaret_when_anchor_equals_head() {
        let s = SelectionModel(anchor: 5, head: 5)
        XCTAssertTrue(s.isCaret)
    }

    func test_not_caret_when_range() {
        let s = SelectionModel(anchor: 0, head: 10)
        XCTAssertFalse(s.isCaret)
    }

    func test_range_normalized_anchor_lt_head() {
        let s = SelectionModel(anchor: 3, head: 8)
        XCTAssertEqual(s.range, 3..<8)
    }

    func test_range_normalized_head_lt_anchor() {
        // backward selection: anchor=8, head=3
        let s = SelectionModel(anchor: 8, head: 3)
        XCTAssertEqual(s.range, 3..<8)
    }

    func test_collapse_makes_caret() {
        var s = SelectionModel(anchor: 0, head: 20)
        s.collapse(to: 7)
        XCTAssertTrue(s.isCaret)
        XCTAssertEqual(s.caret, 7)
    }

    func test_extend_moves_head_keeps_anchor() {
        var s = SelectionModel(anchor: 5, head: 5)
        s.extend(to: 15)
        XCTAssertEqual(s.anchor, 5)
        XCTAssertEqual(s.head, 15)
        XCTAssertEqual(s.range, 5..<15)
    }

    func test_zero_singleton() {
        XCTAssertEqual(SelectionModel.zero, SelectionModel(anchor: 0, head: 0))
        XCTAssertTrue(SelectionModel.zero.isCaret)
    }

    func test_caret_property_returns_head() {
        let s = SelectionModel(anchor: 2, head: 9)
        XCTAssertEqual(s.caret, 9)
    }

    func test_equatable() {
        let a = SelectionModel(anchor: 1, head: 5)
        let b = SelectionModel(anchor: 1, head: 5)
        let c = SelectionModel(anchor: 2, head: 5)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }
}
