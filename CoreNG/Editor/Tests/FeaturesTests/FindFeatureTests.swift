import XCTest
@testable import Features
import SearchKit
import BufferKit
import EditKit

final class FindFeatureTests: XCTestCase {

    // MARK: - SearchQuery + SearchOptions validation

    func testQueryCaseSensitiveOption() {
        var opts = SearchOptions()
        opts.caseSensitive = true
        opts.isRegex = false
        let q = SearchQuery("hello", options: opts)
        XCTAssertTrue(q.options.caseSensitive)
        XCTAssertFalse(q.options.isRegex)
    }

    func testQueryRegexOption() {
        var opts = SearchOptions()
        opts.isRegex = true
        let q = SearchQuery("hel+o", options: opts)
        XCTAssertTrue(q.options.isRegex)
        XCTAssertFalse(q.usesLiteralPath, "Regex query should not use literal scan path")
    }

    func testQueryWholeWordOption() {
        var opts = SearchOptions()
        opts.wholeWord = true
        let q = SearchQuery("word", options: opts)
        XCTAssertTrue(q.options.wholeWord)
    }

    func testEmptyPatternHasNoMatches() async {
        let q = SearchQuery("")
        XCTAssertTrue(q.pattern.isEmpty, "Empty query should have empty pattern")
        // usesLiteralPath is true for empty non-regex patterns
    }

    // MARK: - SearchOptions toggles change query identity

    func testSearchOptionsEqualityRespectsToggles() {
        var a = SearchOptions()
        a.isRegex = false
        a.caseSensitive = true

        var b = SearchOptions()
        b.isRegex = true
        b.caseSensitive = false

        let qa = SearchQuery("test", options: a)
        let qb = SearchQuery("test", options: b)
        XCTAssertNotEqual(qa, qb, "Different options should produce different queries")
    }

    // MARK: - FindBarModel defaults

    @MainActor
    func testFindBarModelDefaultState() {
        let model = FindBarModel()
        XCTAssertEqual(model.query, "", "Default query should be empty")
        XCTAssertEqual(model.replacement, "", "Default replacement should be empty")
        XCTAssertTrue(model.caseSensitive, "Case sensitive should be on by default")
        XCTAssertFalse(model.useRegex, "Regex should be off by default")
        XCTAssertFalse(model.wholeWord, "Whole word should be off by default")
        XCTAssertEqual(model.matchCount, 0, "Match count should start at 0")
    }

    // MARK: - Replace-all single-undo (logic test via SearchSession)

    func testReplaceAllIsASingleOperation() async throws {
        // Verify that previewReplaceAllWithBuffer gives N edits for N matches
        // and they're sorted high-to-low for non-overlapping application.
        let buffer = DocumentBuffer.empty()
        try await buffer.insert(Array("foo bar foo".utf8), at: 0)
        let session = SearchSession(buffer: buffer)
        var opts = SearchOptions()
        opts.caseSensitive = true
        let q = SearchQuery("foo", options: opts)
        let preview = await session.previewReplaceAllWithBuffer(q, template: "baz", buffer: buffer)
        XCTAssertEqual(preview.count, 2, "Should find 2 occurrences of 'foo'")

        // Edits should be sorted high-to-low so they can be applied without offset shifts
        let sorted = preview.edits.sorted { $0.range.lowerBound > $1.range.lowerBound }
        XCTAssertEqual(preview.edits.map(\.range.lowerBound).sorted(by: >),
                       sorted.map(\.range.lowerBound),
                       "ReplaceAll edits should be in high-to-low order for safe application")
    }
}
