//
//  DraftLanguageGuesser.swift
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


// MARK: -

/// Best-effort, HIGH-CONFIDENCE language guess from raw content, for auto-highlighting pasted
/// snippets (PRP 29). Returns a SyntaxManager display name, or nil when not confident.
///
/// Priority order (highest → lowest):
///   1. PHP       — `<?php` literal (unambiguous)
///   2. HTML      — `<!doctype html` or `<html`/`</html>`/`</div>` tags
///   3. JSON      — starts with `{` or `[` AND JSONSerialization succeeds
///   4. XML       — starts with `<?xml` or `<` with closing tag pattern
///   5. SQL       — DML/DDL keyword at line start + corroborating token
///   6. Go        — `package main` or `func main()` + fmt. or :=
///   7. Rust      — `fn main()` / `let mut ` / `println!(` / `use std::`
///   8. Java      — `public class ` or `public static void main(` + `System.out.`
///   9. Swift     — Swift-specific tokens (guard let, @State, -> some, etc.)
///  10. C / C++   — `#include` + distinguishing tokens
///  11. TypeScript — JS tokens + explicit type annotations / TS-only constructs
///  12. JavaScript — function/arrow/const/let + console.log/require/import
///  13. Python    — def/class with `:`, import patterns, no dominant braces
///  14. CSS       — selector blocks with `prop: value;`
///  15. Shell Script — multiple shell-isms (if [, fi, for…do, echo, export)
///  16. YAML      — key: value lines, optional `---`, no braces
///  17. Markdown  — `# heading` + list items or fenced blocks (lowest; prose-only)
enum DraftLanguageGuesser {

    // The high branch count is intrinsic: `guess(content:)` is a single ordered priority cascade
    // over ~17 languages, deliberately kept as one linear, top-to-bottom readable pass rather than
    // fragmented across helpers that would each need the same shared `sample`/`lines` context.
    // swiftlint:disable cyclomatic_complexity

    /// Scans up to the first 8 KB of `content` and returns a SyntaxManager display name,
    /// or `nil` when confidence is insufficient.
    static func guess(content: String) -> String? {
        guard !content.isEmpty else { return nil }

        // Cap at 8 KB to keep large-paste performance bounded.
        let scanLimit = content.index(content.startIndex,
                                      offsetBy: min(content.count, 8_192))
        let sample = String(content[content.startIndex..<scanLimit])
        let lower = sample.lowercased()

        // Split into lines once; reused by many detectors.
        let lines = sample.components(separatedBy: .newlines)

        // ── 1. PHP ──────────────────────────────────────────────────────────
        if lower.contains("<?php") {
            return "PHP"
        }

        // ── 2. HTML ─────────────────────────────────────────────────────────
        // Strong: explicit doctype or top-level html tags / div close.
        if lower.contains("<!doctype html")
            || lower.contains("<html")
            || lower.contains("</html>")
            || lower.contains("</div>") {
            return "HTML"
        }

        // ── 3. JSON ─────────────────────────────────────────────────────────
        // Most reliable: the parser either succeeds or it doesn't.
        let trimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = sample.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return "JSON"
            }
        }

        // ── 4. XML ───────────────────────────────────────────────────────────
        // Only fire when there's an explicit XML declaration or SVG/RSS root.
        if lower.hasPrefix("<?xml") || lower.hasPrefix("<svg") || lower.hasPrefix("<rss") {
            return "XML"
        }

        // ── 5. SQL ───────────────────────────────────────────────────────────
        // Require a DML/DDL keyword at a line start AND a corroborating token.
        let sqlKeywords = ["select ", "insert into", "update ", "delete from",
                           "create table", "drop table", "alter table"]
        let hasSQLKeyword = lines.contains { line in
            let stripped = line.trimmingCharacters(in: .whitespaces).lowercased()
            return sqlKeywords.contains { stripped.hasPrefix($0) }
        }
        if hasSQLKeyword {
            let hasCorroboration = lower.contains(";")
                || lower.contains(" from ")
                || lower.contains(" where ")
            if hasCorroboration {
                return "SQL"
            }
        }

        // ── 6. Go ────────────────────────────────────────────────────────────
        // `package main` or `func main()` alongside either `fmt.` or `:=`
        let hasGoPackage = sample.contains("package main") || sample.contains("package ")
        let hasGoFunc = sample.contains("func main()") || sample.contains("func ")
        if hasGoPackage || hasGoFunc {
            let hasGoIdiom = sample.contains("fmt.") || sample.contains(":=")
            if hasGoIdiom && hasGoPackage {
                return "Go"
            }
            // Stronger: both func + := (no ambiguity with Swift)
            if sample.contains("func main()") && sample.contains(":=") {
                return "Go"
            }
        }

        // ── 7. Rust ──────────────────────────────────────────────────────────
        let rustSignals: [String] = ["fn main()", "let mut ", "println!(", "use std::"]
        let rustCount = rustSignals.filter { sample.contains($0) }.count
        if rustCount >= 1 {
            // Require at least one highly specific Rust token
            let strongRust = sample.contains("fn main()")
                || sample.contains("let mut ")
                || sample.contains("use std::")
            if strongRust {
                return "Rust"
            }
        }

        // ── 8. Java ──────────────────────────────────────────────────────────
        // public class + System.out, or the canonical main signature
        let hasPublicClass = sample.contains("public class ")
        let hasSystemOut = sample.contains("System.out.")
        let hasMainSig = sample.contains("public static void main(")
        if (hasPublicClass || hasMainSig) && hasSystemOut {
            return "Java"
        }
        if hasPublicClass && hasMainSig {
            return "Java"
        }

        // ── 9. Swift ─────────────────────────────────────────────────────────
        // Require a Swift-exclusive token to avoid misclassifying JS/Go/Rust.
        let swiftImport = sample.contains("import Foundation")
            || sample.contains("import SwiftUI")
            || sample.contains("import AppKit")
            || sample.contains("import UIKit")
        let swiftExclusive = sample.contains("guard let ")
            || sample.contains("guard var ")
            || sample.contains("@State ")
            || sample.contains("@Published ")
            || sample.contains("@ObservedObject")
            || sample.contains("-> some ")
            || sample.contains("var body: some")
        let swiftFuncLet = sample.contains("func ") && sample.contains("let ")
            && (sample.contains("struct ") || sample.contains("enum ")
                || sample.contains("class ") || sample.contains("protocol "))
        if swiftImport || swiftExclusive || (swiftFuncLet && sample.contains("->")) {
            return "Swift"
        }

        // ── 10. C / C++ ───────────────────────────────────────────────────────
        // `#include` is strongly C-family.
        if sample.contains("#include") {
            let isCpp = sample.contains("std::")
                || sample.contains("template<")
                || sample.contains("template <")
                || sample.contains("cout <<")
                || (sample.contains("class ") && sample.contains("public:"))
            if isCpp {
                return "C++"
            }
            // C: require int main( or printf( to avoid false positives on .h snippets
            if sample.contains("int main(") || sample.contains("printf(")
                || sample.contains("scanf(") || sample.contains("malloc(") {
                return "C"
            }
            // If we have #include but can't distinguish, still lean C++/C based on header style
            if sample.contains("<iostream>") || sample.contains("<vector>")
                || sample.contains("<string>") {
                return "C++"
            }
            if sample.contains("<stdio.h>") || sample.contains("<stdlib.h>")
                || sample.contains("<string.h>") {
                return "C"
            }
            // Ambiguous #include without further signals → nil (conservative)
        }

        // ── 11 & 12. TypeScript / JavaScript ──────────────────────────────────
        // TS-exclusive constructs can identify TypeScript even without JS signal count.
        let tsExclusiveSignals: [String] = ["interface ", "namespace ", "implements ",
                                            "readonly ", ": string[]", ": number[]",
                                            ": Record<", ": Array<"]
        let tsExclusiveCount = tsExclusiveSignals.filter { sample.contains($0) }.count

        // TS type annotation signals (need corroboration)
        let tsTypeSignals: [String] = [": string", ": number", ": boolean", ": void",
                                       "as string", "as number"]
        let tsTypeCount = tsTypeSignals.filter { sample.contains($0) }.count

        // A standalone `interface Foo { ... }` is unambiguously TypeScript
        if tsExclusiveCount >= 1 && (tsTypeCount >= 1 || sample.contains("{")) {
            return "TypeScript"
        }

        // Count JS signals; require at least 2 for confidence.
        let jsSignals: [String] = ["function ", " => ", "const ", "let ", "console.log(",
                                   "require(", " from '", " from \""]
        let jsCount = jsSignals.filter { sample.contains($0) }.count

        // "import ... from" or "export " are JS/TS; require at least 2 JS signals.
        let hasImportExport = sample.contains("import ") && sample.contains(" from ")
        let hasExport = sample.contains("export ")

        if jsCount >= 2 || (hasImportExport && jsCount >= 1) || (hasExport && jsCount >= 2) {
            // TypeScript: explicit type annotations or TS-only constructs
            let tsAllSignals = tsExclusiveSignals + tsTypeSignals
            let tsAllCount = tsAllSignals.filter { sample.contains($0) }.count
            if tsAllCount >= 1 {
                return "TypeScript"
            }
            return "JavaScript"
        }

        // Single strong JS signal — still too risky without corroboration → continue

        // ── 13. Python ────────────────────────────────────────────────────────
        // Require Python-specific patterns; actively disfavor if C-style dominates.
        let hasPyDef = lines.contains { line in
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            return (trimmedLine.hasPrefix("def ") && trimmedLine.hasSuffix(":"))
                || (trimmedLine.hasPrefix("async def ") && trimmedLine.hasSuffix(":"))
        }
        let hasPyClass = lines.contains { line in
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            return trimmedLine.hasPrefix("class ") && trimmedLine.hasSuffix(":")
        }
        let hasPyImport = lines.contains { line in
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            return trimmedLine.hasPrefix("import ") || trimmedLine.hasPrefix("from ")
        }
        let hasPyPrint = sample.contains("print(")

        // Guard against C-family false positives: semicolons at line ends + braces
        let semiCount = sample.filter { $0 == ";" }.count
        let braceCount = sample.filter { $0 == "{" || $0 == "}" }.count
        let cStyleDominant = semiCount > 3 && braceCount > 3

        // Require at least def or (class: + import) or (import + print)
        let pyStrongSignal = hasPyDef
            || (hasPyClass && hasPyImport)
            || (hasPyImport && hasPyPrint && !cStyleDominant)
        if pyStrongSignal && !cStyleDominant {
            return "Python"
        }

        // ── 14. CSS ──────────────────────────────────────────────────────────
        // Require: selector { prop: value; } pattern.
        // Guard against JS/Swift/Python code that uses braces or function keywords.
        if !sample.contains("function") && !sample.contains("func ")
            && !sample.contains("def ") {
            var inBlock = false
            var propValueCount = 0
            var blockCount = 0
            for line in lines {
                let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                // Multi-line: line ends with `{`
                if trimmedLine.hasSuffix("{") && !trimmedLine.hasPrefix("//") {
                    inBlock = true
                    blockCount += 1
                    // Check if the opening brace line also contains `prop: value;` (single-line block)
                    // e.g., "body { color: red; }"  — won't match here, handled below
                } else if trimmedLine == "}" || trimmedLine == "};" || trimmedLine.hasSuffix("}") {
                    inBlock = false
                } else if inBlock && trimmedLine.contains(":") && trimmedLine.hasSuffix(";") {
                    propValueCount += 1
                }
            }

            // Also handle single-line blocks: `selector { prop: value; }`
            // Use a simple pattern: `{` followed somewhere by `: ` and `; }`
            if blockCount == 0 {
                // Detect `word { word: word; }` on a single line
                for line in lines {
                    let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                    if trimmedLine.contains("{") && trimmedLine.contains("}") && trimmedLine.contains(":") && trimmedLine.contains(";") {
                        // Ensure the colon is inside the braces (not just any colon like in ternary)
                        if let openBrace = trimmedLine.firstIndex(of: "{"),
                           let closeBrace = trimmedLine.lastIndex(of: "}"),
                           openBrace < closeBrace {
                            let selector = String(trimmedLine[trimmedLine.startIndex..<openBrace])
                            let inner = String(trimmedLine[trimmedLine.index(after: openBrace)..<closeBrace])
                            // Guard: selector must not look like a function call or condition.
                            // CSS selectors don't contain `(`, `=`, `if`, `switch`, `for`.
                            let badSelectorTokens = ["(", "=", "if ", "switch", "for "]
                            let selectorIsClean = !badSelectorTokens.contains { selector.contains($0) }
                            // inner should have `word: value;` style
                            if selectorIsClean && inner.contains(":") && inner.contains(";") {
                                blockCount += 1
                                propValueCount += 1
                            }
                        }
                    }
                }
            }

            if blockCount >= 1 && propValueCount >= 1 {
                return "CSS"
            }
        }

        // ── 15. Shell Script ──────────────────────────────────────────────────
        // Require at least 3 distinct shell-isms for confidence.
        var shellScore = 0
        if sample.contains("if [ ") || sample.contains("if [[ ") { shellScore += 1 }
        if sample.contains("\nfi") || sample.contains("\nfi\n") || sample.hasSuffix("fi") { shellScore += 1 }
        if sample.contains("; do") || sample.contains(";do") { shellScore += 1 }
        if sample.contains("echo ") { shellScore += 1 }
        if sample.contains("$(") { shellScore += 1 }
        if sample.contains("export ") { shellScore += 1 }
        if sample.contains("#!/bin/") || sample.contains("#!/usr/bin/env ") { shellScore += 2 }
        if shellScore >= 3 {
            return "Shell Script"
        }

        // ── 16. YAML ─────────────────────────────────────────────────────────
        // Require multiple `key: value` lines and no braces (which would be JSON/JS).
        if !sample.contains("{") && !sample.contains("}") {
            let yamlLines = lines.filter { line in
                let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                // Must match `word: ` pattern; exclude markdown headers and SQL
                guard !trimmedLine.hasPrefix("#") && !trimmedLine.hasPrefix("//") else { return false }
                guard let colonIndex = trimmedLine.firstIndex(of: ":") else { return false }
                let afterColon = trimmedLine[trimmedLine.index(after: colonIndex)...]
                return afterColon.hasPrefix(" ") || afterColon.isEmpty
            }
            let hasDashes = lines.contains { $0.trimmingCharacters(in: .whitespaces) == "---" }
            // Require at least 3 key: value lines OR 2 + leading `---`
            if yamlLines.count >= 3 || (yamlLines.count >= 2 && hasDashes) {
                // Final guard: must not look like prose (no sentences ending in period)
                let proseLikeLines = lines.filter {
                    $0.trimmingCharacters(in: .whitespaces).hasSuffix(".")
                }.count
                if proseLikeLines < 2 {
                    return "YAML"
                }
            }
        }

        // ── 17. Markdown ─────────────────────────────────────────────────────
        // Lowest priority; only when clearly prose + markup.
        let hasH1 = lines.contains { $0.hasPrefix("# ") }
        let hasList = lines.contains { line in
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            return trimmedLine.hasPrefix("- ") || trimmedLine.hasPrefix("* ") || trimmedLine.hasPrefix("+ ")
        }
        let hasFenced = sample.contains("```")
        if hasH1 && (hasList || hasFenced) {
            // Guard against code that happens to have a comment starting with `# `
            // by requiring that the heading line looks prose-like (mixed case, words).
            let h1Lines = lines.filter { $0.hasPrefix("# ") }
            let proseHeading = h1Lines.contains { line in
                let heading = line.dropFirst(2)  // drop "# "
                return heading.contains(" ")     // at least two words
            }
            if proseHeading {
                return "Markdown"
            }
        }

        return nil
    }
    // swiftlint:enable cyclomatic_complexity
}
