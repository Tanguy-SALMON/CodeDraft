import XCTest
@testable import BufferKit

final class LineColumnTests: XCTestCase {

    func testEquality() {
        let a = LineColumn(line: 1, column: 0)
        let b = LineColumn(line: 1, column: 0)
        XCTAssertEqual(a, b)
    }

    func testInequality() {
        let a = LineColumn(line: 1, column: 0)
        let b = LineColumn(line: 2, column: 0)
        XCTAssertNotEqual(a, b)
    }

    func testProperties() {
        let lc = LineColumn(line: 5, column: 12)
        XCTAssertEqual(lc.line, 5)
        XCTAssertEqual(lc.column, 12)
    }

    func testFirstLine() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello\nworld", at: 0)
        let lc = await buf.lineColumn(atByteOffset: 0)
        XCTAssertEqual(lc, LineColumn(line: 1, column: 0))
    }

    func testSecondLine() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello\nworld", at: 0)
        let lc = await buf.lineColumn(atByteOffset: 6)
        XCTAssertEqual(lc, LineColumn(line: 2, column: 0))
    }

    func testByteOffsetOfLineStart() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello\nworld\nfoo", at: 0)
        let off = await buf.byteOffset(ofLineStart: 2)
        XCTAssertEqual(off, 6)
        let off2 = await buf.byteOffset(ofLineStart: 3)
        XCTAssertEqual(off2, 12)
    }
}
