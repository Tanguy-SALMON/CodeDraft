/// A single syntax highlight span: a byte range and the token type.
public struct HighlightSpan: Sendable, Equatable {
    public let range: Range<Int>
    public let token: HighlightToken

    public init(range: Range<Int>, token: HighlightToken) {
        self.range = range
        self.token = token
    }
}

/// The canonical set of highlight token kinds.
/// Designed to be stable — future additions go at the end so serialised caches
/// (if any) don't silently mismatch.
public enum HighlightToken: Sendable, Equatable, Hashable, CaseIterable {
    case keyword
    case string
    case comment
    case number
    case type
    case function
    case variable
    case `operator`
    case punctuation
    case constant
    case other
}
