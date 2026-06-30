import Foundation

public struct Match: Sendable, Equatable {
    public let range: Range<Int>
    public var groups: [Range<Int>?]
    public init(range: Range<Int>, groups: [Range<Int>?] = []) {
        self.range = range; self.groups = groups
    }
}

public protocol MatchProvider: Sendable {
    nonisolated func stream() -> AsyncStream<Match>
    var matchCount: Int { get async }
}

enum WordBoundary {
    @inline(__always)
    static func isWordByte(_ b: UInt8) -> Bool {
        (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7a || (b >= 0x30 && b <= 0x39) || b == 0x5f
    }

    static func isWholeWord(_ raw: [UInt8], at i: Int, len: Int) -> Bool {
        let beforeOK = i == 0 ? true : !isWordByte(raw[i - 1])
        let afterIdx = i + len
        let afterOK = afterIdx >= raw.count ? true : !isWordByte(raw[afterIdx])
        return beforeOK && afterOK
    }

    static func isWholeWordString(_ s: String, nsRange: NSRange) -> Bool {
        guard let range = Range(nsRange, in: s) else { return false }
        let before: Character? = range.lowerBound > s.startIndex ? s[s.index(before: range.lowerBound)] : nil
        let after: Character? = range.upperBound < s.endIndex ? s[range.upperBound] : nil
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        let beforeOK = before.map { !isWord($0) } ?? true
        let afterOK = after.map { !isWord($0) } ?? true
        return beforeOK && afterOK
    }
}
