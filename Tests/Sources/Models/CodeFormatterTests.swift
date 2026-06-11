//
//  CodeFormatterTests.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import Testing
@testable import CotEditor


// MARK: - CodeFormatter.strategy(forSyntax:) routing

struct CodeFormatterStrategyTests {

    // MARK: Native formatters

    @Test func xmlSyntaxRoutesToNativeXML() {
        #expect(CodeFormatter.strategy(forSyntax: "XML") == .native(.xml))
    }

    @Test func svgSyntaxRoutesToNativeXML() {
        #expect(CodeFormatter.strategy(forSyntax: "SVG") == .native(.xml))
    }

    @Test func dtdSyntaxRoutesToNativeXML() {
        #expect(CodeFormatter.strategy(forSyntax: "DTD") == .native(.xml))
    }

    @Test func jsonSyntaxRoutesToNativeJSON() {
        #expect(CodeFormatter.strategy(forSyntax: "JSON") == .native(.json))
    }

    // MARK: Prettier

    @Test func htmlRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "html", fileExtension: "html", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "HTML") == .tool(spec))
    }

    @Test func vueRoutesToPrettierWithVueLanguage() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "vue", fileExtension: "vue", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Vue") == .tool(spec))
    }

    @Test func javascriptRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "js", fileExtension: "js", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "JavaScript") == .tool(spec))
    }

    @Test func typescriptRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "ts", fileExtension: "ts", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "TypeScript") == .tool(spec))
    }

    @Test func cssRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "css", fileExtension: "css", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "CSS") == .tool(spec))
    }

    @Test func markdownRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "markdown", fileExtension: "md", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Markdown") == .tool(spec))
    }

    @Test func yamlRoutesToPrettier() {
        let spec = FormatterSpec(tool: "prettier", fallbackTools: [], language: "yaml", fileExtension: "yaml", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "YAML") == .tool(spec))
    }

    // MARK: php-cs-fixer

    @Test func phpRoutesToPhpCsFixerWithFallback() {
        let spec = FormatterSpec(tool: "php-cs-fixer", fallbackTools: ["phpcbf"], language: "php", fileExtension: "php", mode: .tempFile)
        #expect(CodeFormatter.strategy(forSyntax: "PHP") == .tool(spec))
    }

    @Test func phpFallbackToolIsPhpcbf() {
        if case .tool(let spec) = CodeFormatter.strategy(forSyntax: "PHP") {
            #expect(spec.fallbackTools == ["phpcbf"])
        } else {
            Issue.record("PHP did not route to .tool")
        }
    }

    @Test func phpUsesTempFileMode() {
        if case .tool(let spec) = CodeFormatter.strategy(forSyntax: "PHP") {
            #expect(spec.mode == .tempFile)
        } else {
            Issue.record("PHP did not route to .tool")
        }
    }

    // MARK: clang-format

    @Test func cRoutesToClangFormat() {
        let spec = FormatterSpec(tool: "clang-format", fallbackTools: [], language: "c", fileExtension: "c", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "C") == .tool(spec))
    }

    @Test func cppRoutesToClangFormat() {
        let spec = FormatterSpec(tool: "clang-format", fallbackTools: [], language: "cpp", fileExtension: "cpp", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "C++") == .tool(spec))
    }

    @Test func objectiveCRoutesToClangFormat() {
        let spec = FormatterSpec(tool: "clang-format", fallbackTools: [], language: "objc", fileExtension: "m", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Objective-C") == .tool(spec))
    }

    @Test func javaRoutesToClangFormat() {
        let spec = FormatterSpec(tool: "clang-format", fallbackTools: [], language: "java", fileExtension: "java", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Java") == .tool(spec))
    }

    // MARK: Single-tool formatters

    @Test func goRoutesToGofmt() {
        let spec = FormatterSpec(tool: "gofmt", fallbackTools: [], language: "go", fileExtension: "go", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Go") == .tool(spec))
    }

    @Test func rustRoutesToRustfmt() {
        let spec = FormatterSpec(tool: "rustfmt", fallbackTools: [], language: "rust", fileExtension: "rs", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Rust") == .tool(spec))
    }

    @Test func pythonRoutesToBlack() {
        let spec = FormatterSpec(tool: "black", fallbackTools: [], language: "python", fileExtension: "py", mode: .stdin)
        #expect(CodeFormatter.strategy(forSyntax: "Python") == .tool(spec))
    }

    // MARK: Unsupported

    @Test func plainTextIsUnsupported() {
        #expect(CodeFormatter.strategy(forSyntax: "Plain Text") == .unsupported(language: "Plain Text"))
    }

    @Test func luaIsUnsupported() {
        #expect(CodeFormatter.strategy(forSyntax: "Lua") == .unsupported(language: "Lua"))
    }

    @Test func emptyStringIsUnsupported() {
        #expect(CodeFormatter.strategy(forSyntax: "") == .unsupported(language: ""))
    }

    @Test func unknownLanguageIsUnsupported() {
        #expect(CodeFormatter.strategy(forSyntax: "Brainfuck") == .unsupported(language: "Brainfuck"))
    }
}


// MARK: - NativeFormatter.format — XML

struct NativeFormatterXMLTests {

    @Test func minifiedXMLFormatsToMultiLine() throws {
        let source = #"<a><b val="1"/><c>txt</c></a>"#
        let result = try NativeFormatter.xml.format(source, config: FormatConfig())
        #expect(result.contains("\n"))
    }

    @Test func defaultConfigGivesTwoSpaceIndent() throws {
        let source = #"<root><child/></root>"#
        let result = try NativeFormatter.xml.format(source, config: FormatConfig())
        // The child element should be indented with 2 spaces
        #expect(result.contains("\n  <"))
    }

    @Test func fourSpaceConfigGivesFourSpaceIndent() throws {
        let source = #"<root><child/></root>"#
        let config = FormatConfig(indentWidth: 4)
        let result = try NativeFormatter.xml.format(source, config: config)
        #expect(result.contains("\n    <"))
        #expect(!result.contains("\n  <"))
    }

    @Test func tabConfigGivesTabIndent() throws {
        let source = #"<root><child/></root>"#
        let config = FormatConfig(useTabs: true)
        let result = try NativeFormatter.xml.format(source, config: config)
        #expect(result.contains("\n\t<"))
    }

    @Test func xmlDeclarationPreserved() throws {
        let source = #"<?xml version="1.0" encoding="UTF-8"?><root><item/></root>"#
        let result = try NativeFormatter.xml.format(source, config: FormatConfig())
        #expect(result.hasPrefix("<?xml"))
    }

    @Test func invalidXMLThrows() {
        #expect(throws: FormatError.self) {
            try NativeFormatter.xml.format("<a><b>", config: FormatConfig())
        }
    }

    @Test func emptySourceThrowsEmpty() {
        #expect(throws: FormatError.empty) {
            try NativeFormatter.xml.format("", config: FormatConfig())
        }
    }

    @Test func whitespaceOnlySourceThrowsEmpty() {
        #expect(throws: FormatError.empty) {
            try NativeFormatter.xml.format("   \n\t  ", config: FormatConfig())
        }
    }

    @Test func nestedXMLIsWellFormed() throws {
        let source = #"<outer><middle><inner val="2">text</inner></middle></outer>"#
        let result = try NativeFormatter.xml.format(source, config: FormatConfig())
        // Depth-2 indent: 4 spaces
        #expect(result.contains("\n    <inner"))
    }
}


// MARK: - NativeFormatter.format — JSON

struct NativeFormatterJSONTests {

    @Test func minifiedObjectFormatsToMultiLine() throws {
        let source = #"{"b":1,"a":[1,2],"s":"x:y,z"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\n"))
    }

    @Test func keysPreservedInOriginalOrder() throws {
        // "b" must appear before "a" in the output
        let source = #"{"b":1,"a":[1,2],"s":"x:y,z"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        let bRange = result.range(of: "\"b\"")
        let aRange = result.range(of: "\"a\"")
        #expect(bRange != nil && aRange != nil)
        #expect(bRange!.lowerBound < aRange!.lowerBound)
    }

    @Test func defaultConfigGivesTwoSpaceIndent() throws {
        let source = #"{"key":"value"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\n  \"key\""))
    }

    @Test func stringWithStructuralCharsPreservedIntact() throws {
        // The value "x:y,z" contains colon and comma — must not be split
        let source = #"{"s":"x:y,z"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\"x:y,z\""))
    }

    @Test func stringWithEscapedQuotePreserved() throws {
        let source = #"{"msg":"say \"hi\""}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains(#""say \"hi\"""#))
    }

    @Test func stringWithBracesPreserved() throws {
        let source = #"{"tpl":"{name}"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\"{name}\""))
    }

    @Test func outputIsValidJSONWithSameContent() throws {
        let source = #"{"b":1,"a":[1,2],"s":"x:y,z"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        let data = Data(result.utf8)
        let reparsed = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]
        #expect(reparsed != nil)
        #expect(reparsed?["b"] as? Int == 1)
        #expect((reparsed?["a"] as? [Int]) == [1, 2])
        #expect(reparsed?["s"] as? String == "x:y,z")
    }

    @Test func fourSpaceConfigGivesFourSpaceIndent() throws {
        let source = #"{"key":"value"}"#
        let config = FormatConfig(indentWidth: 4)
        let result = try NativeFormatter.json.format(source, config: config)
        #expect(result.contains("\n    \"key\""))
        #expect(!result.contains("\n  \"key\""))
    }

    @Test func tabConfigGivesTabIndent() throws {
        let source = #"{"key":"value"}"#
        let config = FormatConfig(useTabs: true)
        let result = try NativeFormatter.json.format(source, config: config)
        #expect(result.contains("\n\t\"key\""))
    }

    @Test func emptyObjectOnOneLine() throws {
        let source = #"{}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result == "{}")
    }

    @Test func emptyArrayOnOneLine() throws {
        let source = #"[]"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result == "[]")
    }

    @Test func nestedEmptyContainers() throws {
        let source = #"{"a":{},"b":[]}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\"a\": {}"))
        #expect(result.contains("\"b\": []"))
    }

    @Test func arrayOfObjectsFormatsCorrectly() throws {
        let source = #"[{"x":1},{"x":2}]"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("\n"))
        // Re-parse to confirm round-trip
        let reparsed = try JSONSerialization.jsonObject(with: Data(result.utf8), options: [])
        let arr = reparsed as? [[String: Int]]
        #expect(arr?.count == 2)
        #expect(arr?[0]["x"] == 1)
        #expect(arr?[1]["x"] == 2)
    }

    @Test func booleanAndNullPreserved() throws {
        let source = #"{"a":true,"b":false,"c":null}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        #expect(result.contains("true"))
        #expect(result.contains("false"))
        #expect(result.contains("null"))
    }

    @Test func deeplyNestedObjectIndentsCorrectly() throws {
        let source = #"{"a":{"b":{"c":1}}}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        // "c" should appear at depth 3: 6 spaces
        #expect(result.contains("\n      \"c\""))
    }

    @Test func invalidJSONThrows() {
        #expect(throws: FormatError.self) {
            try NativeFormatter.json.format("{invalid}", config: FormatConfig())
        }
    }

    @Test func emptySourceThrowsEmpty() {
        #expect(throws: FormatError.empty) {
            try NativeFormatter.json.format("", config: FormatConfig())
        }
    }

    @Test func whitespaceOnlySourceThrowsEmpty() {
        #expect(throws: FormatError.empty) {
            try NativeFormatter.json.format("  \n  ", config: FormatConfig())
        }
    }

    @Test func unicodeEscapeInStringPreserved() throws {
        let source = #"{"msg":"Hello"}"#
        let result = try NativeFormatter.json.format(source, config: FormatConfig())
        // The escape sequence must be preserved verbatim
        #expect(result.contains(#""Hello""#))
    }
}
