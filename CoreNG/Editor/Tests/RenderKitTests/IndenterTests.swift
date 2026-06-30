import XCTest
@testable import RenderKit

final class IndenterTests: XCTestCase {

    // MARK: - leadingWhitespace

    func test_leadingWhitespace_no_indent() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.leadingWhitespace(of: "foo"), "")
    }

    func test_leadingWhitespace_spaces() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.leadingWhitespace(of: "    foo"), "    ")
    }

    func test_leadingWhitespace_tabs() {
        let i = Indenter(settings: IndentSettings(useSpaces: false, width: 4))
        XCTAssertEqual(i.leadingWhitespace(of: "\t\tfoo"), "\t\t")
    }

    func test_leadingWhitespace_empty_line() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.leadingWhitespace(of: ""), "")
    }

    func test_leadingWhitespace_only_whitespace() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.leadingWhitespace(of: "   "), "   ")
    }

    // MARK: - autoIndentString

    func test_autoIndent_no_indent() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.autoIndentString(forLine: "foo"), "\n")
    }

    func test_autoIndent_copies_spaces() {
        let i = Indenter(settings: .default)
        XCTAssertEqual(i.autoIndentString(forLine: "    bar"), "\n    ")
    }

    func test_autoIndent_copies_tabs() {
        let i = Indenter(settings: IndentSettings(useSpaces: false, width: 4))
        XCTAssertEqual(i.autoIndentString(forLine: "\tbaz"), "\n\t")
    }

    // MARK: - indent

    func test_indent_single_line_spaces() {
        var i = Indenter(settings: IndentSettings(useSpaces: true, width: 2))
        let edits = i.indent(lineOffsets: [(line: 0, byteOffset: 0)])
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits[0].byteOffset, 0)
        XCTAssertEqual(edits[0].insertion, "  ")
        XCTAssertEqual(edits[0].deleteCount, 0)
    }

    func test_indent_multiple_lines_returns_descending_order() {
        var i = Indenter(settings: .default)
        let edits = i.indent(lineOffsets: [(line: 0, byteOffset: 0), (line: 1, byteOffset: 10), (line: 2, byteOffset: 20)])
        // descending by byteOffset
        XCTAssertEqual(edits[0].byteOffset, 20)
        XCTAssertEqual(edits[1].byteOffset, 10)
        XCTAssertEqual(edits[2].byteOffset, 0)
    }

    func test_indent_tabs() {
        var i = Indenter(settings: IndentSettings(useSpaces: false, width: 4))
        let edits = i.indent(lineOffsets: [(line: 0, byteOffset: 5)])
        XCTAssertEqual(edits[0].insertion, "\t")
    }

    // MARK: - outdent

    func test_outdent_removes_spaces() {
        var i = Indenter(settings: IndentSettings(useSpaces: true, width: 4))
        let edits = i.outdent(lineTexts: [(byteOffset: 0, text: "    foo")])
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits[0].deleteCount, 4)
        XCTAssertEqual(edits[0].insertion, "")
    }

    func test_outdent_partial_spaces_removes_what_exists() {
        var i = Indenter(settings: IndentSettings(useSpaces: true, width: 4))
        // only 2 spaces but width is 4
        let edits = i.outdent(lineTexts: [(byteOffset: 0, text: "  foo")])
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits[0].deleteCount, 2)
    }

    func test_outdent_no_whitespace_skipped() {
        var i = Indenter(settings: .default)
        let edits = i.outdent(lineTexts: [(byteOffset: 0, text: "foo")])
        XCTAssertEqual(edits.count, 0)
    }

    func test_outdent_tab() {
        var i = Indenter(settings: IndentSettings(useSpaces: false, width: 4))
        let edits = i.outdent(lineTexts: [(byteOffset: 0, text: "\tfoo")])
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits[0].deleteCount, 1)  // one \t byte
    }

    // MARK: - reflow

    func test_reflow_tabs_to_spaces() {
        let i = Indenter(settings: .default)
        let source = IndentSettings(useSpaces: false, width: 4)
        let target = IndentSettings(useSpaces: true, width: 4)
        let lines: [(byteOffset: Int, text: String)] = [
            (0, "\tfoo"),
            (10, "\t\tbar"),
            (25, "baz")  // no indent, skipped
        ]
        let edits = i.reflow(lines: lines, from: source, to: target)
        // should produce edits for lines with whitespace that differs
        XCTAssertEqual(edits.count, 2)
        // sorted descending by byteOffset
        XCTAssertEqual(edits[0].byteOffset, 10)
        XCTAssertEqual(edits[0].insertion, "        ")  // 2 levels * 4 spaces
        XCTAssertEqual(edits[1].byteOffset, 0)
        XCTAssertEqual(edits[1].insertion, "    ")  // 1 level * 4 spaces
    }

    func test_reflow_no_change_when_already_target() {
        let i = Indenter(settings: .default)
        let s = IndentSettings(useSpaces: true, width: 4)
        let lines: [(byteOffset: Int, text: String)] = [(0, "    foo")]  // already 4 spaces = 1 level
        let edits = i.reflow(lines: lines, from: s, to: s)
        // Same source and target, same content -> no edit
        XCTAssertEqual(edits.count, 0)
    }

    func test_reflow_changes_width() {
        let i = Indenter(settings: .default)
        let source = IndentSettings(useSpaces: true, width: 4)
        let target = IndentSettings(useSpaces: true, width: 2)
        let lines: [(byteOffset: Int, text: String)] = [(0, "    foo")]  // 4 spaces = 1 level with w4
        let edits = i.reflow(lines: lines, from: source, to: target)
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits[0].insertion, "  ")  // 1 level * 2 spaces
    }
}
