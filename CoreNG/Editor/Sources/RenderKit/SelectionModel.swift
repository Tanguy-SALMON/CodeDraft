import AppKit

public struct SelectionModel: Equatable, Sendable {
    public var anchor: Int
    public var head: Int

    public init(anchor: Int, head: Int) { self.anchor = anchor; self.head = head }
    public static let zero = SelectionModel(anchor: 0, head: 0)

    public var range: Range<Int> { min(anchor, head)..<max(anchor, head) }
    public var isCaret: Bool { anchor == head }
    public var caret: Int { head }

    public mutating func collapse(to off: Int) { anchor = off; head = off }
    public mutating func extend(to off: Int) { head = off }
}
