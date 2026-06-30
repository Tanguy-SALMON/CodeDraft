import BufferKit

/// Background actor that owns the lexing state and incremental span cache.
///
/// Responsibilities:
///   - Read bytes from `DocumentBuffer` on demand
///   - Drive the `Highlighter` (full or incremental)
///   - Maintain `cachedSpans` as the running source-of-truth
///   - Emit `[HighlightSpan]` updates to consumers via `spans` AsyncStream
public actor HighlightEngine {

    // MARK: — State

    private let lexer: any Highlighter
    private let buffer: DocumentBuffer
    private var cachedBytes: [UInt8] = []
    private var cachedSpans: [HighlightSpan] = []

    // MARK: — Streams

    public let spans: AsyncStream<[HighlightSpan]>
    private let emit: AsyncStream<[HighlightSpan]>.Continuation

    // MARK: — Init

    public init(language: Language, buffer: DocumentBuffer) async {
        self.lexer = makeHighlighter(for: language)
        self.buffer = buffer
        let (stream, cont) = AsyncStream<[HighlightSpan]>.makeStream()
        self.spans = stream
        self.emit = cont
        // Pre-load all bytes into cache (safe for the sizes HighlightController allows)
        let byteLen = await buffer.byteLength
        if byteLen > 0, let bytes = try? await buffer.read(byteRange: 0 ..< byteLen) {
            self.cachedBytes = bytes
        }
    }

    // MARK: — Full highlight

    /// Tokenise visible bytes first, emit, then backfill the rest in one shot.
    public func highlight(visible: Range<Int>) async {
        guard !cachedBytes.isEmpty else {
            emit.yield([])
            return
        }
        let total = cachedBytes.count

        // 1. Tokenise the visible region
        let safeVisible = clamp(visible, to: 0 ..< total)
        let visibleSpans = lexer.tokenizeRange(cachedBytes, range: safeVisible)
        emit.yield(visibleSpans)

        // 2. Full tokenisation in one pass (fast enough for ≤ 5 MB files)
        let all = lexer.tokenize(cachedBytes)
        cachedSpans = all
        emit.yield(all)
    }

    // MARK: — Incremental update

    /// Apply a byte-level edit, re-lex the affected region, update cachedSpans,
    /// and emit updated spans covering at least the visible range.
    public func applyEdit(
        startByte: Int,
        oldEndByte: Int,
        newEndByte: Int,
        visible: Range<Int>
    ) async {
        // 1. Refresh cached bytes from buffer
        let byteLen = await buffer.byteLength
        if byteLen > 0, let bytes = try? await buffer.read(byteRange: 0 ..< byteLen) {
            cachedBytes = bytes
        } else {
            cachedBytes = []
        }
        guard !cachedBytes.isEmpty else {
            cachedSpans = []
            emit.yield([])
            return
        }

        let total = cachedBytes.count

        // 2. Determine affected byte range in the new text
        let affectedRange = startByte ..< min(newEndByte, total)
        let safeAffected = affectedRange.isEmpty ? (startByte ..< min(startByte + 1, total)) : affectedRange

        // 3. Re-tokenise the affected region (expandRange handles line boundaries + lookback)
        let newSpans = lexer.tokenizeRange(cachedBytes, range: safeAffected)

        // 4. Merge: remove old spans that fall in [startByte, max(oldEndByte, newEndByte)),
        //    shift surviving spans, insert new spans.
        let delta = newEndByte - oldEndByte
        let oldAffectedUpper = max(oldEndByte, newEndByte)
        let expandedLo = safeAffected.lowerBound
        let expandedHi = newSpans.last.map { $0.range.upperBound } ?? safeAffected.upperBound

        var merged: [HighlightSpan] = []
        merged.reserveCapacity(cachedSpans.count + newSpans.count)

        for span in cachedSpans {
            if span.range.upperBound <= expandedLo {
                // Before affected — keep as-is
                merged.append(span)
            } else if span.range.lowerBound >= oldAffectedUpper {
                // After affected — shift by delta
                let newLo = span.range.lowerBound + delta
                let newHi = span.range.upperBound + delta
                if newLo < newHi && newLo >= 0 {
                    merged.append(HighlightSpan(range: newLo ..< newHi, token: span.token))
                }
            }
            // Within affected — discard
        }

        // Insert new spans
        merged.append(contentsOf: newSpans)
        merged.sort { $0.range.lowerBound < $1.range.lowerBound }
        cachedSpans = merged

        // 5. Emit spans that cover the visible range
        let safeVisible = clamp(visible, to: 0 ..< total)
        let visibleSpans = cachedSpans.filter { $0.range.overlaps(safeVisible) }
        emit.yield(visibleSpans)
    }

    // MARK: — Theme switch (no re-lex)

    /// Re-emit the cached spans for the visible range without re-lexing.
    /// Called when only the theme has changed.
    public func reemitCached(visible: Range<Int>) async {
        guard !cachedSpans.isEmpty else { emit.yield([]); return }
        let total = cachedBytes.count
        guard total > 0 else { emit.yield([]); return }
        let safeVisible = clamp(visible, to: 0 ..< total)
        let visibleSpans = cachedSpans.filter { $0.range.overlaps(safeVisible) }
        emit.yield(visibleSpans)
    }

    // MARK: — Private helpers

    private func clamp(_ range: Range<Int>, to bounds: Range<Int>) -> Range<Int> {
        let lo = max(range.lowerBound, bounds.lowerBound)
        let hi = min(range.upperBound, bounds.upperBound)
        return lo < hi ? lo ..< hi : bounds.lowerBound ..< bounds.lowerBound
    }
}
