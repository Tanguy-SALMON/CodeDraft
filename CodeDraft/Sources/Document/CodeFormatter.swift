//
//  CodeFormatter.swift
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

// MARK: - Configuration

/// User-tunable formatting options. Defaults match the app's typical 2-space style.
struct FormatConfig: Equatable, Sendable {
    var indentWidth: Int
    var useTabs: Bool
    var printWidth: Int
    var preferProjectConfig: Bool
    var commandOverrides: [String: String]   // tool name -> user-provided command/path override

    init(
        indentWidth: Int = 2,
        useTabs: Bool = false,
        printWidth: Int = 100,
        preferProjectConfig: Bool = true,
        commandOverrides: [String: String] = [:]
    ) {
        self.indentWidth = indentWidth
        self.useTabs = useTabs
        self.printWidth = printWidth
        self.preferProjectConfig = preferProjectConfig
        self.commandOverrides = commandOverrides
    }
}

// MARK: - Types

/// Zero-dependency formatters implemented with Foundation alone.
enum NativeFormatter: Equatable, Sendable {
    case xml
    case json
}

/// How an external CLI tool consumes the buffer.
enum ExecutionMode: Equatable, Sendable {
    case stdin
    case tempFile
}

/// Describes the external CLI tool that formats a given language.
struct FormatterSpec: Equatable, Sendable {
    var tool: String              // primary CLI tool, e.g. "prettier"
    var fallbackTools: [String]   // ordered fallbacks, e.g. ["phpcbf"] (may be empty)
    var language: String          // logical id for argv building: "html","js","css","php","go","rust","python","c","markdown","yaml","vue"
    var fileExtension: String     // extension for --stdin-filepath / temp file, no dot, e.g. "html"
    var mode: ExecutionMode
}

/// The resolved plan for formatting the current document.
enum FormatStrategy: Equatable, Sendable {
    case native(NativeFormatter)
    case tool(FormatterSpec)
    case unsupported(language: String)
}

// MARK: - Errors

/// Errors surfaced to the user.
enum FormatError: LocalizedError, Equatable {
    case empty
    case invalidXML(String)
    case invalidJSON(String)
    case toolNotFound(tool: String, hint: String)
    case toolFailed(tool: String, message: String)
    case unsupported(language: String)

    var errorDescription: String? {
        switch self {
            case .empty:
                return "The document is empty."
            case .invalidXML(let detail):
                return "Invalid XML: \(detail)"
            case .invalidJSON(let detail):
                return "Invalid JSON: \(detail)"
            case .toolNotFound(let tool, let hint):
                return "Formatter \"\(tool)\" not found. \(hint)"
            case .toolFailed(let tool, let message):
                return "\"\(tool)\" exited with an error: \(message)"
            case .unsupported(let language):
                return "No formatter is configured for \"\(language)\"."
        }
    }
}

// MARK: - Strategy Router

enum CodeFormatter {
    /// Pure routing: maps a document's syntax name to a formatting strategy.
    static func strategy(forSyntax syntaxName: String) -> FormatStrategy {
        switch syntaxName {
            // Native — XML family
            case "XML", "SVG", "DTD":
                return .native(.xml)

            // Native — JSON
            case "JSON":
                return .native(.json)

            // Prettier — web languages
            case "HTML":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "html", fileExtension: "html", mode: .stdin))
            case "Vue":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "vue", fileExtension: "vue", mode: .stdin))
            case "JavaScript":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "js", fileExtension: "js", mode: .stdin))
            case "TypeScript":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "ts", fileExtension: "ts", mode: .stdin))
            case "CSS":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "css", fileExtension: "css", mode: .stdin))
            case "Markdown":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "markdown", fileExtension: "md", mode: .stdin))
            case "YAML":
                return .tool(FormatterSpec(tool: "prettier", fallbackTools: [], language: "yaml", fileExtension: "yaml", mode: .stdin))

            // php-cs-fixer — PHP
            case "PHP":
                return .tool(FormatterSpec(tool: "php-cs-fixer", fallbackTools: ["phpcbf"], language: "php", fileExtension: "php", mode: .tempFile))

            // clang-format — C family + Java
            case "C":
                return .tool(FormatterSpec(tool: "clang-format", fallbackTools: [], language: "c", fileExtension: "c", mode: .stdin))
            case "C++":
                return .tool(FormatterSpec(tool: "clang-format", fallbackTools: [], language: "cpp", fileExtension: "cpp", mode: .stdin))
            case "Objective-C":
                return .tool(FormatterSpec(tool: "clang-format", fallbackTools: [], language: "objc", fileExtension: "m", mode: .stdin))
            case "Java":
                return .tool(FormatterSpec(tool: "clang-format", fallbackTools: [], language: "java", fileExtension: "java", mode: .stdin))

            // gofmt
            case "Go":
                return .tool(FormatterSpec(tool: "gofmt", fallbackTools: [], language: "go", fileExtension: "go", mode: .stdin))

            // rustfmt
            case "Rust":
                return .tool(FormatterSpec(tool: "rustfmt", fallbackTools: [], language: "rust", fileExtension: "rs", mode: .stdin))

            // black
            case "Python":
                return .tool(FormatterSpec(tool: "black", fallbackTools: [], language: "python", fileExtension: "py", mode: .stdin))

            // swift-format (Apple) — fallback to swiftformat (Nick Lockwood)
            case "Swift":
                return .tool(FormatterSpec(tool: "swift-format", fallbackTools: ["swiftformat"], language: "swift", fileExtension: "swift", mode: .stdin))

            // shfmt — POSIX/bash shell scripts
            case "Shell Script", "Shell":
                return .tool(FormatterSpec(tool: "shfmt", fallbackTools: [], language: "shell", fileExtension: "sh", mode: .stdin))

            // taplo — TOML
            case "TOML":
                return .tool(FormatterSpec(tool: "taplo", fallbackTools: [], language: "toml", fileExtension: "toml", mode: .stdin))

            default:
                return .unsupported(language: syntaxName)
        }
    }


    // MARK: - Status listing (for Settings)

    /// One row per supported language, describing which tool formats it.
    /// Used by the Settings status panel to show install state at a glance.
    struct FormatterListing: Identifiable, Sendable {
        var id: String { syntaxName }
        let syntaxName: String   // the syntax/display name CodeDraft routes on, e.g. "JavaScript"
        let language: String     // logical id, e.g. "js" (or "xml"/"json" for native)
        let tool: String         // the primary tool name, e.g. "prettier"; "native" for built-ins
        let isNative: Bool       // true for the Foundation-only XML/JSON formatters
    }

    /// The full, ordered catalogue of supported languages and their formatters.
    /// Mirrors `strategy(forSyntax:)`; keep the two in sync when adding a formatter.
    static let allFormatters: [FormatterListing] = [
        // Native (Foundation-only)
        FormatterListing(syntaxName: "JSON", language: "json", tool: "native", isNative: true),
        FormatterListing(syntaxName: "XML", language: "xml", tool: "native", isNative: true),

        // prettier (web languages)
        FormatterListing(syntaxName: "HTML", language: "html", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "Vue", language: "vue", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "JavaScript", language: "js", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "TypeScript", language: "ts", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "CSS", language: "css", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "Markdown", language: "markdown", tool: "prettier", isNative: false),
        FormatterListing(syntaxName: "YAML", language: "yaml", tool: "prettier", isNative: false),

        // php-cs-fixer
        FormatterListing(syntaxName: "PHP", language: "php", tool: "php-cs-fixer", isNative: false),

        // clang-format (C family + Java)
        FormatterListing(syntaxName: "C", language: "c", tool: "clang-format", isNative: false),
        FormatterListing(syntaxName: "C++", language: "cpp", tool: "clang-format", isNative: false),
        FormatterListing(syntaxName: "Objective-C", language: "objc", tool: "clang-format", isNative: false),
        FormatterListing(syntaxName: "Java", language: "java", tool: "clang-format", isNative: false),

        // single-tool languages
        FormatterListing(syntaxName: "Go", language: "go", tool: "gofmt", isNative: false),
        FormatterListing(syntaxName: "Rust", language: "rust", tool: "rustfmt", isNative: false),
        FormatterListing(syntaxName: "Python", language: "python", tool: "black", isNative: false),
        FormatterListing(syntaxName: "Swift", language: "swift", tool: "swift-format", isNative: false),
        FormatterListing(syntaxName: "Shell Script", language: "shell", tool: "shfmt", isNative: false),
        FormatterListing(syntaxName: "TOML", language: "toml", tool: "taplo", isNative: false),
    ]
}

// MARK: - Native Formatters

extension NativeFormatter {

    /// Format `source` using the native (Foundation-only) implementation.
    func format(_ source: String, config: FormatConfig) throws -> String {
        switch self {
            case .xml:
                return try NativeFormatter.formatXML(source, config: config)
            case .json:
                return try NativeFormatter.formatJSON(source, config: config)
        }
    }

    // MARK: XML

    private static func formatXML(_ source: String, config: FormatConfig) throws -> String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FormatError.empty }

        let document: XMLDocument
        do {
            document = try XMLDocument(xmlString: source, options: [.nodePreserveCDATA])
        } catch {
            throw FormatError.invalidXML(error.localizedDescription)
        }

        let data = document.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
        guard var pretty = String(data: data, encoding: .utf8) else {
            // Fallback: should not occur in practice
            return source
        }

        // Strip trailing newline added by XMLDocument
        if pretty.hasSuffix("\n") {
            pretty = String(pretty.dropLast())
        }

        // XMLDocument's own per-level indent unit is fixed but version-dependent
        // (macOS has shipped both 2- and 4-space variants). Detect the actual unit
        // from the shallowest indented line, then renormalize every line to the
        // requested indentation — so output is deterministic and always honors `config`.
        func leadingWhitespaceCount(_ line: String) -> Int {
            line.prefix(while: { $0 == " " || $0 == "\t" }).count
        }

        let lines = pretty.components(separatedBy: "\n")
        let baseWidth = lines.lazy
            .map(leadingWhitespaceCount)
            .filter { $0 > 0 }
            .min() ?? 0
        guard baseWidth > 0 else { return pretty }  // flat document — nothing to indent

        let indentUnit = config.useTabs ? "\t" : String(repeating: " ", count: config.indentWidth)
        let reindented = lines.map { line -> String in
            let width = leadingWhitespaceCount(line)
            let level = width / baseWidth
            return String(repeating: indentUnit, count: level) + line.dropFirst(width)
        }

        return reindented.joined(separator: "\n")
    }

    // MARK: JSON

    private static func formatJSON(_ source: String, config: FormatConfig) throws -> String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FormatError.empty }

        guard let data = source.data(using: .utf8) else {
            throw FormatError.invalidJSON("Source is not valid UTF-8.")
        }

        // Validate via JSONSerialization (allows fragments)
        do {
            _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw FormatError.invalidJSON(error.localizedDescription)
        }

        // Pretty-print with an order-preserving structural tokenizer
        return try JSONPrettyPrinter.format(source, config: config)
    }
}

// MARK: - JSON Pretty Printer (order-preserving tokenizer)

private enum JSONPrettyPrinter {

    static func format(_ source: String, config: FormatConfig) throws -> String {
        let chars = Array(source.unicodeScalars)
        var index = chars.startIndex
        var output = ""
        var depth = 0
        let indentUnit: String = config.useTabs ? "\t" : String(repeating: " ", count: config.indentWidth)

        func indent() -> String { String(repeating: indentUnit, count: depth) }

        // Skip insignificant whitespace outside strings.
        func skipWhitespace() {
            while index < chars.endIndex, chars[index].value <= 32 {
                index = chars.index(after: index)
            }
        }

        // Read a JSON string literal (including surrounding quotes) verbatim.
        // Handles \" and \\ escapes correctly so structural chars inside strings
        // are not misinterpreted.
        func readString() throws -> String {
            guard index < chars.endIndex, chars[index] == "\"" else {
                throw FormatError.invalidJSON("Expected '\"' at string start.")
            }
            var result = "\""
            index = chars.index(after: index)  // consume opening quote
            var escaped = false
            while index < chars.endIndex {
                let ch = chars[index]
                index = chars.index(after: index)
                if escaped {
                    result.unicodeScalars.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    result.unicodeScalars.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    result += "\""
                    return result
                } else {
                    result.unicodeScalars.append(ch)
                }
            }
            throw FormatError.invalidJSON("Unterminated string literal.")
        }

        // Read a non-string token (number, boolean, null) up to the next structural char or whitespace.
        func readPrimitive() -> String {
            var result = ""
            while index < chars.endIndex {
                let ch = chars[index]
                if ch == "{" || ch == "}" || ch == "[" || ch == "]" || ch == "," || ch == ":" || ch.value <= 32 {
                    break
                }
                result.unicodeScalars.append(ch)
                index = chars.index(after: index)
            }
            return result
        }

        // Look ahead past whitespace to see if the next structural char closes an empty container.
        func peekNextNonWhitespace() -> Unicode.Scalar? {
            var peek = index
            while peek < chars.endIndex, chars[peek].value <= 32 {
                peek = chars.index(after: peek)
            }
            return peek < chars.endIndex ? chars[peek] : nil
        }

        skipWhitespace()

        while index < chars.endIndex {
            skipWhitespace()
            guard index < chars.endIndex else { break }

            let ch = chars[index]

            switch ch {
                case "{", "[":
                    let closer: Unicode.Scalar = ch == "{" ? "}" : "]"
                    index = chars.index(after: index)
                    output += String(ch)
                    if peekNextNonWhitespace() == closer {
                        skipWhitespace()
                        index = chars.index(after: index)
                        output += String(closer)
                    } else {
                        depth += 1
                        output += "\n" + indent()
                    }

                case "}", "]":
                    index = chars.index(after: index)
                    depth -= 1
                    output += "\n" + indent() + String(ch)

                case ",":
                    index = chars.index(after: index)
                    output += ","
                    skipWhitespace()
                    if index < chars.endIndex {
                        output += "\n" + indent()
                    }

                case ":":
                    index = chars.index(after: index)
                    output += ": "
                    skipWhitespace()

                case "\"":
                    let str = try readString()
                    output += str

                default:
                    let prim = readPrimitive()
                    output += prim
            }
        }

        return output
    }
}
