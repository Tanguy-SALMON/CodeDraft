import XCTest
@testable import HighlightKit

/// Locks language recognition — the fix for a `.py` file opening as "Plain Text" with no
/// colors. Covers extension mapping, shebang fallback, special filenames, and that Python
/// actually produces colored keyword/string/comment spans.
final class LanguageResolutionTests: XCTestCase {

    func testPythonByExtension() {
        XCTAssertEqual(Language.forExtension("py")?.name, "Python")
        XCTAssertEqual(Language.forFileName("regen_unicode_width_data.py")?.name, "Python")
    }

    func testCommonLanguagesResolve() {
        let cases: [(String, String)] = [
            ("js", "JavaScript"), ("ts", "TypeScript"), ("go", "Go"), ("rs", "Rust"),
            ("rb", "Ruby"), ("sh", "Shell Script"), ("yaml", "YAML"), ("html", "HTML"),
            ("css", "CSS"), ("json", "JSON"), ("swift", "Swift"), ("md", "Markdown"),
        ]
        for (ext, name) in cases {
            XCTAssertEqual(Language.forExtension(ext)?.name, name, "\(ext) should resolve to \(name)")
        }
    }

    func testUnknownExtensionIsNil() {
        XCTAssertNil(Language.forExtension("wat"))
    }

    func testShebangFallback() {
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env python3")?.name, "Python")
        XCTAssertEqual(Language.forShebang("#!/bin/bash")?.name, "Shell Script")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env node")?.name, "JavaScript")
        XCTAssertNil(Language.forShebang("import os"), "non-shebang first line → nil")
    }

    func testSpecialFilenames() {
        XCTAssertEqual(Language.forFileName("Makefile")?.name, "Makefile")
        XCTAssertEqual(Language.forFileName("Dockerfile")?.name, "Shell Script")
        XCTAssertEqual(Language.forFileName(".gitignore")?.name, "INI")
    }

    func testPythonLexerColorsKeywordsStringsComments() {
        let src = """
        # a comment
        def greet(name):
            return f"hi {name}"
        """
        let spans = makeHighlighter(for: Language.forExtension("py")!).tokenize(Array(src.utf8))
        XCTAssertTrue(spans.contains { $0.token == .comment }, "should color the # comment")
        XCTAssertTrue(spans.contains { $0.token == .keyword }, "should color def/return keywords")
        XCTAssertTrue(spans.contains { $0.token == .string }, "should color the f-string")
        XCTAssertTrue(spans.contains { $0.token == .function }, "greet( should be a function")
    }
}
