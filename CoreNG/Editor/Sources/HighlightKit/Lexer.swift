// MARK: — Tree-sitter seam
//
// `Highlighter` is the primary extension point for swapping in a grammar-based
// backend. A future `TreeSitterHighlighter: Highlighter` can be dropped in and
// passed to `HighlightEngine.init` without any changes to HighlightEngine,
// HighlightController, or the public API. The tree-sitter backend would:
//
//   1. Wrap `SwiftTreeSitter` (or the C API) so `tokenize(_:)` performs a full
//      parse and maps capture names via `token(forCaptureName:)`.
//   2. Implement `tokenizeRange(_:range:)` by calling `tree.edit(…)` + incremental
//      `parser.parse(…)`, then walk only the changed nodes.
//
// Everything above the `Highlighter` protocol remains unchanged.

/// Protocol that every language back-end must conform to.
/// Operate on raw UTF-8 bytes for maximum speed.
public protocol Highlighter: Sendable {
    /// Full tokenisation of the entire byte buffer.
    func tokenize(_ bytes: [UInt8]) -> [HighlightSpan]

    /// Incremental tokenisation: only bytes in `range` have changed.
    /// Implementations should still return spans that are correct within
    /// the requested range (caller merges with the existing cache).
    func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan]
}

// MARK: — Shared utilities

/// Map a capture name from a tree-sitter grammar to a HighlightToken.
/// Kept here so tests can exercise the seam without a live grammar.
public func token(forCaptureName name: String) -> HighlightToken {
    switch name {
    case "keyword", "keyword.control", "keyword.declaration", "keyword.operator",
         "keyword.other", "keyword.import":
        return .keyword
    case "string", "string.quoted", "string.quoted.double", "string.template",
         "string.special.key":
        return .string
    case "comment", "comment.line", "comment.block":
        return .comment
    case "number", "constant.numeric":
        return .number
    case "type", "entity.name.type", "support.type":
        return .type
    case "function", "entity.name.function", "support.function":
        return .function
    case "variable", "variable.other":
        return .variable
    case "operator", "keyword.operator":
        return .operator
    case "punctuation", "punctuation.bracket", "punctuation.delimiter":
        return .punctuation
    case "constant", "constant.language", "constant.other":
        return .constant
    default:
        return .other
    }
}

// MARK: — Non-overlapping span resolution

/// Sort `spans` by `range.lowerBound` and remove overlaps.
/// When two spans overlap the later (higher startByte) one wins.
func resolveSpans(_ spans: [HighlightSpan]) -> [HighlightSpan] {
    guard !spans.isEmpty else { return [] }
    let sorted = spans.sorted { $0.range.lowerBound < $1.range.lowerBound }
    var result: [HighlightSpan] = []
    result.reserveCapacity(sorted.count)
    for span in sorted {
        if let last = result.last, last.range.upperBound > span.range.lowerBound {
            // Overlap: keep the later span (prefer span over last).
            // Trim the previous span if needed.
            if span.range.lowerBound > last.range.lowerBound {
                let trimmed = HighlightSpan(range: last.range.lowerBound ..< span.range.lowerBound, token: last.token)
                result[result.count - 1] = trimmed
            } else {
                result.removeLast()
            }
        }
        result.append(span)
    }
    return result
}

// MARK: — Byte helpers

private let newline: UInt8 = 0x0A  // '\n'
private let cr:      UInt8 = 0x0D  // '\r'
private let space:   UInt8 = 0x20
private let tab:     UInt8 = 0x09
private let dquote:  UInt8 = 0x22  // '"'
private let squote:  UInt8 = 0x27  // '\''
private let bslash:  UInt8 = 0x5C  // '\\'
private let fslash:  UInt8 = 0x2F  // '/'
private let star:    UInt8 = 0x2A  // '*'
private let hash:    UInt8 = 0x23  // '#'
private let lpar:    UInt8 = 0x28  // '('
private let rpar:    UInt8 = 0x29  // ')'

@inline(__always)
private func isAlpha(_ b: UInt8) -> Bool {
    (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F // A-Z, a-z, _
}

@inline(__always)
private func isAlphaNum(_ b: UInt8) -> Bool {
    isAlpha(b) || (b >= 0x30 && b <= 0x39)
}

@inline(__always)
private func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

@inline(__always)
private func isHexDigit(_ b: UInt8) -> Bool {
    isDigit(b) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
}

@inline(__always)
private func isUpper(_ b: UInt8) -> Bool { b >= 0x41 && b <= 0x5A }

@inline(__always)
private func isWhitespace(_ b: UInt8) -> Bool {
    b == space || b == tab || b == newline || b == cr
}

// MARK: — SwiftLexer

public struct SwiftLexer: Highlighter {

    private static let keywords: Set<String> = [
        "let", "var", "func", "class", "struct", "enum", "protocol", "extension",
        "import", "return", "if", "else", "guard", "for", "while", "switch", "case",
        "default", "break", "continue", "throw", "throws", "try", "catch",
        "async", "await", "actor", "where", "in", "is", "as", "nil", "true", "false",
        "self", "super", "init", "deinit", "get", "set", "willSet", "didSet",
        "static", "final", "override", "open", "public", "internal", "private",
        "fileprivate", "mutating", "nonmutating", "lazy", "weak", "unowned",
        "some", "any", "typealias", "associatedtype", "subscript", "inout", "indirect",
        "repeat", "defer", "fallthrough", "Type", "Protocol",
    ]

    public init() {}

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] {
        lex(bytes, range: 0 ..< bytes.count)
    }

    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        // Expand to line boundaries and look back for open multi-line contexts.
        let expanded = expandRange(range, in: bytes)
        return lex(bytes, range: expanded)
    }

    private func lex(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(range.count / 8)
        var i = range.lowerBound
        let end = range.upperBound

        while i < end {
            let b = bytes[i]

            // Skip whitespace quickly
            if isWhitespace(b) { i &+= 1; continue }

            // Line comment
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == fslash {
                let start = i
                while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // Block comment (supports nesting for Swift)
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == star {
                let start = i
                i &+= 2
                var depth = 1
                while i < end && depth > 0 {
                    if i &+ 1 < end && bytes[i] == fslash && bytes[i &+ 1] == star {
                        depth &+= 1; i &+= 2
                    } else if i &+ 1 < end && bytes[i] == star && bytes[i &+ 1] == fslash {
                        depth &-= 1; i &+= 2
                    } else {
                        i &+= 1
                    }
                }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // Multi-line string literal """
            if b == dquote && i &+ 2 < end && bytes[i &+ 1] == dquote && bytes[i &+ 2] == dquote {
                let start = i
                i &+= 3
                while i &+ 2 < end {
                    if bytes[i] == dquote && bytes[i &+ 1] == dquote && bytes[i &+ 2] == dquote {
                        i &+= 3; break
                    }
                    if bytes[i] == bslash { i &+= 1 }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Regular string literal "
            if b == dquote {
                let start = i
                i &+= 1
                while i < end {
                    let c = bytes[i]
                    if c == bslash && i &+ 1 < end { i &+= 2; continue }
                    if c == dquote { i &+= 1; break }
                    if c == newline { break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Number literal (integer or float, including hex/octal/binary)
            if isDigit(b) || (b == 0x2E && i &+ 1 < end && isDigit(bytes[i &+ 1])) {
                let start = i
                // hex 0x…
                if b == 0x30 && i &+ 1 < end && (bytes[i &+ 1] == 0x78 || bytes[i &+ 1] == 0x58) {
                    i &+= 2
                    while i < end && (isHexDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                } else if b == 0x30 && i &+ 1 < end && (bytes[i &+ 1] == 0x62 || bytes[i &+ 1] == 0x42) {
                    // binary 0b…
                    i &+= 2
                    while i < end && (bytes[i] == 0x30 || bytes[i] == 0x31 || bytes[i] == 0x5F) { i &+= 1 }
                } else if b == 0x30 && i &+ 1 < end && (bytes[i &+ 1] == 0x6F || bytes[i &+ 1] == 0x4F) {
                    // octal 0o…
                    i &+= 2
                    while i < end && ((bytes[i] >= 0x30 && bytes[i] <= 0x37) || bytes[i] == 0x5F) { i &+= 1 }
                } else {
                    while i < end && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                    // decimal/float
                    if i < end && bytes[i] == 0x2E && i &+ 1 < end && isDigit(bytes[i &+ 1]) {
                        i &+= 1
                        while i < end && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                    }
                    // exponent
                    if i < end && (bytes[i] == 0x65 || bytes[i] == 0x45) {
                        i &+= 1
                        if i < end && (bytes[i] == 0x2B || bytes[i] == 0x2D) { i &+= 1 }
                        while i < end && isDigit(bytes[i]) { i &+= 1 }
                    }
                }
                spans.append(HighlightSpan(range: start ..< i, token: .number))
                continue
            }

            // Identifier / keyword / type / function
            if isAlpha(b) {
                let start = i
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                let word = String(bytes: bytes[start ..< i], encoding: .utf8) ?? ""

                if SwiftLexer.keywords.contains(word) {
                    spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                } else if isUpper(b) {
                    // Uppercase identifier → type name
                    spans.append(HighlightSpan(range: start ..< i, token: .type))
                } else {
                    // Check if this identifier is followed by ( → function call/decl
                    var j = i
                    while j < end && isWhitespace(bytes[j]) { j &+= 1 }
                    if j < end && bytes[j] == lpar {
                        spans.append(HighlightSpan(range: start ..< i, token: .function))
                    } else {
                        // plain variable
                        spans.append(HighlightSpan(range: start ..< i, token: .variable))
                    }
                }
                continue
            }

            // Operators: common single/double-character combos
            if isOperatorByte(b) {
                let start = i
                while i < end && isOperatorByte(bytes[i]) { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .operator))
                continue
            }

            // Punctuation
            if isPunctuationByte(b) {
                spans.append(HighlightSpan(range: i ..< i &+ 1, token: .punctuation))
                i &+= 1
                continue
            }

            // Anything else: skip
            i &+= 1
        }

        return resolveSpans(spans)
    }
}

@inline(__always)
private func isOperatorByte(_ b: UInt8) -> Bool {
    // Common Swift operators: + - * / % & | ^ ~ < > = ! ?  (not . or : which are punctuation)
    switch b {
    case 0x2B, 0x2D, 0x2A, 0x2F, 0x25,   // + - * / %
         0x26, 0x7C, 0x5E, 0x7E,          // & | ^ ~
         0x3C, 0x3E, 0x3D, 0x21, 0x3F,   // < > = ! ?
         0x40:                             // @
        return true
    default:
        return false
    }
}

@inline(__always)
private func isPunctuationByte(_ b: UInt8) -> Bool {
    switch b {
    case 0x28, 0x29,   // ( )
         0x7B, 0x7D,   // { }
         0x5B, 0x5D,   // [ ]
         0x2C, 0x3B,   // , ;
         0x2E, 0x3A:   // . :
        return true
    default:
        return false
    }
}

// MARK: — Range expansion helpers (shared by all lexers)

/// Expand `range` in `bytes` to full line boundaries, and look back up to 4 KB
/// for an unclosed `/*` block comment or `"""` multi-line string.
func expandRange(_ range: Range<Int>, in bytes: [UInt8]) -> Range<Int> {
    guard !bytes.isEmpty else { return 0 ..< 0 }
    let total = bytes.count

    // Walk back to start of line containing range.lowerBound
    var lo = range.lowerBound
    while lo > 0 && bytes[lo &- 1] != newline { lo &-= 1 }

    // Walk forward to end of line containing range.upperBound
    var hi = min(range.upperBound, total)
    while hi < total && bytes[hi] != newline { hi &+= 1 }
    if hi < total { hi &+= 1 } // include the newline itself

    // Lookbehind up to 4 KB for unclosed /* or """
    let lookback = max(0, lo &- 4096)
    var scan = lookback
    var lastOpenBlockComment = -1
    var lastOpenMLString = -1

    while scan < lo {
        if scan &+ 1 < lo && bytes[scan] == fslash && bytes[scan &+ 1] == star {
            lastOpenBlockComment = scan
            scan &+= 2
        } else if scan &+ 2 < lo && bytes[scan] == dquote && bytes[scan &+ 1] == dquote && bytes[scan &+ 2] == dquote {
            lastOpenMLString = scan
            scan &+= 3
        } else {
            scan &+= 1
        }
    }

    // If we found an unclosed context, start from there
    var contextStart = lo
    if lastOpenBlockComment >= 0 {
        contextStart = min(contextStart, lastOpenBlockComment)
    }
    if lastOpenMLString >= 0 {
        contextStart = min(contextStart, lastOpenMLString)
    }

    return contextStart ..< hi
}

// MARK: — JsonLexer

public struct JsonLexer: Highlighter {
    public init() {}

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] {
        lex(bytes, range: 0 ..< bytes.count)
    }

    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        let expanded = expandRange(range, in: bytes)
        return lex(bytes, range: expanded)
    }

    private func lex(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(range.count / 6)
        var i = range.lowerBound
        let end = range.upperBound

        while i < end {
            let b = bytes[i]

            if isWhitespace(b) { i &+= 1; continue }

            // String
            if b == dquote {
                let start = i
                i &+= 1
                while i < end {
                    let c = bytes[i]
                    if c == bslash && i &+ 1 < end { i &+= 2; continue }
                    if c == dquote { i &+= 1; break }
                    if c == newline { break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Number (including negative)
            if isDigit(b) || (b == 0x2D && i &+ 1 < end && isDigit(bytes[i &+ 1])) {
                let start = i
                if b == 0x2D { i &+= 1 }
                while i < end && isDigit(bytes[i]) { i &+= 1 }
                if i < end && bytes[i] == 0x2E {
                    i &+= 1
                    while i < end && isDigit(bytes[i]) { i &+= 1 }
                }
                if i < end && (bytes[i] == 0x65 || bytes[i] == 0x45) {
                    i &+= 1
                    if i < end && (bytes[i] == 0x2B || bytes[i] == 0x2D) { i &+= 1 }
                    while i < end && isDigit(bytes[i]) { i &+= 1 }
                }
                spans.append(HighlightSpan(range: start ..< i, token: .number))
                continue
            }

            // Keywords: true, false, null
            if isAlpha(b) {
                let start = i
                while i < end && isAlpha(bytes[i]) { i &+= 1 }
                let word = String(bytes: bytes[start ..< i], encoding: .utf8) ?? ""
                switch word {
                case "true", "false", "null":
                    spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                default:
                    spans.append(HighlightSpan(range: start ..< i, token: .other))
                }
                continue
            }

            // Punctuation: { } [ ] : ,
            switch b {
            case 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C:
                spans.append(HighlightSpan(range: i ..< i &+ 1, token: .punctuation))
            default:
                break
            }
            i &+= 1
        }

        return resolveSpans(spans)
    }
}

// MARK: — CLexer (C / C++ / Objective-C)

public struct CLexer: Highlighter {

    private static let cKeywords: Set<String> = [
        // C
        "auto", "break", "case", "char", "const", "continue", "default", "do",
        "double", "else", "enum", "extern", "float", "for", "goto", "if", "inline",
        "int", "long", "register", "restrict", "return", "short", "signed", "sizeof",
        "static", "struct", "switch", "typedef", "union", "unsigned", "void",
        "volatile", "while",
        // C++
        "alignas", "alignof", "and", "and_eq", "asm", "bitand", "bitor", "bool",
        "catch", "class", "compl", "concept", "consteval", "constexpr", "constinit",
        "co_await", "co_return", "co_yield", "decltype", "delete", "dynamic_cast",
        "explicit", "export", "false", "final", "friend", "mutable", "namespace",
        "new", "noexcept", "not", "not_eq", "nullptr", "operator", "or", "or_eq",
        "override", "private", "protected", "public", "reinterpret_cast", "requires",
        "static_assert", "static_cast", "template", "this", "thread_local", "throw",
        "true", "try", "typeid", "typename", "using", "virtual", "wchar_t",
        "xor", "xor_eq",
        // Objective-C
        "self", "super", "nil", "YES", "NO", "id", "Class", "SEL", "IMP",
        "@interface", "@implementation", "@end", "@protocol", "@property",
        "@synthesize", "@dynamic", "@selector", "@encode", "@autoreleasepool",
        "@try", "@catch", "@finally", "@throw",
    ]

    /// The keyword set this instance recognises. Defaults to C/C++/Objective-C; the
    /// factory injects a language-specific set for the other curly-brace languages
    /// (JavaScript, TypeScript, Go, Rust, Java, Kotlin, C#, PHP, Scala, Dart) so each
    /// colours its own keywords instead of borrowing C's.
    let keywords: Set<String>

    public init() { self.keywords = CLexer.cKeywords }
    /// Same fast C-family scanner (strings, `//` and `/* */` comments, char literals,
    /// numbers, TitleCase→type / `name(`→function heuristics) but with a caller-supplied
    /// keyword set — how the brace-family languages get accurate keyword colouring.
    init(keywords: Set<String>) { self.keywords = keywords }

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] {
        lex(bytes, range: 0 ..< bytes.count)
    }

    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        let expanded = expandRange(range, in: bytes)
        return lex(bytes, range: expanded)
    }

    private func lex(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(range.count / 7)
        var i = range.lowerBound
        let end = range.upperBound

        while i < end {
            let b = bytes[i]

            if isWhitespace(b) { i &+= 1; continue }

            // Preprocessor directives: # at start of line
            if b == hash {
                let start = i
                while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                continue
            }

            // Line comment //
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == fslash {
                let start = i
                while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // Block comment /* */
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == star {
                let start = i
                i &+= 2
                while i &+ 1 < end {
                    if bytes[i] == star && bytes[i &+ 1] == fslash { i &+= 2; break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // String literal "
            if b == dquote {
                let start = i
                i &+= 1
                while i < end {
                    let c = bytes[i]
                    if c == bslash && i &+ 1 < end { i &+= 2; continue }
                    if c == dquote { i &+= 1; break }
                    if c == newline { break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Char literal '
            if b == squote {
                let start = i
                i &+= 1
                while i < end {
                    let c = bytes[i]
                    if c == bslash && i &+ 1 < end { i &+= 2; continue }
                    if c == squote { i &+= 1; break }
                    if c == newline { break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Numbers
            if isDigit(b) || (b == 0x2E && i &+ 1 < end && isDigit(bytes[i &+ 1])) {
                let start = i
                if b == 0x30 && i &+ 1 < end && (bytes[i &+ 1] == 0x78 || bytes[i &+ 1] == 0x58) {
                    i &+= 2
                    while i < end && isHexDigit(bytes[i]) { i &+= 1 }
                } else {
                    while i < end && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                    if i < end && bytes[i] == 0x2E {
                        i &+= 1
                        while i < end && isDigit(bytes[i]) { i &+= 1 }
                    }
                    if i < end && (bytes[i] == 0x65 || bytes[i] == 0x45) {
                        i &+= 1
                        if i < end && (bytes[i] == 0x2B || bytes[i] == 0x2D) { i &+= 1 }
                        while i < end && isDigit(bytes[i]) { i &+= 1 }
                    }
                    // Suffixes: u, l, ul, ull, f, etc.
                    while i < end && (bytes[i] == 0x75 || bytes[i] == 0x55 ||
                                      bytes[i] == 0x6C || bytes[i] == 0x4C ||
                                      bytes[i] == 0x66 || bytes[i] == 0x46) { i &+= 1 }
                }
                spans.append(HighlightSpan(range: start ..< i, token: .number))
                continue
            }

            // Objective-C @keyword
            if b == 0x40 && i &+ 1 < end && isAlpha(bytes[i &+ 1]) {
                let start = i
                i &+= 1
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                continue
            }

            // Identifier / keyword / type / function
            if isAlpha(b) {
                let start = i
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                let word = String(bytes: bytes[start ..< i], encoding: .utf8) ?? ""
                if keywords.contains(word) {
                    spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                } else if isUpper(b) {
                    spans.append(HighlightSpan(range: start ..< i, token: .type))
                } else {
                    var j = i
                    while j < end && isWhitespace(bytes[j]) { j &+= 1 }
                    if j < end && bytes[j] == lpar {
                        spans.append(HighlightSpan(range: start ..< i, token: .function))
                    } else {
                        spans.append(HighlightSpan(range: start ..< i, token: .variable))
                    }
                }
                continue
            }

            i &+= 1
        }

        return resolveSpans(spans)
    }
}

// MARK: — PythonLexer

/// Python highlighter: `#` line comments, `'…'`/`"…"` and triple-quoted strings
/// (with `f`/`r`/`b`/`u` prefixes), numbers, keywords, `@decorators`, and the
/// `def`→function / TitleCase→type heuristics.
public struct PythonLexer: Highlighter {

    private static let keywords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break",
        "class", "continue", "def", "del", "elif", "else", "except", "finally",
        "for", "from", "global", "if", "import", "in", "is", "lambda", "nonlocal",
        "not", "or", "pass", "raise", "return", "try", "while", "with", "yield",
        "match", "case", "self", "cls",
    ]

    private static let stringPrefixes: Set<UInt8> = [
        0x66, 0x46, 0x72, 0x52, 0x62, 0x42, 0x75, 0x55, // f F r R b B u U
    ]

    public init() {}

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] {
        lex(bytes, range: 0 ..< bytes.count)
    }

    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        // Triple-quoted strings span lines, so always lex the whole buffer for correctness.
        lex(bytes, range: 0 ..< bytes.count)
    }

    private func lex(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(range.count / 7)
        var i = range.lowerBound
        let end = range.upperBound

        while i < end {
            let b = bytes[i]

            if isWhitespace(b) { i &+= 1; continue }

            // Line comment  #…
            if b == hash {
                let start = i
                while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // String, optionally with an f/r/b/u prefix (or two, e.g. rb"").
            if b == dquote || b == squote { i = lexString(bytes, from: i, end: end, into: &spans); continue }
            if PythonLexer.stringPrefixes.contains(b) {
                var p = i &+ 1
                if p < end && PythonLexer.stringPrefixes.contains(bytes[p]) { p &+= 1 }
                if p < end && (bytes[p] == dquote || bytes[p] == squote) {
                    i = lexString(bytes, from: i, end: end, into: &spans, prefixLen: p - i)
                    continue
                }
            }

            // Decorator  @name
            if b == 0x40 && i &+ 1 < end && isAlpha(bytes[i &+ 1]) {
                let start = i
                i &+= 1
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .function))
                continue
            }

            // Numbers
            if isDigit(b) || (b == 0x2E && i &+ 1 < end && isDigit(bytes[i &+ 1])) {
                let start = i
                if b == 0x30 && i &+ 1 < end && (bytes[i &+ 1] == 0x78 || bytes[i &+ 1] == 0x58) {
                    i &+= 2
                    while i < end && (isHexDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                } else {
                    while i < end && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                    if i < end && bytes[i] == 0x2E {
                        i &+= 1
                        while i < end && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i &+= 1 }
                    }
                    if i < end && (bytes[i] == 0x65 || bytes[i] == 0x45) {
                        i &+= 1
                        if i < end && (bytes[i] == 0x2B || bytes[i] == 0x2D) { i &+= 1 }
                        while i < end && isDigit(bytes[i]) { i &+= 1 }
                    }
                }
                spans.append(HighlightSpan(range: start ..< i, token: .number))
                continue
            }

            // Identifier / keyword / type / function
            if isAlpha(b) {
                let start = i
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                let word = String(bytes: bytes[start ..< i], encoding: .utf8) ?? ""
                if PythonLexer.keywords.contains(word) {
                    spans.append(HighlightSpan(range: start ..< i, token: .keyword))
                } else if isUpper(b) {
                    spans.append(HighlightSpan(range: start ..< i, token: .type))
                } else {
                    var j = i
                    while j < end && isWhitespace(bytes[j]) { j &+= 1 }
                    if j < end && bytes[j] == lpar {
                        spans.append(HighlightSpan(range: start ..< i, token: .function))
                    } else {
                        spans.append(HighlightSpan(range: start ..< i, token: .variable))
                    }
                }
                continue
            }

            i &+= 1
        }

        return resolveSpans(spans)
    }

    /// Lex a (possibly triple-quoted, possibly prefixed) string starting at `from`.
    /// Returns the index just past the closing quote. `prefixLen` skips f/r/b/u letters.
    private func lexString(_ bytes: [UInt8], from: Int, end: Int,
                           into spans: inout [HighlightSpan], prefixLen: Int = 0) -> Int {
        let start = from
        var i = from &+ prefixLen
        let quote = bytes[i]
        // Triple-quoted?
        if i &+ 2 < end && bytes[i &+ 1] == quote && bytes[i &+ 2] == quote {
            i &+= 3
            while i < end {
                if bytes[i] == bslash && i &+ 1 < end { i &+= 2; continue }
                if bytes[i] == quote && i &+ 2 < end && bytes[i &+ 1] == quote && bytes[i &+ 2] == quote {
                    i &+= 3; break
                }
                if i &+ 2 >= end { i = end; break }
                i &+= 1
            }
            spans.append(HighlightSpan(range: start ..< i, token: .string))
            return i
        }
        // Single-line string
        i &+= 1
        while i < end {
            let c = bytes[i]
            if c == bslash && i &+ 1 < end { i &+= 2; continue }
            if c == quote { i &+= 1; break }
            if c == newline { break }
            i &+= 1
        }
        spans.append(HighlightSpan(range: start ..< i, token: .string))
        return i
    }
}

// MARK: — GenericLexer

/// Fallback lexer for unsupported languages. Recognises:
/// - Identifiers and numbers
/// - Double-quoted string literals (with backslash escapes, no newline)
/// - Line comments starting with `//` or `#`
public struct GenericLexer: Highlighter {
    public init() {}

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] {
        lex(bytes, range: 0 ..< bytes.count)
    }

    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        let expanded = expandRange(range, in: bytes)
        return lex(bytes, range: expanded)
    }

    private func lex(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] {
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(range.count / 8)
        var i = range.lowerBound
        let end = range.upperBound

        while i < end {
            let b = bytes[i]

            if isWhitespace(b) { i &+= 1; continue }

            // Line comment // or #
            if (b == fslash && i &+ 1 < end && bytes[i &+ 1] == fslash) || b == hash {
                let start = i
                while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // Block comment /* */
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == star {
                let start = i
                i &+= 2
                while i &+ 1 < end {
                    if bytes[i] == star && bytes[i &+ 1] == fslash { i &+= 2; break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .comment))
                continue
            }

            // String literal
            if b == dquote {
                let start = i
                i &+= 1
                while i < end {
                    let c = bytes[i]
                    if c == bslash && i &+ 1 < end { i &+= 2; continue }
                    if c == dquote { i &+= 1; break }
                    if c == newline { break }
                    i &+= 1
                }
                spans.append(HighlightSpan(range: start ..< i, token: .string))
                continue
            }

            // Number
            if isDigit(b) {
                let start = i
                while i < end && (isDigit(bytes[i]) || bytes[i] == 0x2E) { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .number))
                continue
            }

            // Identifier
            if isAlpha(b) {
                let start = i
                while i < end && isAlphaNum(bytes[i]) { i &+= 1 }
                spans.append(HighlightSpan(range: start ..< i, token: .variable))
                continue
            }

            i &+= 1
        }

        return resolveSpans(spans)
    }
}

// MARK: — Brace-family keyword sets

/// Language-specific keyword sets for the curly-brace family. These all share the fast
/// `CLexer` scanner (identical string/comment/number/heuristic rules) but each colours its
/// own keywords. Keyed by `Language.name` so `makeHighlighter` can select without new
/// `LanguageID` cases. Languages not listed here fall back to C's keyword set — still a
/// reasonable result for any `//`-comment, curly-brace language.
let braceKeywords: [String: Set<String>] = [
    "JavaScript": [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally", "for", "function",
        "if", "import", "in", "instanceof", "let", "new", "of", "return", "static", "super",
        "switch", "this", "throw", "try", "typeof", "var", "void", "while", "with", "yield",
        "null", "true", "false", "undefined", "NaN", "Infinity",
    ],
    "TypeScript": [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally", "for", "function",
        "if", "import", "in", "instanceof", "let", "new", "of", "return", "static", "super",
        "switch", "this", "throw", "try", "typeof", "var", "void", "while", "with", "yield",
        "null", "true", "false", "undefined",
        "interface", "type", "enum", "namespace", "declare", "abstract", "implements",
        "private", "public", "protected", "readonly", "as", "is", "keyof", "infer",
        "satisfies", "override", "any", "unknown", "never", "string", "number", "boolean",
    ],
    "Go": [
        "break", "case", "chan", "const", "continue", "default", "defer", "else",
        "fallthrough", "for", "func", "go", "goto", "if", "import", "interface", "map",
        "package", "range", "return", "select", "struct", "switch", "type", "var",
        "nil", "true", "false", "iota", "make", "new", "len", "cap", "append", "panic", "recover",
    ],
    "Rust": [
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
        "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod",
        "move", "mut", "pub", "ref", "return", "self", "Self", "static", "struct", "super",
        "trait", "true", "type", "unsafe", "use", "where", "while", "union", "unsafe",
    ],
    "Java": [
        "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class",
        "const", "continue", "default", "do", "double", "else", "enum", "extends", "final",
        "finally", "float", "for", "goto", "if", "implements", "import", "instanceof", "int",
        "interface", "long", "native", "new", "package", "private", "protected", "public",
        "return", "short", "static", "strictfp", "super", "switch", "synchronized", "this",
        "throw", "throws", "transient", "try", "void", "volatile", "while", "var", "record",
        "sealed", "yield", "true", "false", "null",
    ],
    "Kotlin": [
        "as", "break", "by", "catch", "class", "continue", "do", "else", "false", "for", "fun",
        "if", "import", "in", "interface", "is", "null", "object", "package", "return", "super",
        "this", "throw", "true", "try", "typealias", "val", "var", "when", "while", "get", "set",
        "companion", "data", "sealed", "override", "open", "internal", "lateinit", "suspend",
        "private", "protected", "public", "abstract", "enum", "inline", "vararg", "const",
    ],
    "C#": [
        "abstract", "as", "base", "bool", "break", "byte", "case", "catch", "char", "checked",
        "class", "const", "continue", "decimal", "default", "delegate", "do", "double", "else",
        "enum", "event", "explicit", "extern", "false", "finally", "fixed", "float", "for",
        "foreach", "goto", "if", "implicit", "in", "int", "interface", "internal", "is", "lock",
        "long", "namespace", "new", "null", "object", "operator", "out", "override", "params",
        "private", "protected", "public", "readonly", "ref", "return", "sbyte", "sealed",
        "short", "sizeof", "static", "string", "struct", "switch", "this", "throw", "true",
        "try", "typeof", "uint", "ulong", "unchecked", "unsafe", "ushort", "using", "virtual",
        "void", "volatile", "while", "var", "async", "await", "record", "yield", "nameof",
    ],
    "PHP": [
        "abstract", "and", "array", "as", "break", "callable", "case", "catch", "class",
        "clone", "const", "continue", "declare", "default", "do", "echo", "else", "elseif",
        "empty", "enddeclare", "endfor", "endforeach", "endif", "endswitch", "endwhile", "enum",
        "extends", "final", "finally", "fn", "for", "foreach", "function", "global", "goto",
        "if", "implements", "include", "include_once", "instanceof", "insteadof", "interface",
        "isset", "list", "match", "namespace", "new", "or", "print", "private", "protected",
        "public", "readonly", "require", "require_once", "return", "static", "switch", "throw",
        "trait", "try", "unset", "use", "var", "while", "xor", "yield", "true", "false", "null",
    ],
    "Scala": [
        "abstract", "case", "catch", "class", "def", "do", "else", "extends", "false", "final",
        "finally", "for", "forSome", "if", "implicit", "import", "lazy", "match", "new", "null",
        "object", "override", "package", "private", "protected", "return", "sealed", "super",
        "this", "throw", "trait", "try", "true", "type", "val", "var", "while", "with", "yield",
        "given", "using", "enum", "export", "then",
    ],
    "Dart": [
        "abstract", "as", "assert", "async", "await", "break", "case", "catch", "class", "const",
        "continue", "covariant", "default", "deferred", "do", "dynamic", "else", "enum", "export",
        "extends", "extension", "external", "factory", "false", "final", "finally", "for", "get",
        "if", "implements", "import", "in", "interface", "is", "late", "library", "mixin", "new",
        "null", "on", "operator", "part", "required", "rethrow", "return", "set", "static", "super",
        "switch", "sync", "this", "throw", "true", "try", "typedef", "var", "void", "while", "with", "yield",
    ],
    // Additional `//`-comment brace languages that ride the C scanner with their own keywords.
    "Solidity": [
        "abstract", "address", "bool", "break", "bytes", "calldata", "constant", "constructor",
        "continue", "contract", "do", "else", "emit", "enum", "event", "external", "false", "for",
        "function", "if", "import", "indexed", "interface", "internal", "is", "library", "mapping",
        "memory", "modifier", "new", "override", "payable", "pragma", "private", "public", "pure",
        "require", "return", "returns", "revert", "storage", "string", "struct", "true", "uint",
        "uint256", "using", "view", "virtual", "while",
    ],
    "GLSL": [
        "attribute", "break", "bool", "const", "continue", "discard", "do", "else", "false",
        "float", "for", "if", "in", "inout", "int", "layout", "mat2", "mat3", "mat4", "out",
        "precision", "return", "sampler2D", "samplerCube", "struct", "true", "uniform", "varying",
        "vec2", "vec3", "vec4", "void", "while",
    ],
    "Proto": [
        "syntax", "package", "import", "option", "message", "enum", "service", "rpc", "returns",
        "repeated", "optional", "required", "reserved", "map", "oneof", "extend", "extensions",
        "true", "false", "int32", "int64", "uint32", "uint64", "bool", "string", "bytes", "double", "float",
    ],
    "Groovy": [
        "as", "assert", "break", "case", "catch", "class", "const", "continue", "def", "default",
        "do", "else", "enum", "extends", "false", "finally", "for", "goto", "if", "implements",
        "import", "in", "instanceof", "interface", "new", "null", "package", "return", "super",
        "switch", "this", "throw", "throws", "trait", "true", "try", "while", "void",
    ],
    "Zig": [
        "align", "and", "asm", "break", "catch", "comptime", "const", "continue", "defer", "else",
        "enum", "error", "export", "extern", "false", "fn", "for", "if", "inline", "null", "or",
        "orelse", "packed", "pub", "return", "struct", "switch", "test", "true", "try", "undefined",
        "union", "unreachable", "usingnamespace", "var", "void", "while",
    ],
]

// MARK: — Highlighter factory

/// Return the appropriate Highlighter for the given language.
public func makeHighlighter(for language: Language) -> any Highlighter {
    switch language.id {
    case .swift:          return SwiftLexer()
    case .json:           return JsonLexer()
    case .python:         return PythonLexer()
    case .c, .cpp, .objc:
        if let kw = braceKeywords[language.name] { return CLexer(keywords: kw) }
        return CLexer()
    case .markdown:       return MarkdownLexer()
    case .shell:          return ShellLexer()
    case .config:         return ConfigLexer()
    case .css:            return CSSLexer()
    case .markup:         return MarkupLexer()
    case .yaml:           return YAMLLexer()
    case .sql:            return SQLLexer()
    case .generic:        return GenericLexer()
    }
}

// MARK: — Shared scanning helpers for the light lexers

/// Scan a quoted string whose opening quote is at `from`. Returns the index just past the
/// closing quote (or `end`). Backslash escapes are honoured inside double quotes only.
private func scanQuoted(_ bytes: [UInt8], from: Int, end: Int) -> Int {
    let q = bytes[from]
    var i = from &+ 1
    while i < end {
        let c = bytes[i]
        if c == bslash && q == dquote && i &+ 1 < end { i &+= 2; continue }
        if c == q { return i &+ 1 }
        i &+= 1
    }
    return i
}

/// Scan a run of identifier bytes (alphanumerics, `_`, `-`, `.`) from `from`.
private func scanWord(_ bytes: [UInt8], from: Int, end: Int,
                      extra: (UInt8) -> Bool = { _ in false }) -> Int {
    var i = from
    while i < end && (isAlphaNum(bytes[i]) || extra(bytes[i])) { i &+= 1 }
    return i
}

/// Scan a numeric literal (digits, `.`, and optional trailing unit letters/`%` — handy for CSS).
private func scanNumber(_ bytes: [UInt8], from: Int, end: Int, units: Bool) -> Int {
    var i = from
    while i < end && (isDigit(bytes[i]) || bytes[i] == 0x2E) { i &+= 1 }
    if units { while i < end && (isAlpha(bytes[i]) || bytes[i] == 0x25) { i &+= 1 } }
    return i
}

// MARK: — Shell (bash / zsh / .zshrc / .bashrc / dotfiles)

public struct ShellLexer: Highlighter {
    private static let keywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done",
        "case", "esac", "in", "function", "select", "return", "break", "continue",
        "export", "local", "readonly", "declare", "typeset", "unset", "source",
        "alias", "unalias", "eval", "exec", "trap", "set", "shift", "let", "time",
        "coproc", "echo", "printf", "read", "cd", "pushd", "popd", "test",
    ]

    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let dollar: UInt8 = 0x24, lbrace: UInt8 = 0x7B, rbrace: UInt8 = 0x7D
        let dash: UInt8 = 0x2D, underscore: UInt8 = 0x5F
        var spans: [HighlightSpan] = []
        let end = bytes.count
        var i = 0
        while i < end {
            let b = bytes[i]
            if isWhitespace(b) { i &+= 1; continue }
            if b == hash {   // # comment to end of line
                let s = i; while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == dquote || b == squote {
                let s = i; i = scanQuoted(bytes, from: i, end: end)
                spans.append(HighlightSpan(range: s ..< i, token: .string)); continue
            }
            if b == dollar {   // $VAR, ${…}, $(…), $?, $1
                let s = i; i &+= 1
                if i < end && bytes[i] == lbrace {
                    while i < end && bytes[i] != rbrace { i &+= 1 }; if i < end { i &+= 1 }
                } else if i < end && bytes[i] == lpar {
                    var depth = 1; i &+= 1
                    while i < end && depth > 0 {
                        if bytes[i] == lpar { depth &+= 1 } else if bytes[i] == rpar { depth &-= 1 }
                        i &+= 1
                    }
                } else if i < end && (isAlphaNum(bytes[i]) || bytes[i] == underscore) {
                    i = scanWord(bytes, from: i, end: end, extra: { $0 == underscore })
                } else if i < end { i &+= 1 }   // $?, $$, $!
                spans.append(HighlightSpan(range: s ..< i, token: .variable)); continue
            }
            if isDigit(b) {
                let s = i; i = scanNumber(bytes, from: i, end: end, units: false)
                spans.append(HighlightSpan(range: s ..< i, token: .number)); continue
            }
            if isAlpha(b) || b == underscore {
                let s = i
                i = scanWord(bytes, from: i, end: end, extra: { $0 == underscore || $0 == dash })
                let word = String(bytes: bytes[s ..< i], encoding: .utf8) ?? ""
                if ShellLexer.keywords.contains(word) {
                    spans.append(HighlightSpan(range: s ..< i, token: .keyword))
                }
                continue
            }
            i &+= 1
        }
        return resolveSpans(spans)
    }
}

// MARK: — Config (nginx / apache / ini / toml / .env / .gitconfig)

public struct ConfigLexer: Highlighter {
    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private static let booleans: Set<String> = [
        "on", "off", "true", "false", "yes", "no", "none", "null", "auto", "enabled", "disabled",
    ]

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let semi: UInt8 = 0x3B, lbracket: UInt8 = 0x5B, rbracket: UInt8 = 0x5D
        let lt: UInt8 = 0x3C, gt: UInt8 = 0x3E, dollar: UInt8 = 0x24, underscore: UInt8 = 0x5F
        let dash: UInt8 = 0x2D, dot: UInt8 = 0x2E
        var spans: [HighlightSpan] = []
        let n = bytes.count
        var i = 0
        while i < n {
            var j = i; while j < n && bytes[j] != newline { j &+= 1 }
            let lineEnd = j
            let nextLine = (lineEnd < n) ? lineEnd &+ 1 : lineEnd
            var c = i
            while c < lineEnd && (bytes[c] == space || bytes[c] == tab) { c &+= 1 }
            if c >= lineEnd { i = nextLine; continue }

            // Whole-line comment (# or ;).
            if bytes[c] == hash || bytes[c] == semi {
                spans.append(HighlightSpan(range: c ..< lineEnd, token: .comment)); i = nextLine; continue
            }
            // [section] header (ini / toml / gitconfig).
            if bytes[c] == lbracket {
                var k = c; while k < lineEnd && bytes[k] != rbracket { k &+= 1 }
                if k < lineEnd { k &+= 1 }
                spans.append(HighlightSpan(range: c ..< k, token: .type)); i = nextLine; continue
            }
            // <Directive …> / </Directive> apache-style block tag.
            if bytes[c] == lt {
                var k = c; while k < lineEnd && bytes[k] != gt { k &+= 1 }
                if k < lineEnd { k &+= 1 }
                spans.append(HighlightSpan(range: c ..< k, token: .keyword)); i = nextLine; continue
            }
            // Leading directive / key word.
            let kEnd = scanWord(bytes, from: c, end: lineEnd,
                                extra: { $0 == underscore || $0 == dash || $0 == dot })
            if kEnd > c { spans.append(HighlightSpan(range: c ..< kEnd, token: .keyword)) }

            // Inline scan of the value part.
            var m = kEnd
            while m < lineEnd {
                let b = bytes[m]
                if b == hash || b == semi {   // trailing comment
                    spans.append(HighlightSpan(range: m ..< lineEnd, token: .comment)); break
                }
                if b == dquote || b == squote {
                    let s = m; m = scanQuoted(bytes, from: m, end: lineEnd)
                    spans.append(HighlightSpan(range: s ..< m, token: .string)); continue
                }
                if b == dollar {   // nginx $variable / ${var}
                    let s = m; m &+= 1
                    if m < lineEnd && bytes[m] == 0x7B { while m < lineEnd && bytes[m] != 0x7D { m &+= 1 }; if m < lineEnd { m &+= 1 } }
                    else { m = scanWord(bytes, from: m, end: lineEnd, extra: { $0 == underscore }) }
                    spans.append(HighlightSpan(range: s ..< m, token: .variable)); continue
                }
                if isDigit(b) {
                    let s = m; m = scanNumber(bytes, from: m, end: lineEnd, units: false)
                    spans.append(HighlightSpan(range: s ..< m, token: .number)); continue
                }
                if isAlpha(b) {
                    let s = m; m = scanWord(bytes, from: m, end: lineEnd, extra: { $0 == underscore || $0 == dash })
                    let word = (String(bytes: bytes[s ..< m], encoding: .utf8) ?? "").lowercased()
                    if ConfigLexer.booleans.contains(word) {
                        spans.append(HighlightSpan(range: s ..< m, token: .constant))
                    }
                    continue
                }
                m &+= 1
            }
            i = nextLine
        }
        return resolveSpans(spans)
    }
}

// MARK: — CSS / SCSS / LESS

public struct CSSLexer: Highlighter {
    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let lbrace: UInt8 = 0x7B, rbrace: UInt8 = 0x7D, colon: UInt8 = 0x3A, at: UInt8 = 0x40
        let dot: UInt8 = 0x2E, bang: UInt8 = 0x21, amp: UInt8 = 0x26, dash: UInt8 = 0x2D
        let underscore: UInt8 = 0x5F, dollar: UInt8 = 0x24
        var spans: [HighlightSpan] = []
        let end = bytes.count
        var i = 0
        var depth = 0   // 0 = selector context, >0 = inside a declaration block
        while i < end {
            let b = bytes[i]
            if isWhitespace(b) { i &+= 1; continue }
            // /* block comment */
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == star {
                let s = i; i &+= 2
                while i &+ 1 < end && !(bytes[i] == star && bytes[i &+ 1] == fslash) { i &+= 1 }
                i = min(i &+ 2, end)
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == fslash {   // // line comment (scss/less)
                let s = i; while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == dquote || b == squote {
                let s = i; i = scanQuoted(bytes, from: i, end: end)
                spans.append(HighlightSpan(range: s ..< i, token: .string)); continue
            }
            if b == lbrace { depth &+= 1; i &+= 1; continue }
            if b == rbrace { if depth > 0 { depth &-= 1 }; i &+= 1; continue }
            if b == at {   // @media / @import / @mixin …
                let s = i; i &+= 1; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash })
                spans.append(HighlightSpan(range: s ..< i, token: .keyword)); continue
            }
            if b == 0x23 {   // '#'  → hex colour inside a block, id-selector otherwise
                let s = i; i &+= 1; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == underscore })
                spans.append(HighlightSpan(range: s ..< i, token: depth > 0 ? .constant : .type)); continue
            }
            if (b == dot || b == amp) && depth == 0 {   // .class selector
                let s = i; i &+= 1; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == underscore })
                spans.append(HighlightSpan(range: s ..< i, token: .type)); continue
            }
            if b == dollar || (b == dash && i &+ 1 < end && bytes[i &+ 1] == dash) {   // $var (scss) / --custom-prop
                let s = i; i &+= 1; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == underscore })
                spans.append(HighlightSpan(range: s ..< i, token: .variable)); continue
            }
            if b == bang {   // !important
                let s = i; i &+= 1; i = scanWord(bytes, from: i, end: end)
                spans.append(HighlightSpan(range: s ..< i, token: .keyword)); continue
            }
            if isDigit(b) || (b == dot && i &+ 1 < end && isDigit(bytes[i &+ 1])) {
                let s = i; i = scanNumber(bytes, from: i, end: end, units: true)
                spans.append(HighlightSpan(range: s ..< i, token: .number)); continue
            }
            if isAlpha(b) || b == dash || b == underscore {
                let s = i; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == underscore })
                // Property name inside a block: `word :` → keyword. Tag selector otherwise.
                if depth > 0 {
                    var k = i; while k < end && (bytes[k] == space || bytes[k] == tab) { k &+= 1 }
                    if k < end && bytes[k] == colon {
                        spans.append(HighlightSpan(range: s ..< i, token: .keyword))
                    }
                } else {
                    spans.append(HighlightSpan(range: s ..< i, token: .type))
                }
                continue
            }
            i &+= 1
        }
        return resolveSpans(spans)
    }
}

// MARK: — Markup (HTML / XML / SVG / Vue / Svelte)

public struct MarkupLexer: Highlighter {
    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let lt: UInt8 = 0x3C, gt: UInt8 = 0x3E, bang: UInt8 = 0x21, quest: UInt8 = 0x3F
        let fs: UInt8 = 0x2F, amp: UInt8 = 0x26, semi: UInt8 = 0x3B, colon: UInt8 = 0x3A
        let dash: UInt8 = 0x2D, underscore: UInt8 = 0x5F
        var spans: [HighlightSpan] = []
        let end = bytes.count
        var i = 0
        while i < end {
            let b = bytes[i]
            if b == lt {
                // <!-- comment -->
                if i &+ 3 < end && bytes[i+1] == bang && bytes[i+2] == dash && bytes[i+3] == dash {
                    let s = i; i &+= 4
                    while i &+ 2 < end && !(bytes[i] == dash && bytes[i+1] == dash && bytes[i+2] == gt) { i &+= 1 }
                    i = min(i &+ 3, end)
                    spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
                }
                // <!DOCTYPE …>  /  <?xml … ?>
                if i &+ 1 < end && (bytes[i+1] == bang || bytes[i+1] == quest) {
                    let s = i; while i < end && bytes[i] != gt { i &+= 1 }; if i < end { i &+= 1 }
                    spans.append(HighlightSpan(range: s ..< i, token: .keyword)); continue
                }
                // Opening/closing tag: <name … > or </name>
                let tagStart = i; i &+= 1
                if i < end && bytes[i] == fs { i &+= 1 }
                i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == colon || $0 == underscore })
                spans.append(HighlightSpan(range: tagStart ..< i, token: .keyword))
                // Attributes until '>'.
                while i < end && bytes[i] != gt {
                    let a = bytes[i]
                    if a == dquote || a == squote {
                        let s = i; i = scanQuoted(bytes, from: i, end: end)
                        spans.append(HighlightSpan(range: s ..< i, token: .string)); continue
                    }
                    if isAlpha(a) {
                        let s = i; i = scanWord(bytes, from: i, end: end, extra: { $0 == dash || $0 == colon || $0 == underscore })
                        spans.append(HighlightSpan(range: s ..< i, token: .variable)); continue
                    }
                    i &+= 1
                }
                if i < end { i &+= 1 }   // consume '>'
                continue
            }
            if b == amp {   // &entity;
                let s = i; i &+= 1
                if i < end && bytes[i] == 0x23 { i &+= 1 }   // numeric entity &#…
                i = scanWord(bytes, from: i, end: end)
                if i < end && bytes[i] == semi { i &+= 1 }
                spans.append(HighlightSpan(range: s ..< i, token: .constant)); continue
            }
            i &+= 1
        }
        return resolveSpans(spans)
    }
}

// MARK: — YAML

public struct YAMLLexer: Highlighter {
    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private static let constants: Set<String> = [
        "true", "false", "null", "yes", "no", "on", "off", "~",
    ]

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let colon: UInt8 = 0x3A, dash: UInt8 = 0x2D, amp: UInt8 = 0x26, star: UInt8 = 0x2A
        let underscore: UInt8 = 0x5F, dot: UInt8 = 0x2E
        var spans: [HighlightSpan] = []
        let n = bytes.count
        var i = 0
        while i < n {
            var j = i; while j < n && bytes[j] != newline { j &+= 1 }
            let lineEnd = j
            let nextLine = (lineEnd < n) ? lineEnd &+ 1 : lineEnd
            var c = i
            while c < lineEnd && (bytes[c] == space || bytes[c] == tab) { c &+= 1 }
            if c >= lineEnd { i = nextLine; continue }

            if bytes[c] == hash {
                spans.append(HighlightSpan(range: c ..< lineEnd, token: .comment)); i = nextLine; continue
            }
            // List item marker "- ".
            if bytes[c] == dash && c &+ 1 < lineEnd && (bytes[c+1] == space || c &+ 1 == lineEnd) {
                spans.append(HighlightSpan(range: c ..< c &+ 1, token: .operator)); c &+= 2
                while c < lineEnd && bytes[c] == space { c &+= 1 }
            }
            // Key: "word:" (with ':' followed by space or EOL).
            var scan = c
            if c < lineEnd && (isAlpha(bytes[c]) || bytes[c] == underscore || bytes[c] == dquote) {
                let kStart = c
                let kEnd = scanWord(bytes, from: c, end: lineEnd, extra: { $0 == underscore || $0 == dash || $0 == dot })
                if kEnd < lineEnd && bytes[kEnd] == colon &&
                    (kEnd &+ 1 == lineEnd || bytes[kEnd &+ 1] == space) {
                    spans.append(HighlightSpan(range: kStart ..< kEnd, token: .keyword))
                    scan = kEnd &+ 1
                }
            }
            // Value part.
            var m = scan
            while m < lineEnd {
                let b = bytes[m]
                if b == hash { spans.append(HighlightSpan(range: m ..< lineEnd, token: .comment)); break }
                if b == dquote || b == squote {
                    let s = m; m = scanQuoted(bytes, from: m, end: lineEnd)
                    spans.append(HighlightSpan(range: s ..< m, token: .string)); continue
                }
                if b == amp || b == star {   // &anchor / *alias
                    let s = m; m &+= 1; m = scanWord(bytes, from: m, end: lineEnd, extra: { $0 == underscore || $0 == dash })
                    spans.append(HighlightSpan(range: s ..< m, token: .variable)); continue
                }
                if isDigit(b) {
                    let s = m; m = scanNumber(bytes, from: m, end: lineEnd, units: false)
                    spans.append(HighlightSpan(range: s ..< m, token: .number)); continue
                }
                if isAlpha(b) {
                    let s = m; m = scanWord(bytes, from: m, end: lineEnd, extra: { $0 == underscore })
                    let word = (String(bytes: bytes[s ..< m], encoding: .utf8) ?? "").lowercased()
                    if YAMLLexer.constants.contains(word) {
                        spans.append(HighlightSpan(range: s ..< m, token: .constant))
                    }
                    continue
                }
                m &+= 1
            }
            i = nextLine
        }
        return resolveSpans(spans)
    }
}

// MARK: — SQL

public struct SQLLexer: Highlighter {
    private static let keywords: Set<String> = [
        "select", "from", "where", "insert", "into", "values", "update", "set", "delete",
        "create", "table", "drop", "alter", "add", "column", "constraint", "primary", "key",
        "foreign", "references", "index", "unique", "not", "null", "default", "auto_increment",
        "join", "inner", "left", "right", "outer", "full", "cross", "on", "using", "as", "and",
        "or", "in", "is", "like", "ilike", "between", "group", "by", "order", "asc", "desc",
        "limit", "offset", "having", "distinct", "union", "intersect", "except", "all", "case",
        "when", "then", "else", "end", "begin", "commit", "rollback", "transaction", "savepoint",
        "view", "trigger", "procedure", "function", "returns", "declare", "if", "exists",
        "database", "schema", "use", "grant", "revoke", "with", "recursive", "cast", "convert",
        "int", "integer", "bigint", "smallint", "tinyint", "varchar", "char", "text", "date",
        "datetime", "timestamp", "time", "boolean", "bool", "float", "double", "decimal",
        "numeric", "blob", "json", "jsonb", "uuid", "serial", "count", "sum", "avg", "min", "max",
    ]

    public init() {}
    public func tokenize(_ b: [UInt8]) -> [HighlightSpan] { lex(b) }
    public func tokenizeRange(_ b: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(b) }

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let dash: UInt8 = 0x2D, backtick: UInt8 = 0x60, underscore: UInt8 = 0x5F
        var spans: [HighlightSpan] = []
        let end = bytes.count
        var i = 0
        while i < end {
            let b = bytes[i]
            if isWhitespace(b) { i &+= 1; continue }
            if b == dash && i &+ 1 < end && bytes[i &+ 1] == dash {   // -- comment
                let s = i; while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == hash {   // # comment (MySQL)
                let s = i; while i < end && bytes[i] != newline { i &+= 1 }
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == fslash && i &+ 1 < end && bytes[i &+ 1] == star {   /* block */
                let s = i; i &+= 2
                while i &+ 1 < end && !(bytes[i] == star && bytes[i &+ 1] == fslash) { i &+= 1 }
                i = min(i &+ 2, end)
                spans.append(HighlightSpan(range: s ..< i, token: .comment)); continue
            }
            if b == squote {   // 'string'
                let s = i; i = scanQuoted(bytes, from: i, end: end)
                spans.append(HighlightSpan(range: s ..< i, token: .string)); continue
            }
            if b == dquote || b == backtick {   // "ident" / `ident`
                let s = i; i = scanQuoted(bytes, from: i, end: end)
                spans.append(HighlightSpan(range: s ..< i, token: .variable)); continue
            }
            if isDigit(b) {
                let s = i; i = scanNumber(bytes, from: i, end: end, units: false)
                spans.append(HighlightSpan(range: s ..< i, token: .number)); continue
            }
            if isAlpha(b) || b == underscore {
                let s = i; i = scanWord(bytes, from: i, end: end, extra: { $0 == underscore })
                let word = (String(bytes: bytes[s ..< i], encoding: .utf8) ?? "").lowercased()
                if SQLLexer.keywords.contains(word) {
                    spans.append(HighlightSpan(range: s ..< i, token: .keyword))
                }
                continue
            }
            i &+= 1
        }
        return resolveSpans(spans)
    }
}

// MARK: — Markdown

/// Line-oriented Markdown highlighter: ATX headings, fenced & inline code, bold, italic,
/// blockquotes, list markers and links. Maps onto the shared token palette so it themes like
/// every other language — headings read as `keyword`, code as `string`, bold as `constant`,
/// italic as `type`, quotes as `comment`, list markers as `number`, link text as `function`.
public struct MarkdownLexer: Highlighter {
    public init() {}

    public func tokenize(_ bytes: [UInt8]) -> [HighlightSpan] { lex(bytes) }

    // Fenced-code state spans lines, so an incremental request re-lexes the whole buffer.
    public func tokenizeRange(_ bytes: [UInt8], range: Range<Int>) -> [HighlightSpan] { lex(bytes) }

    private func lex(_ bytes: [UInt8]) -> [HighlightSpan] {
        let nl: UInt8 = 0x0A, sp: UInt8 = 0x20, tab: UInt8 = 0x09
        let hash: UInt8 = 0x23, tick: UInt8 = 0x60, tilde: UInt8 = 0x7E, gt: UInt8 = 0x3E
        let star: UInt8 = 0x2A, und: UInt8 = 0x5F, dash: UInt8 = 0x2D, plus: UInt8 = 0x2B
        let dot: UInt8 = 0x2E, lbr: UInt8 = 0x5B, rbr: UInt8 = 0x5D, lpar: UInt8 = 0x28, rpar: UInt8 = 0x29
        func digit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

        let n = bytes.count
        var spans: [HighlightSpan] = []
        spans.reserveCapacity(n / 24)
        var i = 0
        var inFence = false

        while i < n {
            let lineStart = i
            var j = i
            while j < n && bytes[j] != nl { j &+= 1 }
            let lineEnd = j
            let nextLine = (lineEnd < n) ? lineEnd &+ 1 : lineEnd

            // First non-blank column of the line.
            var c = lineStart
            while c < lineEnd && (bytes[c] == sp || bytes[c] == tab) { c &+= 1 }
            if c >= lineEnd { i = nextLine; continue }   // blank line

            // Fenced code delimiter (``` or ~~~): the fence line and its body read as code.
            let fenceRun = c &+ 3 <= lineEnd
            if fenceRun && ((bytes[c] == tick && bytes[c+1] == tick && bytes[c+2] == tick) ||
                            (bytes[c] == tilde && bytes[c+1] == tilde && bytes[c+2] == tilde)) {
                spans.append(HighlightSpan(range: c ..< lineEnd, token: .string))
                inFence.toggle()
                i = nextLine; continue
            }
            if inFence {
                spans.append(HighlightSpan(range: lineStart ..< lineEnd, token: .string))
                i = nextLine; continue
            }

            // Heading (# … ######) — the whole line.
            if bytes[c] == hash {
                spans.append(HighlightSpan(range: c ..< lineEnd, token: .keyword))
                i = nextLine; continue
            }
            // Blockquote (> …) — the whole line.
            if bytes[c] == gt {
                spans.append(HighlightSpan(range: c ..< lineEnd, token: .comment))
                i = nextLine; continue
            }

            // List marker, then inline-scan the remainder of the line.
            var scan = c
            if c &+ 1 < lineEnd && (bytes[c] == dash || bytes[c] == star || bytes[c] == plus) && bytes[c+1] == sp {
                spans.append(HighlightSpan(range: c ..< c &+ 1, token: .number))
                scan = c &+ 2
            } else if digit(bytes[c]) {
                var k = c
                while k < lineEnd && digit(bytes[k]) { k &+= 1 }
                if k < lineEnd && bytes[k] == dot {
                    let mEnd = min((k &+ 1 < lineEnd && bytes[k+1] == sp) ? k &+ 2 : k &+ 1, lineEnd)
                    spans.append(HighlightSpan(range: c ..< mEnd, token: .number))
                    scan = mEnd
                }
            }

            var k = scan
            while k < lineEnd {
                let b = bytes[k]
                // Inline code `…`
                if b == tick {
                    let start = k; k &+= 1
                    while k < lineEnd && bytes[k] != tick { k &+= 1 }
                    if k < lineEnd { k &+= 1 }
                    spans.append(HighlightSpan(range: start ..< k, token: .string))
                    continue
                }
                // Bold **…** / __…__
                if (b == star || b == und), k &+ 1 < lineEnd, bytes[k+1] == b {
                    let start = k; k &+= 2
                    while k &+ 1 < lineEnd && !(bytes[k] == b && bytes[k+1] == b) { k &+= 1 }
                    k = (k &+ 1 < lineEnd) ? k &+ 2 : lineEnd
                    spans.append(HighlightSpan(range: start ..< k, token: .constant))
                    continue
                }
                // Italic *…* / _…_
                if b == star || b == und {
                    let start = k; k &+= 1
                    while k < lineEnd && bytes[k] != b { k &+= 1 }
                    if k < lineEnd { k &+= 1 }
                    spans.append(HighlightSpan(range: start ..< k, token: .type))
                    continue
                }
                // Link / image  [text](url)
                if b == lbr {
                    let start = k; k &+= 1
                    while k < lineEnd && bytes[k] != rbr { k &+= 1 }
                    if k < lineEnd { k &+= 1 }
                    spans.append(HighlightSpan(range: start ..< k, token: .function))
                    if k < lineEnd && bytes[k] == lpar {
                        let us = k; k &+= 1
                        while k < lineEnd && bytes[k] != rpar { k &+= 1 }
                        if k < lineEnd { k &+= 1 }
                        spans.append(HighlightSpan(range: us ..< k, token: .string))
                    }
                    continue
                }
                k &+= 1
            }

            i = nextLine
        }

        return resolveSpans(spans)
    }
}
