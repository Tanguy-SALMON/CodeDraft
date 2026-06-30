import Foundation
import EditKit

public enum Provenance: Sendable, Equatable {
    case user
    case programmatic(tag: String)
}

public struct TextChange: Sendable {
    public let range: Range<Int>
    public let insertedLength: Int
    public let provenance: Provenance

    public init(range: Range<Int>, insertedLength: Int, provenance: Provenance) {
        self.range = range; self.insertedLength = insertedLength; self.provenance = provenance
    }
}

public final class TextChangeStream: Sendable {
    private let lock = NSLock()
    private var pending: [TextChange] = []
    private var continuations: [UUID: AsyncStream<[TextChange]>.Continuation] = [:]
    private var scheduled = false

    public init() {}

    // O(1), allocation-free (amortized), called synchronously after edit — never adds latency
    public func yield(_ change: TextChange) {
        lock.withLock {
            pending.append(change)
            guard !scheduled else { return }
            scheduled = true
            Task(priority: .utility) { [weak self] in self?.flush() }
        }
    }

    private func flush() {
        let (batch, conts): ([TextChange], [AsyncStream<[TextChange]>.Continuation]) = lock.withLock {
            let b = pending; pending = []; scheduled = false
            return (b, Array(continuations.values))
        }
        guard !batch.isEmpty else { return }
        for cont in conts { cont.yield(batch) }
    }

    public var stream: AsyncStream<[TextChange]> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock { continuations[key] = cont }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations.removeValue(forKey: key) }
            }
        }
    }
}

extension Editor {
    public func applyEdit(_ edits: [EditCommand], provenance: Provenance = .user,
                          undoName: String? = nil,
                          emittingTo stream: TextChangeStream) async throws {
        let label = undoName ?? (provenance == .user ? "Edit" : "Programmatic Edit")
        let before = selections.items
        let after = before // keep selections unchanged for programmatic edits
        try await applyCompound(edits, label: label, finalSelections: after)
        for e in edits {
            stream.yield(TextChange(range: e.range, insertedLength: e.insertedBytes.count, provenance: provenance))
        }
    }
}
