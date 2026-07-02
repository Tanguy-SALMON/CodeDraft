import Foundation
import HighlightKit

public enum RunStyle: Sendable, Equatable {
    case underline
    case strikethrough
    case highlight(ThemeColor)
}

public enum DecorationKind: Sendable, Equatable {
    case gutterMarker(symbolName: String, tint: ThemeColor)
    case inlineRun(style: RunStyle)
    case leftBorder(tint: ThemeColor)
    case background(tint: ThemeColor)
}

public struct Decoration: Identifiable, Sendable {
    public let id: String
    public var range: Range<Int>
    public let kind: DecorationKind
    public let revert: (@MainActor @Sendable () -> Void)?

    public init(id: String, range: Range<Int>, kind: DecorationKind, revert: (@MainActor @Sendable () -> Void)? = nil) {
        self.id = id; self.range = range; self.kind = kind; self.revert = revert
    }
}

public struct ResolvedDecoration: Sendable {
    public let id: String
    public let range: Range<Int>
    public let kind: DecorationKind
    public let revert: (@MainActor @Sendable () -> Void)?
}

public final class DecorationStore: Sendable {
    // sorted by range.lowerBound; mutations protected by lock
    private let lock = NSLock()
    private nonisolated(unsafe) var items: [Decoration] = []
    private nonisolated(unsafe) var invalidationConts: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init() {}

    public func add(_ dec: Decoration) {
        lock.withLock {
            let idx = insertionIndex(for: dec.range.lowerBound)
            items.insert(dec, at: idx)
        }
        fireInvalidation()
    }

    public func remove(id: String) {
        lock.withLock { items.removeAll { $0.id == id } }
        fireInvalidation()
    }

    public func replace(_ dec: Decoration) {
        lock.withLock {
            if let idx = items.firstIndex(where: { $0.id == dec.id }) {
                items.remove(at: idx)
            }
            let idx = insertionIndex(for: dec.range.lowerBound)
            items.insert(dec, at: idx)
        }
        fireInvalidation()
    }

    // Called after each edit to shift anchors O(log n)
    public func applyEdit(editRange: Range<Int>, insertedLength: Int) {
        let delta = insertedLength - editRange.count
        let lo = editRange.lowerBound
        let hi = editRange.upperBound
        lock.withLock {
            items = items.compactMap { dec in
                let r = dec.range
                // fully deleted: drop
                if r.lowerBound >= lo && r.upperBound <= hi && delta < 0 { return nil }
                if r.upperBound <= lo { return dec } // before edit: untouched
                if r.lowerBound >= hi {
                    // entirely after edit: shift
                    return Decoration(id: dec.id, range: (r.lowerBound + delta) ..< (r.upperBound + delta),
                                     kind: dec.kind, revert: dec.revert)
                }
                // overlapping: clamp
                let newLo = r.lowerBound < lo ? r.lowerBound : r.lowerBound + delta
                let newHi = r.upperBound > hi ? r.upperBound + delta : min(r.upperBound, lo + insertedLength)
                if newLo >= newHi { return nil }
                return Decoration(id: dec.id, range: newLo ..< newHi, kind: dec.kind, revert: dec.revert)
            }
        }
        fireInvalidation()
    }

    public func decorations(in visibleRange: Range<Int>) -> [ResolvedDecoration] {
        lock.withLock {
            items.filter { $0.range.overlaps(visibleRange) }
                 .map { ResolvedDecoration(id: $0.id, range: $0.range, kind: $0.kind, revert: $0.revert) }
        }
    }

    public var invalidations: AsyncStream<Void> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock { invalidationConts[key] = cont }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.invalidationConts.removeValue(forKey: key) }
            }
        }
    }

    // binary search insertion index by lowerBound
    private func insertionIndex(for offset: Int) -> Int {
        var lo = 0, hi = items.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if items[mid].range.lowerBound <= offset { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func fireInvalidation() {
        let conts = lock.withLock { Array(invalidationConts.values) }
        for cont in conts { cont.yield(()) }
    }
}

public protocol Decorating {
    func add(_ decoration: Decoration)
    func remove(id: String)
    func replace(_ decoration: Decoration)
}

extension DecorationStore: Decorating {}
