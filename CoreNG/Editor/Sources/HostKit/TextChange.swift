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

    /// Build a change from an AppKit character edit: a UTF-16 edited range in the *new* text
    /// plus the previous total UTF-8 byte length. Converts to UTF-8 byte offsets (the buffer's
    /// coordinate space) — surrogate-safe on the valid ranges AppKit reports — and derives the
    /// removed-byte count from the net delta, so no copy of the old string is needed.
    /// Returns the change and the new total byte length (feed it back as `previousByteLength`).
    public static func fromEditedRange(newText: String,
                                       editedLocation: Int,
                                       editedLength: Int,
                                       previousByteLength: Int,
                                       provenance: Provenance = .user)
        -> (change: TextChange, newByteLength: Int) {
        let ns = newText as NSString
        let loc = min(max(0, editedLocation), ns.length)
        let len = min(max(0, editedLength), ns.length - loc)
        let startByte = ns.substring(to: loc).utf8.count
        let insertedBytes = ns.substring(with: NSRange(location: loc, length: len)).utf8.count
        let newByteLength = newText.utf8.count
        let removedBytes = max(0, previousByteLength - newByteLength + insertedBytes)
        let change = TextChange(range: startByte..<(startByte + removedBytes),
                                insertedLength: insertedBytes, provenance: provenance)
        return (change, newByteLength)
    }
}

public final class TextChangeStream: Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var pending: [TextChange] = []
    private nonisolated(unsafe) var continuations: [UUID: AsyncStream<[TextChange]>.Continuation] = [:]
    private nonisolated(unsafe) var scheduled = false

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
                          ifRevision expectedRevision: UInt64? = nil,
                          emittingTo stream: TextChangeStream) async throws {
        let label = undoName ?? (provenance == .user ? "Edit" : "Programmatic Edit")
        let before = selections.items
        let after = before // keep selections unchanged for programmatic edits
        try await applyCompound(edits, label: label, finalSelections: after, ifRevision: expectedRevision)
        for e in edits {
            stream.yield(TextChange(range: e.range, insertedLength: e.insertedBytes.count, provenance: provenance))
        }
    }
}
