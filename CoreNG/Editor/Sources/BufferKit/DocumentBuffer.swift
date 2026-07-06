import Foundation

public struct Edit {
    public var range: Range<Int>
    public var replacement: [UInt8]
    public init(range: Range<Int>, replacement: [UInt8]) {
        self.range = range
        self.replacement = replacement
    }
}

public struct IndexProgress {
    public var indexedBytes: Int
    public var indexedNewlines: Int
    public var done: Bool
}

public actor DocumentBuffer {
    private var table: PieceTable

    /// Monotonic mutation counter — bumped once per applied edit (typing mirror, feature edits,
    /// undo/redo alike). A multi-step feature op captures it before its reads and passes it back
    /// via `applyBatch(_:ifRevision:)` so a concurrent edit that shifted the buffer underneath it
    /// is caught atomically. Reading/bumping a `UInt64` is O(1) and off every hot path.
    public private(set) var revision: UInt64 = 0

    private var _isFullyIndexed: Bool
    private var indexTask: Task<Void, Never>?
    private var progressContinuations: [AsyncStream<IndexProgress>.Continuation] = []

    /// When the document is a single unedited original piece (the huge-file view case), line
    /// navigation is answered DIRECTLY from the mmap'd backing's sparse index — which works with
    /// a partially-built index. This is what lets a multi-GB file be scrolled while it is still
    /// indexing. The first edit finalizes the index and switches to the piece-tree path.
    private var directBacking: Bool

    /// Bytes indexed per background step. Small enough to yield often (keep the actor responsive),
    /// large enough that `memchr` dominates the per-step overhead.
    private static let indexChunkBytes = 32 * 1024 * 1024

    /// Bytes scanned synchronously at open to seed a realistic line-count estimate (sub-ms via
    /// `memchr`). Without this the estimate is 1 line and range reads run to EOF.
    private static let seedBytes = 4 * 1024 * 1024

    public init(url: URL) throws {
        let backing = try OriginalBacking(url: url)
        self.table = PieceTable(original: backing)
        self._isFullyIndexed = backing.count == 0
        self.directBacking = backing.count > 0
        if directBacking {
            // Seed the sparse index from the file's head so `estimatedLineCount` and top-of-file
            // line lookups are correct immediately; the rest indexes in the background.
            table.indexOriginalChunk(maxBytes: Self.seedBytes)
            if table.original.isIndexed { completeSeedIndexing() }
        }
    }

    /// The seed covered the whole (small-ish) file — finalize now so the tree path is valid too.
    private func completeSeedIndexing() {
        table.finalizeNewlines(table.original.totalNewlines)
        _isFullyIndexed = true
    }

    public static func empty() -> DocumentBuffer {
        return DocumentBuffer()
    }

    private init() {
        self.table = PieceTable(empty: ())
        self._isFullyIndexed = true
        self.directBacking = false
    }

    // Must be called after init(url:) to kick off background indexing.
    // Since actor init can't call async, callers invoke this.
    // But since DocumentBuffer is an actor, we provide a nonisolated entry point.
    public nonisolated func startIndexing() {
        Task { await self._startIndexing() }
    }

    private func _startIndexing() {
        guard !_isFullyIndexed else { return }
        indexTask = Task { await self.incrementalIndex() }
    }

    /// Build the sparse index in background chunks, yielding between each so queued reads (the
    /// visible viewport) run immediately. Progress is published per chunk so the UI can grow the
    /// scrollbar as the (estimated → exact) line count refines. `memchr` keeps each chunk cheap;
    /// the cost is dominated by faulting the file's pages from disk, which now happens lazily
    /// without ever blocking the first paint.
    private func incrementalIndex() async {
        while !table.original.isIndexed {
            if Task.isCancelled { return }
            let done = table.indexOriginalChunk(maxBytes: Self.indexChunkBytes)
            sendProgress(IndexProgress(indexedBytes: table.original.indexedBytes,
                                       indexedNewlines: table.original.totalNewlines, done: done))
            if done { break }
            await Task.yield()
        }
        completeIndexing(table.original.totalNewlines)
    }

    /// Finish any remaining index synchronously (used before the first edit, so the piece-tree
    /// line math is valid once we leave direct-backing mode).
    private func ensureFullyIndexed() {
        guard !_isFullyIndexed else { return }
        indexTask?.cancel()
        table.buildOriginalIndex()
        completeIndexing(table.original.totalNewlines)
    }

    private func sendProgress(_ p: IndexProgress) {
        for c in progressContinuations { c.yield(p) }
    }

    private func completeIndexing(_ totalNL: Int) {
        table.finalizeNewlines(totalNL)
        _isFullyIndexed = true
        let done = IndexProgress(indexedBytes: table.byteLength, indexedNewlines: totalNL, done: true)
        for c in progressContinuations {
            c.yield(done)
            c.finish()
        }
        progressContinuations.removeAll()
    }

    public var byteLength: Int { table.byteLength }

    public var lineCount: Int {
        // Direct mode: exact once indexed, else an estimate that refines as indexing proceeds
        // (so the scrollbar exists immediately instead of waiting for a full scan).
        if directBacking && !_isFullyIndexed { return table.original.estimatedLineCount }
        return table.lineCount
    }

    /// 0-based line → byte offset, via the backing's sparse index (direct mode) or the tree.
    private func lineStartOffset(_ line: Int) -> Int {
        directBacking ? table.original.offset(ofLine: line) : table.byteOffset(ofLine: line)
    }

    public var isFullyIndexed: Bool { _isFullyIndexed }

    public func progress() -> AsyncStream<IndexProgress> {
        let (stream, continuation) = AsyncStream<IndexProgress>.makeStream()
        if _isFullyIndexed {
            let p = IndexProgress(indexedBytes: table.byteLength, indexedNewlines: table.lineCount - 1, done: true)
            continuation.yield(p)
            continuation.finish()
        } else {
            progressContinuations.append(continuation)
            if indexTask == nil {
                _startIndexing()
            }
        }
        return stream
    }

    public func read(byteRange: Range<Int>) async throws -> [UInt8] {
        guard byteRange.lowerBound >= 0 && byteRange.upperBound <= table.byteLength else {
            throw BufferError.rangeOutOfBounds(byteRange)
        }
        return table.readRange(byteRange)
    }

    public func readString(byteRange: Range<Int>) async throws -> String {
        let bytes = try await read(byteRange: byteRange)
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    public func read(lineRange: Range<Int>) async throws -> [UInt8] {
        let start = lineStartOffset(lineRange.lowerBound)
        let end = lineRange.upperBound < lineCount
            ? lineStartOffset(lineRange.upperBound)
            : table.byteLength
        guard start <= end else { return [] }
        return table.readRange(start ..< end)
    }

    public func readStringForLines(_ lineRange: Range<Int>) async throws -> String {
        let bytes = try await read(lineRange: lineRange)
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    /// Before mutating, the piece-tree line counts must be valid: finish indexing and leave
    /// direct-backing mode. Editing a multi-GB file is rare; by then indexing is usually done.
    private func prepareForEdit() {
        guard directBacking else { return }
        ensureFullyIndexed()
        directBacking = false
    }

    public func insert(_ bytes: [UInt8], at byteOffset: Int) throws {
        prepareForEdit()
        try table.insert(bytes, at: byteOffset)
        revision &+= 1
    }

    public func insert(_ string: String, at byteOffset: Int) throws {
        prepareForEdit()
        try table.insert(Array(string.utf8), at: byteOffset)
        revision &+= 1
    }

    public func delete(_ byteRange: Range<Int>) throws {
        prepareForEdit()
        try table.delete(byteRange)
        revision &+= 1
    }

    public func applyBatch(_ edits: [Edit]) throws {
        prepareForEdit()
        // Use single-pass batch apply (O(n_pieces + k_edits)) for efficiency.
        try table.applyBatchEdits(edits)
        revision &+= 1
    }

    /// Apply `edits` only if the buffer is still at `expectedRevision`; otherwise reject with
    /// `BufferError.staleRevision` and leave the buffer untouched. The check and the apply run
    /// as one actor-isolated step, so no edit can slip in between them. Used by multi-await
    /// feature ops (line ops, comment toggle, snippet insertion) whose ranges were computed
    /// from an earlier snapshot; ordinary typing/undo pass through the unguarded overload.
    public func applyBatch(_ edits: [Edit], ifRevision expectedRevision: UInt64) throws {
        guard revision == expectedRevision else { throw BufferError.staleRevision }
        try applyBatch(edits)
    }

    public func lineColumn(atByteOffset offset: Int) -> LineColumn {
        if directBacking {
            let nl = table.original.newlines(before: offset)
            return LineColumn(line: nl + 1, column: offset - table.original.offset(ofLine: nl))
        }
        return table.lineColumn(atByteOffset: offset)
    }

    public func byteOffset(of lineColumn: LineColumn) -> Int {
        lineStartOffset(lineColumn.line - 1) + lineColumn.column
    }

    public func byteOffset(ofLineStart line: Int) -> Int {
        lineStartOffset(line - 1)
    }

    public func graphemeStep(fromByteOffset offset: Int, by steps: Int) async -> Int {
        guard steps != 0 else { return offset }
        // Read a window: up to 4KB before/after for grapheme cluster walking
        let windowSize = max(4096, abs(steps) * 8)
        let lo = max(0, offset - windowSize)
        let hi = min(table.byteLength, offset + windowSize)
        guard lo < hi else { return offset }

        let bytes = table.readRange(lo ..< hi)
        let str = String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes.map { $0 < 0x80 ? $0 : 0x3F }, encoding: .utf8)
            ?? ""

        // Find where offset falls in str's utf8
        let localOffset = offset - lo
        let utf8 = str.utf8
        guard localOffset >= 0 && localOffset <= utf8.count else { return offset }

        let targetIdx = str.utf8.index(str.utf8.startIndex, offsetBy: min(localOffset, utf8.count))
        // Round to nearest character boundary
        let charIdx = str.utf8.index(targetIdx, offsetBy: 0)
        let charStart = str.utf8[..<charIdx].count

        // Walk by steps
        var idx = str.index(str.startIndex, offsetBy: 0)
        // find char at localOffset
        var byteAccum = 0
        for c in str {
            if byteAccum >= localOffset { break }
            byteAccum += c.utf8.count
            idx = str.index(after: idx)
        }

        if steps > 0 {
            var remaining = steps
            while remaining > 0 && idx < str.endIndex {
                idx = str.index(after: idx)
                remaining -= 1
            }
        } else {
            var remaining = -steps
            while remaining > 0 && idx > str.startIndex {
                idx = str.index(before: idx)
                remaining -= 1
            }
        }

        let newLocalOffset = str.utf8.distance(from: str.utf8.startIndex, to: idx.samePosition(in: str.utf8) ?? str.utf8.startIndex)
        return lo + newLocalOffset
    }
}
