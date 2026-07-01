import Foundation

// MARK: - Minimap outline detection
//
// The legacy MinimapView draws Xcode-style pill labels over the blocks for headings, MARK
// comments, and function/class declarations — fed from a full tree-sitter/regex outline parser
// (Packages/Syntax). CoreNG has no such parser wired to the minimap, so this is a lightweight,
// self-contained, regex-based detector covering the same three item kinds (heading, mark, symbol)
// language-tuned via the document's `Language.name`. Good enough to light up section markers and
// top-level declarations without pulling in the legacy engine.

struct MinimapOutlineItem {
    enum Kind { case heading, mark, symbol }
    let line: Int          // 0-based line index
    let title: String
    let kind: Kind
    var isBold: Bool { kind == .mark }
}

enum MinimapOutlineDetector {

    /// Scans `lines` for heading/MARK/symbol markers. `languageName` selects the symbol regex
    /// set (`Language.all`'s display name, e.g. "Swift"/"Python"); pass nil for unknown content.
    static func items(in lines: [String], languageName: String?) -> [MinimapOutlineItem] {
        guard !lines.isEmpty else { return [] }
        var result: [MinimapOutlineItem] = []
        result.reserveCapacity(64)

        let symbolPatterns = symbolRegexes(for: languageName)

        for (i, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if let mark = markTitle(in: line) {
                result.append(MinimapOutlineItem(line: i, title: mark, kind: .mark))
                continue
            }
            if let heading = headingTitle(in: line) {
                result.append(MinimapOutlineItem(line: i, title: heading, kind: .heading))
                continue
            }
            for p in symbolPatterns {
                if let title = p.firstMatch(in: line) {
                    result.append(MinimapOutlineItem(line: i, title: title, kind: .symbol))
                    break
                }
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

    // MARK: - Headings (`# Title`, `## Title` — markdown convention, honoured in any file)

    private static func headingTitle(in line: String) -> String? {
        guard line.hasPrefix("#"), !line.hasPrefix("#!") else { return nil }   // exclude shebangs
        var rest = Substring(line)
        var level = 0
        while rest.first == "#" { rest.removeFirst(); level += 1 }
        guard level <= 6, rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    // MARK: - Symbol declarations (function / class / struct / …), language-tuned

    private struct SymbolPattern {
        let regex: NSRegularExpression
        func firstMatch(in line: String) -> String? {
            let ns = line as NSString
            guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges > 1 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }

    private static func pattern(_ p: String, caseInsensitive: Bool = false) -> SymbolPattern? {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        return (try? NSRegularExpression(pattern: p, options: opts)).map(SymbolPattern.init)
    }

    private static func symbolRegexes(for languageName: String?) -> [SymbolPattern] {
        switch languageName {
        case "Swift":
            return [
                pattern(#"^\s*(?:(?:public|private|internal|fileprivate|open|final|static)\s+)*func\s+(\w+)"#),
                pattern(#"^\s*(?:(?:public|private|internal|fileprivate|open|final)\s+)*(?:class|struct|enum|protocol|extension)\s+(\w+)"#),
            ].compactMap { $0 }
        case "Python":
            return [
                pattern(#"^\s*def\s+(\w+)"#),
                pattern(#"^\s*class\s+(\w+)"#),
            ].compactMap { $0 }
        case "JavaScript", "TypeScript":
            return [
                pattern(#"^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?function\s*\*?\s+(\w+)"#),
                pattern(#"^\s*(?:export\s+)?(?:default\s+)?class\s+(\w+)"#),
                pattern(#"^\s*(?:export\s+)?(?:const|let)\s+(\w+)\s*=\s*(?:async\s*)?\("#),
            ].compactMap { $0 }
        case "Go":
            return [
                pattern(#"^\s*func\s+(?:\([^)]*\)\s*)?(\w+)"#),
                pattern(#"^\s*type\s+(\w+)\s+struct"#),
            ].compactMap { $0 }
        case "Rust":
            return [
                pattern(#"^\s*(?:pub\s+)?fn\s+(\w+)"#),
                pattern(#"^\s*(?:pub\s+)?(?:struct|enum|trait|impl)\s+(\w+)"#),
            ].compactMap { $0 }
        case "Java", "Kotlin", "C#":
            return [
                pattern(#"^\s*(?:public|private|protected|internal|static|final|abstract|open|sealed|data)\s+.*?\b(?:class|interface|object)\s+(\w+)"#),
                pattern(#"^\s*(?:class|interface|object)\s+(\w+)"#),
                pattern(#"^\s*fun\s+(\w+)"#),   // Kotlin functions
            ].compactMap { $0 }
        case "PHP":
            return [
                pattern(#"^\s*(?:public|private|protected|static\s+)*function\s+(\w+)"#),
                pattern(#"^\s*(?:abstract\s+|final\s+)?class\s+(\w+)"#),
            ].compactMap { $0 }
        case "Ruby":
            return [
                pattern(#"^\s*def\s+(\w+)"#),
                pattern(#"^\s*class\s+(\w+)"#),
                pattern(#"^\s*module\s+(\w+)"#),
            ].compactMap { $0 }
        case "Shell Script":
            return [
                pattern(#"^\s*function\s+(\w+)"#),
                pattern(#"^\s*(\w+)\s*\(\)\s*\{"#),
            ].compactMap { $0 }
        case "SQL":
            return [
                pattern(#"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?[`"]?(\w+)"#, caseInsensitive: true),
                pattern(#"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?(?:VIEW|PROCEDURE|FUNCTION|TRIGGER)\s+[`"]?(\w+)"#, caseInsensitive: true),
            ].compactMap { $0 }
        case "C", "C++", "Objective-C":
            return [
                pattern(#"^\s*@interface\s+(\w+)"#),
                pattern(#"^\s*@implementation\s+(\w+)"#),
            ].compactMap { $0 }
        default:
            return []
        }
    }
}
