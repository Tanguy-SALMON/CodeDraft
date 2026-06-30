public struct Selection: Equatable, Sendable {
    public var anchor: Int
    public var head: Int

    public init(anchor: Int, head: Int) {
        self.anchor = anchor
        self.head = head
    }

    public var range: Range<Int> { min(anchor, head) ..< max(anchor, head) }
    public var isCaret: Bool { anchor == head }
    public var caret: Int { head }
}

public struct SelectionSet: Sendable {
    public private(set) var items: [Selection]

    public init(_ s: [Selection]) {
        items = s.isEmpty ? [Selection(anchor: 0, head: 0)] : s
        normalize()
    }

    public mutating func normalize() {
        items.sort { $0.range.lowerBound < $1.range.lowerBound }
        var out: [Selection] = []
        for s in items {
            if let last = out.last,
               (!s.range.isEmpty || !last.range.isEmpty),
               (s.range.overlaps(last.range) || s.range.lowerBound == last.range.upperBound) {
                out[out.count - 1] = Selection(
                    anchor: min(last.range.lowerBound, s.range.lowerBound),
                    head: max(last.range.upperBound, s.range.upperBound)
                )
            } else if let last = out.last, s == last {
                // dedupe identical carets
            } else {
                out.append(s)
            }
        }
        if out.isEmpty { out = [Selection(anchor: 0, head: 0)] }
        items = out
    }

    // Apply cumulative byte deltas. Each delta entry: offset `at` and `delta` applied to any
    // selection endpoint >= at.
    public func shifted(by deltas: [(at: Int, delta: Int)]) -> SelectionSet {
        let shifted = items.map { sel -> Selection in
            var a = sel.anchor, h = sel.head
            for d in deltas {
                if a >= d.at { a += d.delta }
                if h >= d.at { h += d.delta }
            }
            return Selection(anchor: max(0, a), head: max(0, h))
        }
        return SelectionSet(shifted)
    }
}
