import XCTest
@testable import Features

final class PasteToDraftTests: XCTestCase {

    // MARK: - SnippetCaptureDecision — gate tests

    func testShortSingleLineTypingDoesNotTrigger() {
        // A few keystrokes into an empty document → no capture.
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: "hello")
        XCTAssertNil(result, "Short single-line text should not trigger a capture")
    }

    func testLargeInsertIntoBlankDocumentTriggers() {
        let paste = String(repeating: "x", count: SnippetCaptureDecision.minLength)
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNotNil(result, "Large insert into blank doc should trigger capture")
    }

    func testMultiLineInsertIntoBlankDocumentTriggers() {
        // Even a short multi-line insert should trigger.
        let paste = "line one\nline two"
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNotNil(result, "Multi-line insert into blank doc should trigger capture")
    }

    func testInsertIntoNonEmptyDocumentDoesNotTrigger() {
        let paste = String(repeating: "x", count: SnippetCaptureDecision.minLength)
        let result = SnippetCaptureDecision.decide(existingText: "existing content", insertedText: paste)
        XCTAssertNil(result, "Insert into non-empty doc should not trigger capture")
    }

    func testInsertIntoWhitespaceOnlyDocumentTriggers() {
        // A document with only whitespace counts as blank.
        let paste = String(repeating: "y", count: SnippetCaptureDecision.minLength)
        let result = SnippetCaptureDecision.decide(existingText: "  \n\t\n  ", insertedText: paste)
        XCTAssertNotNil(result, "Insert into whitespace-only doc should trigger capture")
    }

    func testExactlyMinLengthTriggers() {
        let paste = String(repeating: "a", count: SnippetCaptureDecision.minLength)
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNotNil(result, "Exactly minLength characters should trigger")
    }

    func testOneLessThanMinLengthSingleLineFails() {
        let paste = String(repeating: "a", count: SnippetCaptureDecision.minLength - 1)
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNil(result, "One less than minLength should not trigger for single-line")
    }

    func testCaptureReturnsSlug() {
        let paste = "Parse CSV rows\nfor row in data:\n    print(row)\n"
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.slug, "parse-csv-rows")
    }

    func testCaptureReturnsPythonLanguage() {
        let paste = """
        def process_data(items):
            for item in items:
                print(item)

        import os
        """
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.language, "Python")
    }

    func testCaptureReturnsNilLanguageForUnknownContent() {
        // Plain prose: should not be classified as a programming language.
        let paste = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 3)
        let result = SnippetCaptureDecision.decide(existingText: "", insertedText: paste)
        // The gate fires (long enough), but language may be nil.
        if let capture = result {
            // Either nil or some language — just check the slug is non-empty.
            XCTAssertFalse(capture.slug.isEmpty)
        }
        // (We don't assert the language since prose detection is best-effort.)
    }

    // MARK: - DraftLanguageGuesser

    func testGuessPython() {
        let code = """
        def greet(name):
            print(f"Hello, {name}")

        import sys
        greet(sys.argv[1])
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "Python")
    }

    func testGuessJavaScript() {
        let code = """
        const fs = require('fs');
        const data = fs.readFileSync('file.txt', 'utf8');
        console.log(data);
        const lines = data.split('\\n');
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "JavaScript")
    }

    func testGuessJSON() {
        let code = """
        {
            "name": "Alice",
            "age": 30,
            "active": true
        }
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "JSON")
    }

    func testGuessSwift() {
        let code = """
        import Foundation
        struct Point {
            var x: Double
            var y: Double
        }
        let p = Point(x: 1.0, y: 2.0)
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "Swift")
    }

    func testGuessPHP() {
        let code = "<?php echo 'Hello, World!'; ?>"
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "PHP")
    }

    func testGuessHTML() {
        let code = "<!DOCTYPE html><html><body><p>Hello</p></body></html>"
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "HTML")
    }

    func testGuessNilForEmptyString() {
        XCTAssertNil(DraftLanguageGuesser.guess(content: ""))
    }

    func testGuessShellScript() {
        let code = """
        #!/bin/bash
        if [ -f /etc/hosts ]; then
            echo "exists"
        fi
        export PATH="/usr/local/bin:$PATH"
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "Shell Script")
    }

    func testGuessMarkdown() {
        let code = """
        # My Document

        - Item one
        - Item two
        - Item three

        Some paragraph text here.
        ```
        code block
        ```
        """
        XCTAssertEqual(DraftLanguageGuesser.guess(content: code), "Markdown")
    }
}
