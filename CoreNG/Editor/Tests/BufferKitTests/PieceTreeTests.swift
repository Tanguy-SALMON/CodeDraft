import XCTest
@testable import BufferKit

final class PieceTreeTests: XCTestCase {

    func makeTable(_ s: String) -> PieceTable {
        let data = Data(s.utf8)
        var t = PieceTable(original: OriginalBacking(data: data))
        let nl = data.filter { $0 == 0x0A }.count
        t.finalizeNewlines(nl)
        return t
    }

    func testEmptyTable() {
        let t = PieceTable(empty: ())
        XCTAssertEqual(t.byteLength, 0)
        XCTAssertEqual(t.lineCount, 1)
    }

    func testSinglePieceRead() {
        let t = makeTable("hello\nworld\n")
        XCTAssertEqual(t.byteLength, 12)
        let bytes = t.readRange(0..<5)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "hello")
    }

    func testLineCount() {
        let t = makeTable("a\nb\nc\n")
        XCTAssertEqual(t.lineCount, 4) // 3 newlines -> 4 lines (last is empty)
    }

    func testByteOffsetOfLine() {
        let t = makeTable("hello\nworld\nfoo\n")
        XCTAssertEqual(t.byteOffset(ofLine: 0), 0)
        XCTAssertEqual(t.byteOffset(ofLine: 1), 6)
        XCTAssertEqual(t.byteOffset(ofLine: 2), 12)
    }

    func testInsertAtEnd() throws {
        var t = makeTable("hello")
        try t.insert(Array("!".utf8), at: 5)
        let bytes = t.readRange(0..<6)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "hello!")
    }

    func testInsertAtStart() throws {
        var t = makeTable("world")
        try t.insert(Array("hello ".utf8), at: 0)
        let bytes = t.readRange(0..<t.byteLength)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "hello world")
    }

    func testInsertInMiddle() throws {
        var t = makeTable("helloworld")
        try t.insert(Array(" ".utf8), at: 5)
        let bytes = t.readRange(0..<t.byteLength)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "hello world")
    }

    func testDelete() throws {
        var t = makeTable("hello world")
        try t.delete(5..<6)
        let bytes = t.readRange(0..<t.byteLength)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "helloworld")
    }

    func testDeleteAtStart() throws {
        var t = makeTable("hello world")
        try t.delete(0..<6)
        let bytes = t.readRange(0..<t.byteLength)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "world")
    }

    func testNewlinesBefore() {
        let t = makeTable("a\nb\nc")
        XCTAssertEqual(t.newlinesBefore(byteOffset: 0), 0)
        XCTAssertEqual(t.newlinesBefore(byteOffset: 2), 1)
        XCTAssertEqual(t.newlinesBefore(byteOffset: 4), 2)
    }

    func testLineColumn() {
        let t = makeTable("hello\nworld\n")
        let lc = t.lineColumn(atByteOffset: 8)
        XCTAssertEqual(lc.line, 2)
        XCTAssertEqual(lc.column, 2)
    }

    func testMultipleInserts() throws {
        var t = PieceTable(empty: ())
        for i in 0..<100 {
            try t.insert(Array("x".utf8), at: t.byteLength)
            XCTAssertEqual(t.byteLength, i + 1)
        }
        let bytes = t.readRange(0..<t.byteLength)
        XCTAssertEqual(bytes.count, 100)
        XCTAssertTrue(bytes.allSatisfy { $0 == 0x78 })
    }

    func testAVLBalance() throws {
        // Insert many pieces to exercise AVL rebalancing
        var t = PieceTable(empty: ())
        let n = 200
        for i in 0..<n {
            let s = "line \(i)\n"
            try t.insert(Array(s.utf8), at: t.byteLength)
        }
        XCTAssertEqual(t.lineCount, n + 1)
    }
}
