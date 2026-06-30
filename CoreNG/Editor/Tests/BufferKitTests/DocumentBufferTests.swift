import XCTest
@testable import BufferKit

final class DocumentBufferTests: XCTestCase {

    func testEmpty() async {
        let buf = DocumentBuffer.empty()
        let len = await buf.byteLength
        XCTAssertEqual(len, 0)
        let lc = await buf.lineCount
        XCTAssertEqual(lc, 1)
    }

    func testInsertAndRead() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello", at: 0)
        let bytes = try await buf.read(byteRange: 0..<5)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "hello")
    }

    func testInsertNewlines() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("line1\nline2\nline3\n", at: 0)
        let lc = await buf.lineCount
        XCTAssertEqual(lc, 4)
    }

    func testDelete() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello world", at: 0)
        try await buf.delete(5..<6)
        let s = try await buf.readString(byteRange: 0..<(await buf.byteLength))
        XCTAssertEqual(s, "helloworld")
    }

    func testReadString() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("Swift is great!", at: 0)
        let s = try await buf.readString(byteRange: 0..<15)
        XCTAssertEqual(s, "Swift is great!")
    }

    func testApplyBatch() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("aaa bbb ccc", at: 0)
        let edits = [
            Edit(range: 8..<11, replacement: Array("ZZZ".utf8)),
            Edit(range: 4..<7, replacement: Array("YYY".utf8)),
            Edit(range: 0..<3, replacement: Array("XXX".utf8)),
        ]
        try await buf.applyBatch(edits)
        let s = try await buf.readString(byteRange: 0..<(await buf.byteLength))
        XCTAssertEqual(s, "XXX YYY ZZZ")
    }

    func testLineColumnRoundtrip() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello\nworld\nfoo\n", at: 0)
        let lc = await buf.lineColumn(atByteOffset: 8)
        XCTAssertEqual(lc.line, 2)
        XCTAssertEqual(lc.column, 2)
        let offset = await buf.byteOffset(of: lc)
        XCTAssertEqual(offset, 8)
    }

    func testReadLines() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("line0\nline1\nline2\n", at: 0)
        let bytes = try await buf.read(lineRange: 1..<2)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "line1\n")
    }

    func testRangeOutOfBounds() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello", at: 0)
        do {
            _ = try await buf.read(byteRange: 0..<100)
            XCTFail("Expected error")
        } catch BufferError.rangeOutOfBounds {
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func testProgressStream() async throws {
        let buf = DocumentBuffer.empty()
        var got = false
        for await p in await buf.progress() {
            if p.done { got = true; break }
        }
        XCTAssertTrue(got)
    }

    func testGraphemeStep() async throws {
        let buf = DocumentBuffer.empty()
        try await buf.insert("hello", at: 0)
        let next = await buf.graphemeStep(fromByteOffset: 0, by: 1)
        XCTAssertEqual(next, 1)
        let prev = await buf.graphemeStep(fromByteOffset: 3, by: -1)
        XCTAssertEqual(prev, 2)
    }
}
