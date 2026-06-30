import XCTest
@testable import Features
import SearchKit
import BufferKit

final class FindResultsTests: XCTestCase {

    // MARK: - FindResult struct

    func testFindResultProperties() {
        let r = FindResult(id: 0, byteOffset: 42, line: 5, context: "hello world")
        XCTAssertEqual(r.id, 0)
        XCTAssertEqual(r.byteOffset, 42)
        XCTAssertEqual(r.line, 5)
        XCTAssertEqual(r.context, "hello world")
    }

    func testFindResultIdentifiable() {
        let a = FindResult(id: 0, byteOffset: 0, line: 1, context: "a")
        let b = FindResult(id: 1, byteOffset: 10, line: 2, context: "b")
        XCTAssertNotEqual(a.id, b.id)
    }

    // MARK: - Row-to-offset mapping

    func testByteOffsetMapsToCorrectMatch() async throws {
        let buffer = DocumentBuffer.empty()
        // 3 lines: "foo\nbar\nbaz"
        try await buffer.insert(Array("foo\nbar\nbaz".utf8), at: 0)

        // The word "bar" starts at byte offset 4
        let session = SearchSession(buffer: buffer)
        var opts = SearchOptions()
        opts.caseSensitive = true
        let q = SearchQuery("bar", options: opts)

        let updateStream = await session.find(q, caret: 0)
        var total = 0
        for await update in updateStream { total = update.count }
        XCTAssertEqual(total, 1, "Should find exactly one 'bar'")

        // Navigate to the match
        if let sel = await session.next() {
            XCTAssertEqual(sel.anchor, 4, "bar starts at byte offset 4 (after 'foo\\n')")
            XCTAssertEqual(sel.head, 7, "bar ends at byte offset 7")
        } else {
            XCTFail("Expected to find 'bar' match")
        }
    }

    // MARK: - Results populate from streaming search

    func testResultsPopulateFromStreamingSearch() async throws {
        let buffer = DocumentBuffer.empty()
        try await buffer.insert(Array("alpha\nbeta\nalpha\ngamma".utf8), at: 0)

        let session = SearchSession(buffer: buffer)
        var opts = SearchOptions()
        opts.caseSensitive = true
        let q = SearchQuery("alpha", options: opts)

        let updateStream = await session.find(q, caret: 0)
        var finalCount = 0
        for await update in updateStream {
            finalCount = update.count
        }
        XCTAssertEqual(finalCount, 2, "Should find 2 occurrences of 'alpha'")
    }

    // MARK: - Empty query produces no results

    func testEmptyQueryProducesNoMatches() async {
        let buffer = DocumentBuffer.empty()
        let session = SearchSession(buffer: buffer)
        let q = SearchQuery("")
        let stream = await session.find(q, caret: 0)
        var count = 0
        for await update in stream { count = update.count }
        XCTAssertEqual(count, 0, "Empty query should return 0 matches")
    }
}
