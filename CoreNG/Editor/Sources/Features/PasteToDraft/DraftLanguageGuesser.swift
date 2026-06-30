import Foundation

/// Best-effort, high-confidence language guess from raw content, for auto-highlighting pasted
/// snippets (PRP 29). Returns a display name compatible with syntax highlighting, or nil
/// when confidence is insufficient.
///
/// Priority order (highest → lowest):
///   1. PHP       — `<?php` literal (unambiguous)
///   2. HTML      — `<!doctype html` or `<html`/`</html>`/`</div>` tags
///   3. JSON      — starts with `{` or `[` AND JSONSerialization succeeds
///   4. XML       — starts with `<?xml` or `<svg`/`<rss`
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
public enum DraftLanguageGuesser {

    // swiftlint:disable cyclomatic_complexity

    /// Scans up to the first 8 KB of `content` and returns a syntax display name,
    /// or `nil` when confidence is insufficient.
    public static func guess(content: String) -> String? {
        guard !content.isEmpty else { return nil }

        // Cap at 8 KB to keep large-paste performance bounded.
        let scanLimit = content.index(content.startIndex,
                                      offsetBy: min(content.count, 8_192))
        let sample = String(content[content.startIndex..<scanLimit])
        let lower = sample.lowercased()
        let lines = sample.components(separatedBy: .newlines)

        // ── 1. PHP ──────────────────────────────────────────────────────────
        if lower.contains("<?php") { return "PHP" }

        // ── 2. HTML ─────────────────────────────────────────────────────────
        if lower.contains("<!doctype html")
            || lower.contains("<html")
            || lower.contains("</html>")
            || lower.contains("</div>") {
            return "HTML"
        }

        // ── 3. JSON ─────────────────────────────────────────────────────────
        let trimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = sample.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return "JSON"
            }
        }

        // ── 4. XML ───────────────────────────────────────────────────────────
        if lower.hasPrefix("<?xml") || lower.hasPrefix("<svg") || lower.hasPrefix("<rss") {
            return "XML"
        }

        // ── 5. SQL ───────────────────────────────────────────────────────────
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
            if hasCorroboration { return "SQL" }
        }

        // ── 6. Go ────────────────────────────────────────────────────────────
        let hasGoPackage = sample.contains("package main") || sample.contains("package ")
        let hasGoFunc = sample.contains("func main()") || sample.contains("func ")
        if hasGoPackage || hasGoFunc {
            let hasGoIdiom = sample.contains("fmt.") || sample.contains(":=")
            if hasGoIdiom && hasGoPackage { return "Go" }
            if sample.contains("func main()") && sample.contains(":=") { return "Go" }
        }

        // ── 7. Rust ──────────────────────────────────────────────────────────
        let rustSignals: [String] = ["fn main()", "let mut ", "println!(", "use std::"]
        let rustCount = rustSignals.filter { sample.contains($0) }.count
        if rustCount >= 1 {
            let strongRust = sample.contains("fn main()")
                || sample.contains("let mut ")
                || sample.contains("use std::")
            if strongRust { return "Rust" }
        }

        // ── 8. Java ──────────────────────────────────────────────────────────
        let hasPublicClass = sample.contains("public class ")
        let hasSystemOut = sample.contains("System.out.")
        let hasMainSig = sample.contains("public static void main(")
        if (hasPublicClass || hasMainSig) && hasSystemOut { return "Java" }
        if hasPublicClass && hasMainSig { return "Java" }

        // ── 9. Swift ─────────────────────────────────────────────────────────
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
        if sample.contains("#include") {
            let isCpp = sample.contains("std::")
                || sample.contains("template<")
                || sample.contains("template <")
                || sample.contains("cout <<")
                || (sample.contains("class ") && sample.contains("public:"))
            if isCpp { return "C++" }
            if sample.contains("int main(") || sample.contains("printf(")
                || sample.contains("scanf(") || sample.contains("malloc(") {
                return "C"
            }
            if sample.contains("<iostream>") || sample.contains("<vector>")
                || sample.contains("<string>") { return "C++" }
            if sample.contains("<stdio.h>") || sample.contains("<stdlib.h>")
                || sample.contains("<string.h>") { return "C" }
        }

        // ── 11 & 12. TypeScript / JavaScript ──────────────────────────────────
        let tsExclusiveSignals: [String] = ["interface ", "namespace ", "implements ",
                                            "readonly ", ": string[]", ": number[]",
                                            ": Record<", ": Array<"]
        let tsExclusiveCount = tsExclusiveSignals.filter { sample.contains($0) }.count
        let tsTypeSignals: [String] = [": string", ": number", ": boolean", ": void",
                                       "as string", "as number"]
        let tsTypeCount = tsTypeSignals.filter { sample.contains($0) }.count
        if tsExclusiveCount >= 1 && (tsTypeCount >= 1 || sample.contains("{")) {
            return "TypeScript"
        }

        let jsSignals: [String] = ["function ", " => ", "const ", "let ", "console.log(",
                                   "require(", " from '", " from \""]
        let jsCount = jsSignals.filter { sample.contains($0) }.count
        let hasImportExport = sample.contains("import ") && sample.contains(" from ")
        let hasExport = sample.contains("export ")
        if jsCount >= 2 || (hasImportExport && jsCount >= 1) || (hasExport && jsCount >= 2) {
            let tsAllSignals = tsExclusiveSignals + tsTypeSignals
            let tsAllCount = tsAllSignals.filter { sample.contains($0) }.count
            if tsAllCount >= 1 { return "TypeScript" }
            return "JavaScript"
        }

        // ── 13. Python ────────────────────────────────────────────────────────
        let hasPyDef = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return (t.hasPrefix("def ") && t.hasSuffix(":"))
                || (t.hasPrefix("async def ") && t.hasSuffix(":"))
        }
        let hasPyClass = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("class ") && t.hasSuffix(":")
        }
        let hasPyImport = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("import ") || t.hasPrefix("from ")
        }
        let hasPyPrint = sample.contains("print(")
        let semiCount = sample.filter { $0 == ";" }.count
        let braceCount = sample.filter { $0 == "{" || $0 == "}" }.count
        let cStyleDominant = semiCount > 3 && braceCount > 3
        let pyStrongSignal = hasPyDef
            || (hasPyClass && hasPyImport)
            || (hasPyImport && hasPyPrint && !cStyleDominant)
        if pyStrongSignal && !cStyleDominant { return "Python" }

        // ── 14. CSS ──────────────────────────────────────────────────────────
        if !sample.contains("function") && !sample.contains("func ") && !sample.contains("def ") {
            var inBlock = false
            var propValueCount = 0
            var blockCount = 0
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasSuffix("{") && !t.hasPrefix("//") {
                    inBlock = true; blockCount += 1
                } else if t == "}" || t == "};" || t.hasSuffix("}") {
                    inBlock = false
                } else if inBlock && t.contains(":") && t.hasSuffix(";") {
                    propValueCount += 1
                }
            }
            if blockCount == 0 {
                for line in lines {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if t.contains("{") && t.contains("}") && t.contains(":") && t.contains(";") {
                        if let openBrace = t.firstIndex(of: "{"),
                           let closeBrace = t.lastIndex(of: "}"),
                           openBrace < closeBrace {
                            let selector = String(t[t.startIndex..<openBrace])
                            let inner = String(t[t.index(after: openBrace)..<closeBrace])
                            let bad = ["(", "=", "if ", "switch", "for "]
                            if !bad.contains(where: { selector.contains($0) })
                                && inner.contains(":") && inner.contains(";") {
                                blockCount += 1; propValueCount += 1
                            }
                        }
                    }
                }
            }
            if blockCount >= 1 && propValueCount >= 1 { return "CSS" }
        }

        // ── 15. Shell Script ──────────────────────────────────────────────────
        var shellScore = 0
        if sample.contains("if [ ") || sample.contains("if [[ ") { shellScore += 1 }
        if sample.contains("\nfi") || sample.contains("\nfi\n") || sample.hasSuffix("fi") { shellScore += 1 }
        if sample.contains("; do") || sample.contains(";do") { shellScore += 1 }
        if sample.contains("echo ") { shellScore += 1 }
        if sample.contains("$(") { shellScore += 1 }
        if sample.contains("export ") { shellScore += 1 }
        if sample.contains("#!/bin/") || sample.contains("#!/usr/bin/env ") { shellScore += 2 }
        if shellScore >= 3 { return "Shell Script" }

        // ── 16. YAML ─────────────────────────────────────────────────────────
        if !sample.contains("{") && !sample.contains("}") {
            let yamlLines = lines.filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                guard !t.hasPrefix("#") && !t.hasPrefix("//") else { return false }
                guard let colonIndex = t.firstIndex(of: ":") else { return false }
                let afterColon = t[t.index(after: colonIndex)...]
                return afterColon.hasPrefix(" ") || afterColon.isEmpty
            }
            let hasDashes = lines.contains { $0.trimmingCharacters(in: .whitespaces) == "---" }
            if yamlLines.count >= 3 || (yamlLines.count >= 2 && hasDashes) {
                let proseLike = lines.filter { $0.trimmingCharacters(in: .whitespaces).hasSuffix(".") }.count
                if proseLike < 2 { return "YAML" }
            }
        }

        // ── 17. Markdown ─────────────────────────────────────────────────────
        let hasH1 = lines.contains { $0.hasPrefix("# ") }
        let hasList = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ")
        }
        let hasFenced = sample.contains("```")
        if hasH1 && (hasList || hasFenced) {
            let h1Lines = lines.filter { $0.hasPrefix("# ") }
            let proseHeading = h1Lines.contains { line in
                let heading = line.dropFirst(2)
                return heading.contains(" ")
            }
            if proseHeading { return "Markdown" }
        }

        return nil
    }

    // swiftlint:enable cyclomatic_complexity
}
