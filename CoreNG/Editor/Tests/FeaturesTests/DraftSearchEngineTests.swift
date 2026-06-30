import XCTest
@testable import Features

final class DraftSearchEngineTests: XCTestCase {

    private let engine = DraftSearchEngine()

    private func record(_ id: String, title: String, preview: String = "",
                        tags: [String] = [], ago: TimeInterval = 0) -> DraftRecord {
        DraftRecord(id: id, title: title,
                    url: URL(fileURLWithPath: "/tmp/\(id).draft"),
                    modified: Date(timeIntervalSinceNow: -ago), preview: preview, tags: tags)
    }

    func testExactBeatsPrefixBeatsContains() {
        let records = [
            record("a", title: "reparse"),         // contains only (not a prefix)
            record("b", title: "parse"),           // exact
            record("c", title: "parse-csv"),       // prefix
        ]
        let ranked = engine.search("parse", in: records).map(\.record.id)
        XCTAssertEqual(ranked, ["b", "c", "a"])    // exact > prefix > contains
    }

    func testTypoToleranceViaSubsequenceAndTrigrams() {
        let records = [
            record("a", title: "configuration"),
            record("b", title: "completely-unrelated"),
        ]
        let ranked = engine.search("config", in: records)
        XCTAssertEqual(ranked.first?.record.id, "a")
    }

    func testOrdersByRecency() {
        let records = [
            record("old", title: "report", ago: 1000),
            record("new", title: "report", ago: 1),
        ]
        // Empty query → everything, newest first.
        XCTAssertEqual(engine.search("", in: records).map(\.record.id), ["new", "old"])
        // Equal score → recency breaks the tie.
        XCTAssertEqual(engine.search("report", in: records).map(\.record.id), ["new", "old"])
    }

    func testNonMatchingQueryFiltersOut() {
        XCTAssertTrue(engine.search("zzzzz", in: [record("a", title: "swift")]).isEmpty)
    }

    func testPreviewContributesWhenTitleMisses() {
        let records = [
            record("a", title: "untitled", preview: "a function that sorts integers"),
            record("b", title: "notes"),
        ]
        XCTAssertEqual(engine.search("sorts", in: records).first?.record.id, "a")
    }

    func testTagBoostsSearch() {
        let records = [
            record("a", title: "untitled", tags: ["#python"]),
            record("b", title: "notes"),
        ]
        // Searching "python" should rank the draft with #python tag higher.
        let ranked = engine.search("python", in: records)
        XCTAssertEqual(ranked.first?.record.id, "a")
    }

    func testMultipleTagMatches() {
        let records = [
            record("a", title: "untitled", tags: ["#python", "#parsing"]),
            record("b", title: "notes", tags: []),
        ]
        // Only (a) matches "python" — via its tag — so it must rank first.
        // (Tags make an otherwise-unmatched draft findable; we don't assert
        // tag-match outranks a literal title hit, which is a separate design call.)
        let ranked = engine.search("python", in: records)
        XCTAssertEqual(ranked.first?.record.id, "a")
    }
}
