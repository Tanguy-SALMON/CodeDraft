import BufferKit

public struct EditCommand: Sendable {
    public let range: Range<Int>
    public let removedBytes: [UInt8]
    public let insertedBytes: [UInt8]
    public let timestamp: ContinuousClock.Instant

    public init(range: Range<Int>, removedBytes: [UInt8], insertedBytes: [UInt8], timestamp: ContinuousClock.Instant) {
        self.range = range
        self.removedBytes = removedBytes
        self.insertedBytes = insertedBytes
        self.timestamp = timestamp
    }

    public var insertedRange: Range<Int> { range.lowerBound ..< range.lowerBound + insertedBytes.count }
    public var byteDelta: Int { insertedBytes.count - removedBytes.count }

    public static func inverse(_ c: EditCommand) -> EditCommand {
        EditCommand(range: c.insertedRange, removedBytes: c.insertedBytes, insertedBytes: c.removedBytes, timestamp: c.timestamp)
    }
}

public struct CompoundCommand: Sendable {
    public var parts: [EditCommand]
    public let label: String
    public var selectionsBefore: [Selection]
    public var selectionsAfter: [Selection]
    public var coalescable: Bool

    public init(parts: [EditCommand], label: String, selectionsBefore: [Selection], selectionsAfter: [Selection], coalescable: Bool = false) {
        self.parts = parts
        self.label = label
        self.selectionsBefore = selectionsBefore
        self.selectionsAfter = selectionsAfter
        self.coalescable = coalescable
    }
}

// Apply/undo helpers — called from within EditSession which is @MainActor.
// DocumentBuffer is an actor; its methods are synchronous (non-async) but actor-isolated.
// We call them inside the actor's context by dispatching to the buffer actor.
// Forward apply: part ranges are in ORIGINAL coordinates, which is exactly the
// coordinate space applyBatch resolves in a single pass — so the whole compound
// (1 part for typing, N parts for a replace-all) is ONE buffer mutation, not N
// actor hops. (Per-part looping made undo-after-replace-all O(n²).)
func applyCompoundCmd(_ cmd: CompoundCommand, to buffer: DocumentBuffer,
                      ifRevision expectedRevision: UInt64? = nil) async throws {
    guard !cmd.parts.isEmpty else { return }
    let edits = cmd.parts.map { Edit(range: $0.range, replacement: $0.insertedBytes) }
    if let expectedRevision {
        try await buffer.applyBatch(edits, ifRevision: expectedRevision)
    } else {
        try await buffer.applyBatch(edits)
    }
}

func undoCompoundCmd(_ cmd: CompoundCommand, to buffer: DocumentBuffer) async throws {
    guard !cmd.parts.isEmpty else { return }
    // Inverse ranges must all be valid SIMULTANEOUSLY in the post-apply buffer.
    // insertedRange uses each part's original lowerBound, so accumulate the byte
    // delta of all lower parts to get the true post-apply position of each part.
    let ordered = cmd.parts.sorted { $0.range.lowerBound < $1.range.lowerBound }
    var shift = 0
    var edits: [Edit] = []
    edits.reserveCapacity(ordered.count)
    for p in ordered {
        let lo = p.range.lowerBound + shift
        edits.append(Edit(range: lo ..< lo + p.insertedBytes.count, replacement: p.removedBytes))
        shift += p.byteDelta
    }
    try await buffer.applyBatch(edits)
}
