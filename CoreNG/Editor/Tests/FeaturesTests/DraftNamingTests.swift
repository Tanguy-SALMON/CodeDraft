import XCTest
@testable import Features

final class DraftNamingTests: XCTestCase {

    func testFirstNonBlankLineBecomesSlug() {
        XCTAssertEqual(DraftNaming.slug(fromContent: "Parse CSV rows\nmore"), "parse-csv-rows")
    }

    func testLeadingBlankLinesSkipped() {
        XCTAssertEqual(DraftNaming.slug(fromContent: "\n\n   \nHello World"), "hello-world")
    }

    func testPunctuationCollapsesToSingleHyphen() {
        XCTAssertEqual(DraftNaming.slug(fromContent: "foo___bar!!!baz"), "foo-bar-baz")
    }

    func testLeadingTrailingSeparatorsTrimmed() {
        XCTAssertEqual(DraftNaming.slug(fromContent: "  ## Title ##  "), "title")
    }

    func testEmptyContentFallsBackToUntitled() {
        XCTAssertEqual(DraftNaming.slug(fromContent: "   \n\t\n"), "untitled")
        XCTAssertEqual(DraftNaming.slug(fromContent: "!!!"), "untitled")
    }

    func testLengthCapped() {
        let long = String(repeating: "word ", count: 50)
        XCTAssertLessThanOrEqual(DraftNaming.slug(fromContent: long).count, DraftNaming.maxLength)
    }
}
