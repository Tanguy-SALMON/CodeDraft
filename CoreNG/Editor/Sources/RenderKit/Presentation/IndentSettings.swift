public struct IndentSettings: Equatable, Sendable {
    public var useSpaces: Bool
    public var width: Int
    public var unit: String { useSpaces ? String(repeating: " ", count: width) : "\t" }
    public static let `default` = IndentSettings(useSpaces: true, width: 4)
    public init(useSpaces: Bool = true, width: Int = 4) { self.useSpaces = useSpaces; self.width = width }
}
