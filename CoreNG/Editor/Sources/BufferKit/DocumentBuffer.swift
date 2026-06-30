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
    private var _isFullyIndexed: Bool
    private var indexTask: Task<Void, Never>?
    private var progressContinuations: [AsyncStream<IndexProgress>.Continuation] = []

    public init(url: URL) throws {
        let backing = try OriginalBacking(url: url)
        self.table = PieceTable(original: backing)
        self._isFullyIndexed = backing.count == 0
        if backing.count > 0 {
            // indexTask is started after init via a separate call; actor init can't reference self
            // We'll trigger indexing lazily.
        }
    }

    public static func empty() -> DocumentBuffer {
        return DocumentBuffer()
    }

    private init() {
        self.table = PieceTable(empty: ())
        self._isFullyIndexed = true
    }

    // Must be called after init(url:) to kick off background indexing.
    // Since actor init can't call async, callers invoke this.
    // But since DocumentBuffer is an actor, we provide a nonisolated entry point.
    public nonisolated func startIndexing() {
        Task { await self._startIndexing() }
    }

    private func _startIndexing() {
        guard !_isFullyIndexed else { return }
        indexTask = Task {
            let chunkSize = 4 * 1024 * 1024
            let total = await self.table.original.count
            var offset = 0
            var totalNL = 0
            while offset < total {
                let end = min(offset + chunkSize, total)
                let nl = await self.table.original.newlineCount(in: offset ..< end)
                totalNL += nl
                offset = end
                let progress = IndexProgress(indexedBytes: offset, indexedNewlines: totalNL, done: offset >= total)
                await self.sendProgress(progress)
                if Task.isCancelled { break }
            }
            await self.completeIndexing(totalNL)
        }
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

    public var lineCount: Int { table.lineCount }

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
        let start = table.byteOffset(ofLine: lineRange.lowerBound)
        let end = lineRange.upperBound < table.lineCount
            ? table.byteOffset(ofLine: lineRange.upperBound)
            : table.byteLength
        return table.readRange(start ..< end)
    }

    public func readStringForLines(_ lineRange: Range<Int>) async throws -> String {
        let bytes = try await read(lineRange: lineRange)
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    public func insert(_ bytes: [UInt8], at byteOffset: Int) throws {
        try table.insert(bytes, at: byteOffset)
    }

    public func insert(_ string: String, at byteOffset: Int) throws {
        try table.insert(Array(string.utf8), at: byteOffset)
    }

    public func delete(_ byteRange: Range<Int>) throws {
        try table.delete(byteRange)
    }

    public func applyBatch(_ edits: [Edit]) throws {
        // Use single-pass batch apply (O(n_pieces + k_edits)) for efficiency.
        try table.applyBatchEdits(edits)
    }

    public func lineColumn(atByteOffset offset: Int) -> LineColumn {
        table.lineColumn(atByteOffset: offset)
    }

    public func byteOffset(of lineColumn: LineColumn) -> Int {
        table.byteOffset(of: lineColumn)
    }

    public func byteOffset(ofLineStart line: Int) -> Int {
        table.byteOffset(ofLine: line - 1)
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
