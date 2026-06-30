import XCTest
@testable import Features

final class ReformatTests: XCTestCase {

    // MARK: - Router table: extension routing

    func testXMLExtensions() {
        let xmlExts = ["xml", "xhtml", "plist", "svg"]
        for ext in xmlExts {
            let url = URL(fileURLWithPath: "/tmp/doc.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .nativeXML = s else {
                XCTFail("Expected nativeXML for .\(ext), got \(s)"); continue
            }
        }
    }

    func testJSONExtension() {
        let url = URL(fileURLWithPath: "/tmp/data.json")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .nativeJSON = s else { return XCTFail("Expected nativeJSON, got \(s)") }
    }

    func testJSONCExtension() {
        let url = URL(fileURLWithPath: "/tmp/tsconfig.jsonc")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .nativeJSON = s else { return XCTFail("Expected nativeJSON for .jsonc, got \(s)") }
    }

    func testTypeScriptExtensions() {
        for ext in ["ts", "tsx"] {
            let url = URL(fileURLWithPath: "/tmp/app.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .prettier(let args) = s else {
                XCTFail("Expected prettier for .\(ext), got \(s)"); continue
            }
            XCTAssertTrue(args.contains("typescript"), "Prettier args should include typescript parser")
        }
    }

    func testJavaScriptExtensions() {
        for ext in ["js", "jsx", "mjs", "cjs"] {
            let url = URL(fileURLWithPath: "/tmp/app.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .prettier(let args) = s else {
                XCTFail("Expected prettier for .\(ext), got \(s)"); continue
            }
            XCTAssertTrue(args.contains("babel"), "Prettier args should include babel parser for .\(ext)")
        }
    }

    func testHTMLExtension() {
        let url = URL(fileURLWithPath: "/tmp/index.html")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .prettier(let args) = s else { return XCTFail("Expected prettier, got \(s)") }
        XCTAssertTrue(args.contains("html"))
    }

    func testCSSExtension() {
        let url = URL(fileURLWithPath: "/tmp/style.css")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .prettier(let args) = s else { return XCTFail("Expected prettier, got \(s)") }
        XCTAssertTrue(args.contains("css"))
    }

    func testSCSSExtension() {
        let url = URL(fileURLWithPath: "/tmp/style.scss")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .prettier(let args) = s else { return XCTFail("Expected prettier, got \(s)") }
        XCTAssertTrue(args.contains("scss"))
    }

    func testMarkdownExtensions() {
        for ext in ["md", "markdown"] {
            let url = URL(fileURLWithPath: "/tmp/README.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .prettier(let args) = s else {
                XCTFail("Expected prettier for .\(ext), got \(s)"); continue
            }
            XCTAssertTrue(args.contains("markdown"))
        }
    }

    func testYAMLExtensions() {
        for ext in ["yaml", "yml"] {
            let url = URL(fileURLWithPath: "/tmp/config.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .prettier(let args) = s else {
                XCTFail("Expected prettier for .\(ext), got \(s)"); continue
            }
            XCTAssertTrue(args.contains("yaml"))
        }
    }

    func testCAndCppExtensions() {
        for ext in ["c", "h", "cpp", "cc", "hpp", "m"] {
            let url = URL(fileURLWithPath: "/tmp/code.\(ext)")
            let s = ReformatRouter.strategy(for: url, syntaxName: nil)
            guard case .clangFormat = s else {
                XCTFail("Expected clangFormat for .\(ext), got \(s)"); continue
            }
        }
    }

    func testPHPExtension() {
        let url = URL(fileURLWithPath: "/tmp/index.php")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .phpCsFixer = s else { return XCTFail("Expected phpCsFixer, got \(s)") }
    }

    func testUnknownExtensionIsUnsupported() {
        let url = URL(fileURLWithPath: "/tmp/binary.exe")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        guard case .unsupported = s else {
            return XCTFail("Expected unsupported for .exe, got \(s)")
        }
    }

    // MARK: - Router table: syntax-name routing (no extension)

    func testXMLSyntaxName() {
        let s = ReformatRouter.strategy(for: nil, syntaxName: "XML")
        guard case .nativeXML = s else { return XCTFail("Expected nativeXML for XML syntax, got \(s)") }
    }

    func testJSONSyntaxName() {
        let s = ReformatRouter.strategy(for: nil, syntaxName: "JSON")
        guard case .nativeJSON = s else { return XCTFail("Expected nativeJSON for JSON syntax, got \(s)") }
    }

    func testJavaScriptSyntaxName() {
        let s = ReformatRouter.strategy(for: nil, syntaxName: "JavaScript")
        guard case .prettier = s else { return XCTFail("Expected prettier for JavaScript syntax, got \(s)") }
    }

    func testTypeScriptSyntaxName() {
        let s = ReformatRouter.strategy(for: nil, syntaxName: "TypeScript")
        guard case .prettier(let args) = s else { return XCTFail("Expected prettier, got \(s)") }
        XCTAssertTrue(args.contains("typescript"))
    }

    func testUnknownSyntaxNameIsUnsupported() {
        let s = ReformatRouter.strategy(for: nil, syntaxName: "Rust")
        guard case .unsupported = s else {
            return XCTFail("Expected unsupported for Rust syntax, got \(s)")
        }
    }

    // MARK: - Native XML formatting

    func testFormatXMLPrettyPrints() throws {
        let input = "<root><child>hello</child><child>world</child></root>"
        let output = try ExternalFormatter.formatXML(input)
        // Pretty-printed XML has newlines
        XCTAssertTrue(output.contains("\n"), "Pretty-printed XML should contain newlines.")
        XCTAssertTrue(output.contains("child"), "Formatted XML should still contain 'child'.")
        XCTAssertTrue(output.contains("hello"), "Formatted XML should still contain 'hello'.")
    }

    func testFormatXMLMalformedThrows() {
        let bad = "<unclosed>"
        XCTAssertThrowsError(try ExternalFormatter.formatXML(bad)) { error in
            guard let fe = error as? FormatterError, case .nativeParseError = fe else {
                XCTFail("Expected nativeParseError, got \(error)")
                return
            }
        }
    }

    // MARK: - Native JSON formatting

    func testFormatJSONPrettyPrints() throws {
        let input = #"{"b":2,"a":1}"#
        let output = try ExternalFormatter.formatJSON(input)
        XCTAssertTrue(output.contains("\n"), "Pretty-printed JSON should contain newlines.")
        XCTAssertTrue(output.contains("\"a\""), "Output should contain key 'a'.")
        XCTAssertTrue(output.contains("\"b\""), "Output should contain key 'b'.")
    }

    func testFormatJSONPreservesValues() throws {
        let input = #"{"name":"CodeDraft","version":42}"#
        let output = try ExternalFormatter.formatJSON(input)
        XCTAssertTrue(output.contains("CodeDraft"))
        XCTAssertTrue(output.contains("42"))
    }

    func testFormatJSONMalformedThrows() {
        let bad = "{ not: valid json }"
        XCTAssertThrowsError(try ExternalFormatter.formatJSON(bad)) { error in
            guard let fe = error as? FormatterError, case .nativeParseError = fe else {
                XCTFail("Expected nativeParseError, got \(error)")
                return
            }
        }
    }

    func testFormatJSONArrayRoundTrips() throws {
        let input = #"[3,1,2]"#
        let output = try ExternalFormatter.formatJSON(input)
        // Values must all be present
        XCTAssertTrue(output.contains("1"))
        XCTAssertTrue(output.contains("2"))
        XCTAssertTrue(output.contains("3"))
    }

    // MARK: - Error path: malformed inputs do not mutate

    func testMalformedXMLDoesNotProducePlaceholderOutput() {
        // The error path must throw, never silently return a partial result.
        XCTAssertThrowsError(try ExternalFormatter.formatXML("<<not xml>>"))
    }

    func testMalformedJSONDoesNotProducePlaceholderOutput() {
        XCTAssertThrowsError(try ExternalFormatter.formatJSON("{bad}"))
    }

    // MARK: - FormatterStrategy equality

    func testPrettierArgsDistinguishParsers() {
        let ts = FormatterStrategy.prettier(args: ["--parser", "typescript"])
        let js = FormatterStrategy.prettier(args: ["--parser", "babel"])
        XCTAssertNotEqual(ts, js)
        XCTAssertEqual(ts, FormatterStrategy.prettier(args: ["--parser", "typescript"]))
    }

    func testUnsupportedCarriesReason() {
        let url = URL(fileURLWithPath: "/tmp/doc.exe")
        let s = ReformatRouter.strategy(for: url, syntaxName: nil)
        if case .unsupported(let reason) = s {
            XCTAssertFalse(reason.isEmpty, "Unsupported reason must not be empty.")
        } else {
            XCTFail("Expected .unsupported")
        }
    }
}
