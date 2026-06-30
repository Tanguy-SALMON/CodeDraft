import XCTest
@testable import RenderKit

final class IndentSettingsTests: XCTestCase {

    func test_spaces_unit_repeats_correct_count() {
        let s = IndentSettings(useSpaces: true, width: 4)
        XCTAssertEqual(s.unit, "    ")
    }

    func test_spaces_width_2() {
        let s = IndentSettings(useSpaces: true, width: 2)
        XCTAssertEqual(s.unit, "  ")
    }

    func test_tab_unit_is_single_tab() {
        let s = IndentSettings(useSpaces: false, width: 4)
        XCTAssertEqual(s.unit, "\t")
    }

    func test_tab_unit_width_independent() {
        // tab unit is always single \t regardless of width
        let s1 = IndentSettings(useSpaces: false, width: 2)
        let s2 = IndentSettings(useSpaces: false, width: 8)
        XCTAssertEqual(s1.unit, "\t")
        XCTAssertEqual(s2.unit, "\t")
    }

    func test_default_is_spaces_4() {
        let d = IndentSettings.default
        XCTAssertTrue(d.useSpaces)
        XCTAssertEqual(d.width, 4)
        XCTAssertEqual(d.unit, "    ")
    }

    func test_equatable() {
        let a = IndentSettings(useSpaces: true, width: 4)
        let b = IndentSettings(useSpaces: true, width: 4)
        let c = IndentSettings(useSpaces: false, width: 4)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }
}
