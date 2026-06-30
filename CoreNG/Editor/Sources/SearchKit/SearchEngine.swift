import BufferKit
import Foundation

public actor SearchEngine: MatchProvider {
    private let buffer: DocumentBuffer
    private var scanTask: Task<Void, Never>?
    public private(set) var matchCount = 0

    public struct Metrics: Sendable {
        public var firstMatchAt: DispatchTime?
        public var finishedAt: DispatchTime?
    }
    private(set) var metrics = Metrics()

    init(buffer: DocumentBuffer) {
        self.buffer = buffer
    }

    func start(_ query: SearchQuery) -> AsyncStream<Match> {
        scanTask?.cancel()
        matchCount = 0
        metrics = Metrics()
        let (stream, cont) = AsyncStream<Match>.makeStream()
        let t = Task { await self.scan(query, cont) }
        scanTask = t
        cont.onTermination = { _ in t.cancel() }
        return stream
    }

    public nonisolated func stream() -> AsyncStream<Match> {
        // MatchProvider conformance: stream from a no-op empty query.
        // Callers should use start(_:) directly for real searches.
        let (s, cont) = AsyncStream<Match>.makeStream()
        cont.finish()
        return s
    }

    private func scan(_ q: SearchQuery, _ cont: AsyncStream<Match>.Continuation) async {
        guard !q.pattern.isEmpty else { cont.finish(); return }
        let total = await buffer.byteLength
        let needle = Array(q.pattern.utf8)
        let overlap = q.usesLiteralPath ? max(needle.count, 1) : max(needle.count, 64 << 10)
        let planner = ChunkPlanner(chunkSize: 4 << 20, overlap: overlap)
        for w in planner.windows(totalBytes: total, scope: q.options.scope) {
            if Task.isCancelled { break }
            let bytes: [UInt8]
            do {
                bytes = try await buffer.read(byteRange: w.start ..< (w.start + w.len))
            } catch {
                break
            }
            let found: [Match] = q.usesLiteralPath
                ? LiteralScanner.scan(bytes, window: w, needle: needle, options: q.options)
                : RegexScanner.scan(bytes, window: w, query: q)
            for m in found where m.range.lowerBound < w.ownedEnd {
                if Task.isCancelled { break }
                if metrics.firstMatchAt == nil { metrics.firstMatchAt = .now() }
                matchCount += 1
                cont.yield(m)
            }
            if Task.isCancelled { break }
        }
        metrics.finishedAt = .now()
        cont.finish()
    }
}
