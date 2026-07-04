import Foundation

// MARK: - Minimap outline detection
//
// The legacy MinimapView draws Xcode-style pill labels over the blocks for headings, MARK
// comments, and function/class declarations. CoreNG has no tree-sitter outline wired to the
// minimap, so this is a lightweight, self-contained, regex-based detector, language-tuned via
// the document's `Language.name`. It surfaces the landmarks that actually help you navigate:
//
//   • declarations  — functions, classes, structs, methods (`.symbol`)
//   • entry points   — Python `if __name__ == "__main__":`, Go `func main`/`init`,
//                       Swift `@main`, C/C++ `int main(...)` (`.entry`, drawn bold)
//   • MARK: comments — section markers in any language (`.mark`)
//   • Markdown headings — ONLY in Markdown/plaintext, never in `#`-comment code (`.heading`)
//
// The heading rule is deliberately gated: `# foo` is a *comment* in Python/Shell/Ruby/etc., so
// treating every `#` line as a heading (the previous behaviour) filled the minimap with comments
// instead of code. Comments are never emitted as outline items except an explicit `MARK:`.

struct MinimapOutlineItem {
    enum Kind { case heading, mark, symbol, entry }
    let line: Int          // 0-based line index
    let title: String
    let kind: Kind
    var isBold: Bool { kind == .mark || kind == .entry }
}

enum MinimapOutlineDetector {

    /// Scans `lines` for entry-point/declaration/MARK/heading markers. `languageName` selects the
    /// rule set (`Language.all`'s display name, e.g. "Swift"/"Python"); nil = unknown content.
    static func items(in lines: [String], languageName: String?) -> [MinimapOutlineItem] {
        guard !lines.isEmpty else { return [] }
        var result: [MinimapOutlineItem] = []
        result.reserveCapacity(64)

        let entryPatterns  = entryRegexes(for: languageName)
        let symbolPatterns = symbolRegexes(for: languageName)
        // Markdown headings only make sense where `#` is not a comment.
        let allowHeadings  = languageName == "Markdown" || languageName == nil

        for (i, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            // Entry points first — they're the most useful landmark, and some (e.g. Python's
            // `if __name__ == "__main__":`) would otherwise be missed entirely.
            if let title = firstTitle(entryPatterns, in: line) {
                result.append(MinimapOutlineItem(line: i, title: title, kind: .entry))
                continue
            }
            if let mark = markTitle(in: line) {
                result.append(MinimapOutlineItem(line: i, title: mark, kind: .mark))
                continue
            }
            if allowHeadings, let heading = headingTitle(in: line) {
                result.append(MinimapOutlineItem(line: i, title: heading, kind: .heading))
                continue
            }
            if let title = firstTitle(symbolPatterns, in: line) {
                result.append(MinimapOutlineItem(line: i, title: title, kind: .symbol))
            }
        }
        return result
    }

    // MARK: - MARK comments (any language: //, #, --, /* */)

    private static let markRegex = try? NSRegularExpression(
        pattern: #"^(?://|#|--|/\*)\s*MARK:\s*-?\s*(.+?)\s*(?:\*/)?$"#,
        options: [.caseInsensitive])

    private static func markTitle(in line: String) -> String? {
        guard let markRegex else { return nil }
        let ns = line as NSString
        guard let m = markRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        let title = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    // MARK: - Headings (`# Title` — Markdown/plaintext only; gated by `allowHeadings`)

    private static func headingTitle(in line: String) -> String? {
        guard line.hasPrefix("#"), !line.hasPrefix("#!") else { return nil }   // exclude shebangs
        var rest = Substring(line)
        var level = 0
        while rest.first == "#" { rest.removeFirst(); level += 1 }
        guard level <= 6, rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    // MARK: - Pattern helpers

    private struct SymbolPattern {
        let regex: NSRegularExpression
        /// The literal shown when the pattern has no capture group (fixed-name entry points).
        let literal: String?

        func firstMatch(in line: String) -> String? {
            let ns = line as NSString
            guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
                return nil
            }
            if m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound {
                return ns.substring(with: m.range(at: 1))
            }
            return literal   // capture-less entry point (e.g. "main")
        }
    }

    private static func firstTitle(_ patterns: [SymbolPattern], in line: String) -> String? {
        for p in patterns { if let t = p.firstMatch(in: line) { return t } }
        return nil
    }

    private static func pattern(_ p: String, literal: String? = nil,
                                caseInsensitive: Bool = false) -> SymbolPattern? {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        return (try? NSRegularExpression(pattern: p, options: opts))
            .map { SymbolPattern(regex: $0, literal: literal) }
    }

    // MARK: - Entry points (drawn bold), language-tuned

    private static func entryRegexes(for languageName: String?) -> [SymbolPattern] {
        switch languageName {
        case "Python":
            return [pattern(#"^if\s+__name__\s*==\s*['"]__main__['"]\s*:"#, literal: "__main__")]
                .compactMap { $0 }
        case "Go":
            return [
                pattern(#"^func\s+main\s*\("#, literal: "main"),
                pattern(#"^func\s+init\s*\("#, literal: "init"),
            ].compactMap { $0 }
        case "Rust":
            return [pattern(#"^\s*(?:pub\s+)?(?:async\s+)?fn\s+main\s*\("#, literal: "main")]
                .compactMap { $0 }
        case "Swift":
            return [
                pattern(#"^@main\b"#, literal: "@main"),
                pattern(#"^\s*static\s+func\s+main\s*\("#, literal: "main"),
            ].compactMap { $0 }
        case "C", "C++", "Objective-C":
            return [pattern(#"^\s*int\s+main\s*\("#, literal: "main")].compactMap { $0 }
        case "Java", "Kotlin", "C#":
            return [
                pattern(#"\bstatic\s+void\s+[Mm]ain\s*\("#, literal: "main"),           // Java / C#
                pattern(#"^\s*fun\s+main\s*\("#, literal: "main"),                       // Kotlin
            ].compactMap { $0 }
        case "JavaScript", "TypeScript", "PHP", "Ruby", "Shell Script", "Metal", "AppleScript", "SQL":
            return []   // no conventional single entry point
        default:
            return []
        }
    }

    // MARK: - Symbol declarations (function / class / struct / …), language-tuned

    private static func symbolRegexes(for languageName: String?) -> [SymbolPattern] {
        switch languageName {
        case "Swift":
            return [
                pattern(#"^\s*(?:@\w+\s+)*(?:(?:public|private|internal|fileprivate|open|final|static|class|mutating|override|convenience|required)\s+)*func\s+(\w+)"#),
                pattern(#"^\s*(?:(?:public|private|internal|fileprivate|open|final|indirect)\s+)*(?:class|struct|enum|protocol|extension|actor)\s+(\w+)"#),
            ].compactMap { $0 }
        case "Python":
            return [
                pattern(#"^\s*(?:async\s+)?def\s+(\w+)"#),
                pattern(#"^\s*class\s+(\w+)"#),
            ].compactMap { $0 }
        case "JavaScript", "TypeScript":
            return [
                pattern(#"^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?function\s*\*?\s+(\w+)"#),
                pattern(#"^\s*(?:export\s+)?(?:default\s+)?(?:abstract\s+)?class\s+(\w+)"#),
                pattern(#"^\s*(?:export\s+)?(?:const|let|var)\s+(\w+)\s*=\s*(?:async\s*)?(?:function\b|\([^)]*\)\s*=>|\w+\s*=>)"#),
                pattern(#"^\s*(?:public|private|protected|static|async|readonly)?\s*(\w+)\s*\([^)]*\)\s*[:{]"#),  // TS class methods
            ].compactMap { $0 }
        case "Go":
            return [
                pattern(#"^func\s+\([^)]*\)\s*(\w+)"#),   // method (captures the method name)
                pattern(#"^func\s+(\w+)"#),
                pattern(#"^type\s+(\w+)\s+(?:struct|interface)"#),
            ].compactMap { $0 }
        case "Rust":
            return [
                pattern(#"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?fn\s+(\w+)"#),
                pattern(#"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:struct|enum|trait|union)\s+(\w+)"#),
                pattern(#"^\s*impl(?:\s*<[^>]*>)?\s+(?:\w+\s+for\s+)?(\w+)"#),
            ].compactMap { $0 }
        case "Java", "Kotlin", "C#":
            return [
                pattern(#"^\s*(?:@\w+\s+)*(?:public|private|protected|internal|static|final|abstract|open|sealed|data)\s+.*?\b(?:class|interface|object|enum|record|struct)\s+(\w+)"#),
                pattern(#"^\s*(?:class|interface|object|enum|record|struct)\s+(\w+)"#),
                pattern(#"^\s*(?:(?:public|private|internal|protected|override|suspend|inline|operator)\s+)*fun\s+(\w+)"#),   // Kotlin
            ].compactMap { $0 }
        case "PHP":
            return [
                pattern(#"^\s*(?:(?:public|private|protected|static|abstract|final)\s+)*function\s+(\w+)"#),
                pattern(#"^\s*(?:abstract\s+|final\s+)?(?:class|interface|trait|enum)\s+(\w+)"#),
                pattern(#"^\s*namespace\s+([\w\\]+)"#),
            ].compactMap { $0 }
        case "Ruby":
            return [
                pattern(#"^\s*def\s+(self\.\w+|\w+)"#),
                pattern(#"^\s*(?:class|module)\s+(\w+)"#),
            ].compactMap { $0 }
        case "Shell Script":
            return [
                pattern(#"^\s*function\s+(\w+)"#),
                pattern(#"^\s*(\w+)\s*\(\)\s*\{"#),
            ].compactMap { $0 }
        case "SQL":
            return [
                pattern(#"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?[`"]?(\w+)"#, caseInsensitive: true),
                pattern(#"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?(?:VIEW|PROCEDURE|FUNCTION|TRIGGER|INDEX)\s+[`"]?(\w+)"#, caseInsensitive: true),
            ].compactMap { $0 }
        case "Objective-C":
            return [
                pattern(#"^\s*@interface\s+(\w+)"#),
                pattern(#"^\s*@implementation\s+(\w+)"#),
                pattern(#"^\s*@protocol\s+(\w+)"#),
                pattern(#"^\s*[-+]\s*\([^)]*\)\s*(\w+)"#),   // - (void)method / + (id)classMethod
            ].compactMap { $0 }
        case "C", "C++":
            return [
                pattern(#"^\s*(?:class|struct|union|namespace)\s+(\w+)"#),                    // C++ types
                pattern(#"^\s*(?:[\w:<>*&\s]+?\s+)([A-Za-z_]\w*)\s*\([^;]*\)\s*(?:const\s*)?\{?\s*$"#),  // free functions
            ].compactMap { $0 }
        case "Metal":
            return [
                pattern(#"^\s*(?:kernel|vertex|fragment)\s+[\w:<>*&\s]+?\s+(\w+)\s*\("#),   // shader entry funcs
                pattern(#"^\s*struct\s+(\w+)"#),
            ].compactMap { $0 }
        case "AppleScript":
            return [
                pattern(#"^\s*(?:on|to)\s+(\w+)"#, caseInsensitive: true),   // handlers
                pattern(#"^\s*script\s+(\w+)"#, caseInsensitive: true),      // script objects
            ].compactMap { $0 }
        default:
            return []
        }
    }
}
