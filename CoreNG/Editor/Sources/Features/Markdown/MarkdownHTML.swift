import Foundation
import HighlightKit

// MARK: - P33 Markdown Read Mode — renderer
//
// A small, self-contained Markdown → HTML converter + themed stylesheet. Deliberately NOT a
// spec-complete CommonMark engine — it covers what real READMEs and notes use (headings,
// paragraphs, emphasis, code spans, fenced code blocks, lists incl. tasks, blockquotes,
// tables, links, images, rules) and renders them with comfy, book-like typography:
// serif body, sans headings, generous measure and leading, theme-tinted chrome.

enum MarkdownHTML {

    // MARK: Font setup

    /// Reading typography, cycled by the secret ⇧⌘F shortcut while read mode is up.
    /// `mixed` is the editorial default (serif body, sans headings); `serif`/`sans` go all-in.
    enum FontSetup: String, CaseIterable {
        case mixed, serif, sans

        private static let serifStack = #"ui-serif, "New York", Georgia, serif"#
        private static let sansStack = #"-apple-system, ui-sans-serif, "Helvetica Neue", sans-serif"#

        var bodyStack: String { self == .sans ? Self.sansStack : Self.serifStack }
        var headingStack: String { self == .serif ? Self.serifStack : Self.sansStack }

        /// Shown in the HUD toast when cycling.
        var displayName: String {
            switch self {
            case .mixed: return "Serif · Sans Headings"
            case .serif: return "Serif · New York"
            case .sans:  return "Sans · San Francisco"
            }
        }

        var next: FontSetup {
            let all = Self.allCases
            return all[(all.firstIndex(of: self)! + 1) % all.count]
        }
    }

    // MARK: Palette

    /// CSS-ready colours derived from the active editor theme.
    struct Palette {
        let bg: String       // page background
        let fg: String       // body text
        let faint: String    // secondary text (blockquotes, captions)
        let accent: String   // links, borders, selection
        let codeBG: String   // code span / block panel
        let border: String   // hairlines
        let isDark: Bool
    }

    /// `daylight` follows the app-appearance toggle (the circle.lefthalf.filled toolbar button):
    /// dark appearance → page derived from the editor theme; light appearance → warm paper page
    /// that keeps the theme's accent (darkened a touch for contrast on white).
    static func palette(from theme: Theme, daylight: Bool) -> Palette {
        func hex(_ c: ThemeColor) -> String {
            String(format: "#%02X%02X%02X",
                   Int((max(0, min(1, c.r))) * 255),
                   Int((max(0, min(1, c.g))) * 255),
                   Int((max(0, min(1, c.b))) * 255))
        }
        func shift(_ c: ThemeColor, by d: Double) -> ThemeColor {
            ThemeColor(r: max(0, min(1, c.r + d)),
                       g: max(0, min(1, c.g + d)),
                       b: max(0, min(1, c.b + d)), a: 1)
        }

        let accent = theme.accent ?? theme.caretColor

        if daylight {
            let paper = ThemeColor(r: 0.98, g: 0.975, b: 0.96, a: 1)   // warm paper white
            return Palette(
                bg: hex(paper),
                fg: "#1D1D1F",
                faint: "#6E6E73",
                accent: hex(shift(accent, by: -0.18)),   // neon accents need darkening on paper
                codeBG: hex(shift(paper, by: -0.045)),
                border: "rgba(0,0,0,0.10)",
                isDark: false
            )
        }

        let bg = theme.background ?? ThemeColor(r: 0.11, g: 0.11, b: 0.12, a: 1)
        let isDark = (bg.r + bg.g + bg.b) / 3 < 0.5
        return Palette(
            bg: hex(bg),
            fg: isDark ? "#E9E9EC" : "#1D1D1F",
            faint: isDark ? "#9A9AA2" : "#6E6E73",
            accent: hex(accent),
            codeBG: hex(shift(bg, by: isDark ? 0.055 : -0.045)),
            border: isDark ? "rgba(255,255,255,0.10)" : "rgba(0,0,0,0.10)",
            isDark: isDark
        )
    }

    // MARK: Page

    /// Full HTML document: themed stylesheet + rendered body. `title` feeds <title> only.
    static func page(markdown: String, palette p: Palette, title: String,
                     fonts: FontSetup = .mixed) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(escape(title))</title>
        <style>\(stylesheet(p, fonts: fonts))</style>
        </head>
        <body>
        <main>
        \(body(markdown))
        </main>
        </body>
        </html>
        """
    }

    private static func stylesheet(_ p: Palette, fonts: FontSetup) -> String {
        """
        :root { color-scheme: \(p.isDark ? "dark" : "light"); }
        * { box-sizing: border-box; }
        html { background: \(p.bg); }
        body {
            margin: 0; background: \(p.bg); color: \(p.fg);
            font: 17px/1.75 \(fonts.bodyStack);
            -webkit-font-smoothing: antialiased;
            text-rendering: optimizeLegibility;
        }
        ::selection { background: color-mix(in srgb, \(p.accent) 32%, transparent); }
        main {
            max-width: 44rem; margin: 0 auto; padding: 56px 40px 120px;
            animation: reveal 0.38s cubic-bezier(0.2, 0.7, 0.3, 1);
        }
        @keyframes reveal { from { opacity: 0; transform: translateY(10px); } }
        @media (prefers-reduced-motion: reduce) { main { animation: none; } }

        h1, h2, h3, h4, h5, h6 {
            font-family: \(fonts.headingStack);
            font-weight: 700; letter-spacing: -0.02em; line-height: 1.25;
            margin: 2.2em 0 0.6em;
        }
        h1 { font-size: 2.05em; margin-top: 0.4em; padding-bottom: 0.35em;
             border-bottom: 1px solid \(p.border); }
        h2 { font-size: 1.55em; padding-bottom: 0.25em; border-bottom: 1px solid \(p.border); }
        h3 { font-size: 1.25em; }
        h4 { font-size: 1.05em; }
        h5, h6 { font-size: 0.95em; color: \(p.faint); text-transform: uppercase;
                 letter-spacing: 0.04em; }

        p { margin: 0 0 1.15em; }
        a { color: \(p.accent); text-decoration: none;
            border-bottom: 1px solid color-mix(in srgb, \(p.accent) 35%, transparent);
            transition: border-color 0.15s ease, color 0.15s ease; }
        a:hover { border-bottom-color: \(p.accent); }
        strong { font-weight: 700; }
        del { color: \(p.faint); }

        code {
            font: 0.82em ui-monospace, "SF Mono", Menlo, monospace;
            background: \(p.codeBG); border: 1px solid \(p.border);
            border-radius: 5px; padding: 0.12em 0.38em;
        }
        pre {
            background: \(p.codeBG); border: 1px solid \(p.border);
            border-radius: 10px; padding: 14px 18px; overflow-x: auto;
            margin: 0 0 1.3em; line-height: 1.55;
        }
        pre code { background: none; border: none; padding: 0; font-size: 0.82em; }

        blockquote {
            margin: 0 0 1.15em; padding: 0.1em 0 0.1em 1.1em;
            border-left: 3px solid color-mix(in srgb, \(p.accent) 60%, transparent);
            color: \(p.faint);
        }
        blockquote > :last-child { margin-bottom: 0; }

        ul, ol { margin: 0 0 1.15em; padding-left: 1.6em; }
        li { margin: 0.25em 0; }
        li > ul, li > ol { margin-bottom: 0; }
        li.task { list-style: none; margin-left: -1.35em; }
        li.task input { accent-color: \(p.accent); margin-right: 0.55em;
                        transform: translateY(1px); }

        table {
            border-collapse: collapse; margin: 0 0 1.3em; width: 100%;
            font-size: 0.92em;
        }
        th, td { border: 1px solid \(p.border); padding: 7px 12px; text-align: left; }
        th { font-family: \(fonts.headingStack); font-weight: 600;
             background: \(p.codeBG); }
        tbody tr { transition: background 0.12s ease; }
        tbody tr:hover { background: color-mix(in srgb, \(p.accent) 6%, transparent); }

        img { max-width: 100%; border-radius: 8px;
              box-shadow: 0 4px 18px rgba(0,0,0,\(p.isDark ? "0.45" : "0.12")); }

        hr { border: none; height: 1px; margin: 2.4em auto; width: 100%;
             background: linear-gradient(to right, transparent, \(p.border) 20%,
                                         \(p.border) 80%, transparent); }
        """
    }

    // MARK: Block parser

    static func body(_ markdown: String) -> String {
        var out = ""
        let lines = markdown.components(separatedBy: "\n")
        var i = 0
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            out += "<p>\(inline(paragraph.joined(separator: "\n")))</p>\n"
            paragraph = []
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block: ``` or ~~~ … matching close fence.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(trimmed.prefix(3))
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count,
                      !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                i += 1  // skip the closing fence (or run past EOF on unterminated block)
                let cls = lang.isEmpty ? "" : " class=\"language-\(escape(lang))\""
                out += "<pre><code\(cls)>\(escape(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }

            // Blank line — paragraph break.
            if trimmed.isEmpty { flushParagraph(); i += 1; continue }

            // Heading.
            if let m = headingLevel(trimmed) {
                flushParagraph()
                out += "<h\(m.level)>\(inline(m.text))</h\(m.level)>\n"
                i += 1; continue
            }

            // Horizontal rule.
            if isRule(trimmed) { flushParagraph(); out += "<hr>\n"; i += 1; continue }

            // Blockquote: collect the run, strip one `> ` level, recurse.
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoted: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var inner = String(t.dropFirst())
                    if inner.hasPrefix(" ") { inner.removeFirst() }
                    quoted.append(inner); i += 1
                }
                out += "<blockquote>\n\(body(quoted.joined(separator: "\n")))</blockquote>\n"
                continue
            }

            // Table: a `|` row followed by a `---|---` separator row.
            if trimmed.contains("|"), i + 1 < lines.count,
               isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                flushParagraph()
                let header = tableCells(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty, t.contains("|") else { break }
                    rows.append(tableCells(t)); i += 1
                }
                out += "<table>\n<thead><tr>"
                out += header.map { "<th>\(inline($0))</th>" }.joined()
                out += "</tr></thead>\n<tbody>\n"
                for row in rows {
                    out += "<tr>"
                    for c in 0..<header.count {
                        out += "<td>\(c < row.count ? inline(row[c]) : "")</td>"
                    }
                    out += "</tr>\n"
                }
                out += "</tbody>\n</table>\n"
                continue
            }

            // List: run of `-`/`*`/`+` or `1.` items, nested by 2-space indentation.
            if listMarker(line) != nil {
                flushParagraph()
                var items: [(indent: Int, ordered: Bool, text: String)] = []
                while i < lines.count, let m = listMarker(lines[i]) {
                    items.append(m); i += 1
                    // A following deeper-indented plain line continues the item (lazy wrap).
                    while i < lines.count, listMarker(lines[i]) == nil,
                          !lines[i].trimmingCharacters(in: .whitespaces).isEmpty,
                          leadingSpaces(lines[i]) > m.indent {
                        items[items.count - 1].text += "\n" +
                            lines[i].trimmingCharacters(in: .whitespaces)
                        i += 1
                    }
                }
                out += renderList(items[...], level: items.first?.indent ?? 0)
                continue
            }

            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return out
    }

    // MARK: Block helpers

    private static func headingLevel(_ s: String) -> (level: Int, text: String)? {
        guard s.hasPrefix("#") else { return nil }
        let hashes = s.prefix(while: { $0 == "#" }).count
        guard hashes <= 6 else { return nil }
        let rest = s.dropFirst(hashes)
        guard rest.first == " " || rest.isEmpty else { return nil }
        return (hashes, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ s: String) -> Bool {
        let set = Set(s.replacingOccurrences(of: " ", with: ""))
        guard set.count == 1, let c = set.first, "-*_".contains(c) else { return false }
        return s.replacingOccurrences(of: " ", with: "").count >= 3
    }

    private static func isTableSeparator(_ s: String) -> Bool {
        guard s.contains("-") else { return false }
        return s.allSatisfy { "-|: ".contains($0) }
    }

    private static func tableCells(_ s: String) -> [String] {
        var t = s
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func leadingSpaces(_ s: String) -> Int {
        s.prefix(while: { $0 == " " }).count
    }

    /// `- x`, `* x`, `+ x`, `1. x` (with leading indentation) → (indent, ordered, text).
    private static func listMarker(_ line: String) -> (indent: Int, ordered: Bool, text: String)? {
        let indent = leadingSpaces(line)
        let rest = line.drop(while: { $0 == " " })
        if let f = rest.first, "-*+".contains(f), rest.dropFirst().first == " " {
            return (indent, false, String(rest.dropFirst(2)))
        }
        let digits = rest.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 3 {
            let after = rest.dropFirst(digits.count)
            if after.hasPrefix(". ") { return (indent, true, String(after.dropFirst(2))) }
        }
        return nil
    }

    /// Render a flat marker list into nested <ul>/<ol> by indentation (2-space steps).
    private static func renderList(
        _ items: ArraySlice<(indent: Int, ordered: Bool, text: String)>, level: Int
    ) -> String {
        guard let first = items.first else { return "" }
        let tag = first.ordered ? "ol" : "ul"
        var out = "<\(tag)>\n"
        var idx = items.startIndex
        while idx < items.endIndex {
            let item = items[idx]
            if item.indent > level {
                // Deeper run → nest under the previous <li>.
                var end = idx
                while end < items.endIndex, items[end].indent > level { end += 1 }
                out.removeLast("</li>\n".count)
                out += "\n" + renderList(items[idx..<end], level: item.indent) + "</li>\n"
                idx = end
                continue
            }
            // Task list: `[ ]` / `[x]` prefix → styled checkbox.
            var text = item.text, liClass = "", box = ""
            if text.hasPrefix("[ ] ") || text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                let checked = text.lowercased().hasPrefix("[x]")
                box = "<input type=\"checkbox\" disabled\(checked ? " checked" : "")>"
                liClass = " class=\"task\""
                text = String(text.dropFirst(4))
            }
            out += "<li\(liClass)>\(box)\(inline(text))</li>\n"
            idx += 1
        }
        out += "</\(tag)>\n"
        return out
    }

    // MARK: Inline

    /// Inline formatting. Code spans are extracted FIRST so their content is never restyled.
    static func inline(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let tick = rest.firstIndex(of: "`") {
            let before = rest[..<tick]
            let afterTick = rest[rest.index(after: tick)...]
            if let close = afterTick.firstIndex(of: "`") {
                out += styled(String(before))
                out += "<code>\(escape(String(afterTick[..<close])))</code>"
                rest = afterTick[afterTick.index(after: close)...]
            } else {
                out += styled(String(rest)); rest = Substring("")
            }
        }
        out += styled(String(rest))
        return out
    }

    /// Emphasis + links on already-code-free text (escapes HTML first).
    private static func styled(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var s = escape(text)
        func sub(_ pattern: String, _ template: String) {
            s = (try? NSRegularExpression(pattern: pattern))
                .map { $0.stringByReplacingMatches(
                    in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template) } ?? s
        }
        // Images before links (same bracket syntax).
        sub(#"!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)"#,
            "<img src=\"$2\" alt=\"$1\">")
        sub(#"\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)"#,
            "<a href=\"$2\">$1</a>")
        sub(#"&lt;(https?://[^\s&]+)&gt;"#, "<a href=\"$1\">$1</a>")
        sub(#"\*\*([^*]+)\*\*"#, "<strong>$1</strong>")
        sub(#"__([^_]+)__"#, "<strong>$1</strong>")
        sub(#"(?<![*\w])\*([^*\n]+)\*(?![*\w])"#, "<em>$1</em>")
        sub(#"(?<![_\w])_([^_\n]+)_(?![_\w])"#, "<em>$1</em>")
        sub(#"~~([^~]+)~~"#, "<del>$1</del>")
        return s
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
