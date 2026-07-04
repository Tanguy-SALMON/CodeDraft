import Foundation

public struct SearchOptions: Sendable, Equatable {
    public var isRegex = false
    public var caseSensitive = true
    public var wholeWord = false
    public var wrapAround = true
    public var scope: Range<Int>? = nil
    /// When replacing, morph each replacement to match the matched text's case
    /// (`foo→bar`, `Foo→Bar`, `FOO→BAR`).
    public var preserveCase = false
    public init() {}
}

public struct SearchQuery: Sendable, Equatable {
    public let pattern: String
    public var options: SearchOptions
    public init(_ pattern: String, options: SearchOptions = .init()) {
        self.pattern = pattern; self.options = options
    }
    public var usesLiteralPath: Bool {
        !options.isRegex && (options.caseSensitive || pattern.allSatisfy(\.isASCII))
    }
}
