import XCTest
@testable import BufferKit

final class PerfTests: XCTestCase {

    func testInsertPerf() throws {
        var t = PieceTable(empty: ())
        measure {
            for i in 0..<1000 {
                try? t.insert(Array("x".utf8), at: min(i, t.byteLength))
            }
        }
    }

    func testLargeDocumentReadRange() throws {
        let content = String(repeating: "abcdefghij\n", count: 10_000)
        let data = Data(content.utf8)
        var t = PieceTable(original: OriginalBacking(data: data))
        let nl = data.filter { $0 == 0x0A }.count
        t.finalizeNewlines(nl)
        let bytes = t.readRange(0..<1000)
        XCTAssertEqual(bytes.count, 1000)
    }

    func testManyInsertsLineCount() throws {
        var t = PieceTable(empty: ())
        for i in 0..<500 {
            try t.insert(Array("line \(i)\n".utf8), at: t.byteLength)
        }
        XCTAssertEqual(t.lineCount, 501)
    }
}
