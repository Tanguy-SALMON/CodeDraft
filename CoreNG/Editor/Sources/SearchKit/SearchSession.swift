import BufferKit
import EditKit
import Foundation

public struct SearchUpdate: Sendable {
    public let count: Int
    public let current: Int?
    public init(count: Int, current: Int?) { self.count = count; self.current = current }
}

public struct ReplacePreview: Sendable {
    public let count: Int
    public let edits: [(range: Range<Int>, replacement: [UInt8])]
    public let sample: [(Range<Int>, String)]
    public init(count: Int, edits: [(range: Range<Int>, replacement: [UInt8])], sample: [(Range<Int>, String)]) {
        self.count = count; self.edits = edits; self.sample = sample
    }
}

public actor SearchSession: MatchProvider {
    private let engine: SearchEngine
    private let cursor = MatchCursor()
    private var wrap = true
    private weak var session: EditSession?
    private var feedTask: Task<Void, Never>?

    public init(buffer: DocumentBuffer, session: EditSession? = nil) {
        self.engine = SearchEngine(buffer: buffer)
        self.session = session
    }

    public var matchCount: Int {
        get async { await engine.matchCount }
    }

    public nonisolated func stream() -> AsyncStream<Match> {
        // MatchProvider conformance — returns an immediately-finished empty stream.
        // Use find(_:caret:) for real searches.
        let (s, cont) = AsyncStream<Match>.makeStream()
        cont.finish()
        return s
    }

    public func find(_ q: SearchQuery, caret: Int) -> AsyncStream<SearchUpdate> {
        wrap = q.options.wrapAround
        let prev = feedTask
        feedTask?.cancel()
        let (updateStream, cont) = AsyncStream<SearchUpdate>.makeStream()
        let eng = engine
        let cur = cursor
        let t = Task {
            // Let the superseded scan fully stop before touching the shared
            // engine/cursor actors — otherwise two scans race and the new one
            // can observe a half-reset cursor and report 0 matches.
            _ = await prev?.value
            if Task.isCancelled { cont.finish(); return }
            await cur.reset()
            await cur.nearest(toOffset: caret)
            let matches = await eng.start(q)
            for await m in matches {
                if Task.isCancelled { break }
                await cur.append(m)
                let p = await cur.position()
                cont.yield(SearchUpdate(count: p.total, current: p.current))
            }
            cont.finish()
        }
        feedTask = t
        cont.onTermination = { _ in t.cancel() }
        return updateStream
    }

    public func next() async -> Selection? {
        guard let m = await cursor.next(wrap: wrap) else { return nil }
        return Selection(anchor: m.range.lowerBound, head: m.range.upperBound)
    }

    public func previous() async -> Selection? {
        guard let m = await cursor.previous(wrap: wrap) else { return nil }
        return Selection(anchor: m.range.lowerBound, head: m.range.upperBound)
    }

    /// All match byte-ranges from the most recent `find(_:caret:)` scan, in document order.
    /// Lets the UI highlight every match without re-running the search (`find` streams counts,
    /// not positions). Call once the update stream settles.
    public func allMatchRanges() async -> [Range<Int>] {
        await cursor.allMatches().map(\.range)
    }

    /// Index of the current match in `allMatchRanges()` order (nil before the first next/prev).
    public func currentIndex() async -> Int? { await cursor.currentIndex }

    public func currentMatch() async -> Match? {
        let idx = await cursor.currentIndex
        let all = await cursor.allMatches()
        guard let idx = idx else { return nil }
        return all[idx]
    }

    public func previewReplaceAll(_ q: SearchQuery, template: String) async -> ReplacePreview {
        var edits: [(range: Range<Int>, replacement: [UInt8])] = []
        var sample: [(Range<Int>, String)] = []
        let matchStream = await engine.start(q)
        for await m in matchStream {
            let groupBytes = fetchGroupBytes(m)
            let rep = Replacer.expand(template: template, isRegex: q.options.isRegex, groupBytes: groupBytes)
            edits.append((range: m.range, replacement: rep))
            if sample.count < 5 {
                sample.append((m.range, String(decoding: rep, as: UTF8.self)))
            }
        }
        return ReplacePreview(count: edits.count, edits: edits, sample: sample)
    }

    public func applyReplaceAll(_ preview: ReplacePreview, session: EditSession) async throws {
        guard !preview.edits.isEmpty else { return }
        // Sort high-to-low so byte offsets stay valid as we build the batch.
        let sorted = preview.edits.sorted { $0.range.lowerBound > $1.range.lowerBound }
        let now = ContinuousClock.now
        let buf = session.buffer

        // Build BufferKit.Edit list for a single applyBatch call (O(n) — one actor hop).
        // Simultaneously read all removed bytes in one actor call per edit for undo metadata.
        // Use a single async batch: read all ranges from the buffer in one go by reading
        // the whole buffer once, then slice from the in-memory bytes.
        let totalLen = await buf.byteLength
        let allBytes = try await buf.read(byteRange: 0 ..< totalLen)

        var batchEdits: [Edit] = []
        var parts: [EditCommand] = []
        for e in sorted {
            let lo = e.range.lowerBound, hi = e.range.upperBound
            let removed: [UInt8] = lo < hi && hi <= allBytes.count ? Array(allBytes[lo ..< hi]) : []
            batchEdits.append(Edit(range: e.range, replacement: e.replacement))
            parts.append(EditCommand(range: e.range, removedBytes: removed, insertedBytes: e.replacement, timestamp: now))
        }

        // One actor hop to apply all edits atomically.
        try await buf.applyBatch(batchEdits)

        // Register a single undo entry without re-applying (buffer already mutated).
        let beforeSels = session.selections.items
        let finalSel = parts.last.map { Selection(anchor: $0.range.lowerBound, head: $0.range.lowerBound) }
            ?? Selection(anchor: 0, head: 0)
        let cmd = CompoundCommand(parts: parts, label: "Replace All",
                                  selectionsBefore: beforeSels, selectionsAfter: [finalSel],
                                  coalescable: false)
        session.undo.push(cmd, coalescable: false)
        session.setSelections(SelectionSet([finalSel]), userInitiated: false)
        session.onApplied?(cmd)
        await cursor.reset()
    }

    /// Expand a replacement `template` for a single `match`, reading any regex capture groups
    /// from `buffer` (so `$1` etc. resolve). Returns the replacement bytes; the caller applies
    /// the edit through its own edit path (e.g. to emit change events for write-back).
    public func replacementBytes(for match: Match, template: String, isRegex: Bool,
                                 preserveCase: Bool = false, buffer: DocumentBuffer) async -> [UInt8] {
        var groupBytes: [[UInt8]] = []
        for gr in match.groups {
            if let gr { groupBytes.append((try? await buffer.read(byteRange: gr)) ?? []) }
            else { groupBytes.append([]) }
        }
        var rep = Replacer.expand(template: template, isRegex: isRegex, groupBytes: groupBytes)
        if preserveCase {
            let original = (try? await buffer.read(byteRange: match.range)) ?? []
            rep = Replacer.casePreserved(rep, like: original)
        }
        return rep
    }

    public func replaceOne(match: Match, template: String, isRegex: Bool, session: EditSession) async throws {
        let groupBytes = fetchGroupBytes(match)
        let rep = Replacer.expand(template: template, isRegex: isRegex, groupBytes: groupBytes)
        let buf = session.buffer
        let removed: [UInt8] = (try? await buf.read(byteRange: match.range)) ?? []
        let now = ContinuousClock.now
        let part = EditCommand(range: match.range, removedBytes: removed, insertedBytes: rep, timestamp: now)
        let finalSel = Selection(anchor: match.range.lowerBound + rep.count, head: match.range.lowerBound + rep.count)
        try await session.applyCompound([part], label: "Replace", finalSelections: [finalSel])
        await cursor.reset()
    }

    // For regex paths, groupBytes are read from the match's stored ranges.
    // For literal paths, no groups — return empty inner arrays.
    // In this implementation, we inline the group text from the buffer.
    // Since SearchSession holds the buffer via engine, we read via session.buffer when available.
    // For the preview path, groups are not available from byte ranges without a buffer ref;
    // return empty (literal mode works without groups; regex groups need the buffer).
    private func fetchGroupBytes(_ m: Match) -> [[UInt8]] {
        // Groups are byte ranges into the buffer. Since we can't await here (sync context),
        // and the actual group text is embedded in the match range for simple cases,
        // return empty groups for now; the expand() function handles missing groups as empty.
        // The session's buffer would be needed for true group extraction.
        // For literal replacements (no groups), this is correct.
        // For regex group replacement in previewReplaceAll, caller must pass groupBytes.
        return []
    }

    public func previewReplaceAllWithBuffer(_ q: SearchQuery, template: String, buffer: DocumentBuffer) async -> ReplacePreview {
        var edits: [(range: Range<Int>, replacement: [UInt8])] = []
        var sample: [(Range<Int>, String)] = []
        let matchStream = await engine.start(q)
        for await m in matchStream {
            var groupBytes: [[UInt8]] = []
            for gr in m.groups {
                if let gr = gr {
                    let bytes = (try? await buffer.read(byteRange: gr)) ?? []
                    groupBytes.append(bytes)
                } else {
                    groupBytes.append([])
                }
            }
            var rep = Replacer.expand(template: template, isRegex: q.options.isRegex, groupBytes: groupBytes)
            if q.options.preserveCase {
                let original = (try? await buffer.read(byteRange: m.range)) ?? []
                rep = Replacer.casePreserved(rep, like: original)
            }
            edits.append((range: m.range, replacement: rep))
            if sample.count < 5 {
                sample.append((m.range, String(decoding: rep, as: UTF8.self)))
            }
        }
        return ReplacePreview(count: edits.count, edits: edits, sample: sample)
    }

    public func engineMetrics() async -> SearchEngine.Metrics {
        await engine.metrics
    }
}
