public struct Capability: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let multiCursor     = Capability(rawValue: 1 << 0)
    public static let autoIndent      = Capability(rawValue: 1 << 1)
    public static let softWrap        = Capability(rawValue: 1 << 2)
    public static let invisibles      = Capability(rawValue: 1 << 3)
    public static let syntaxHighlight = Capability(rawValue: 1 << 4)
    public static let fullUndo        = Capability(rawValue: 1 << 5)
    public static let columnSelect    = Capability(rawValue: 1 << 6)
    public static let tailFollow      = Capability(rawValue: 1 << 7)
    public static let lineJump        = Capability(rawValue: 1 << 8)
    public static let streamingSearch = Capability(rawValue: 1 << 9)
    public static let searchFirstUI   = Capability(rawValue: 1 << 10)
    public static let hexView         = Capability(rawValue: 1 << 11)
    public static let columnView      = Capability(rawValue: 1 << 12)
    public static let folding         = Capability(rawValue: 1 << 13)
    public static let validate        = Capability(rawValue: 1 << 14)
    public static let statementNav    = Capability(rawValue: 1 << 15)
    public static let hunkColoring    = Capability(rawValue: 1 << 16)
    public static let levelColoring   = Capability(rawValue: 1 << 17)
    public static let editChrome      = Capability(rawValue: 1 << 18)

    public static let richDefaults: Capability = [
        .multiCursor, .autoIndent, .softWrap, .invisibles, .syntaxHighlight,
        .fullUndo, .columnSelect, .lineJump, .streamingSearch, .editChrome
    ]
    public static let fastDefaults: Capability = [
        .lineJump, .streamingSearch, .tailFollow, .editChrome
    ]
    public static let scanDefaults: Capability = [
        .lineJump, .streamingSearch, .searchFirstUI
    ]
}
