import BufferKit

/// Whether highlighting is active and at what granularity.
public enum HighlightMode: Sendable {
    /// Highlight the entire document (≤ 5 MB).
    case full
    /// Only highlight bytes that are currently visible (5–50 MB).
    case visibleOnly
    /// Highlighting is disabled — document is too large (> 50 MB).
    case disabled
}

/// Top-level controller that bridges the `HighlightEngine` to a `HighlightSink`.
///
/// Manages:
///   - Mode selection based on document size (PRP-10 adaptive engine hook via `setMode(_:)`)
///   - Theme hot-swap without re-lexing
///   - Scroll-driven visible-range updates
///   - Edit-driven incremental re-highlighting
///
/// Thread safety: uses `@unchecked Sendable` because `engine` is an actor
/// (its mutations are serialised) and `pump` / `sink` are written only from
/// async contexts that synchronise through the engine actor.
public final class HighlightController: @unchecked Sendable {

    // MARK: — Thresholds

    public static let visibleOnlyThreshold = 5 * 1024 * 1024   // 5 MB
    public static let disabledThreshold   = 50 * 1024 * 1024   // 50 MB

    // MARK: — State

    private var mode: HighlightMode
    private var theme: Theme
    private let engine: HighlightEngine
    private var cachedSpans: [HighlightSpan] = []
    private weak var sink: (any HighlightSink)?
    private var pump: Task<Void, Never>?

    // MARK: — Init

    public init(language: Language, buffer: DocumentBuffer, theme: Theme) async throws {
        let byteLen = await buffer.byteLength
        self.mode = Self.defaultMode(forByteCount: byteLen)
        self.theme = theme
        self.engine = await HighlightEngine(language: language, buffer: buffer)
    }

    // MARK: — Public API

    /// Start consuming span emissions and forwarding them to `sink`.
    public func start(sink: any HighlightSink, visible: Range<Int>) async {
        self.sink = sink
        guard mode != .disabled else { return }

        // Cancel any existing pump
        pump?.cancel()
        let capturedTheme = theme
        let capturedSink = sink

        pump = Task { [weak self] in
            guard let self = self else { return }
            let stream = await self.engine.spans
            for await spans in stream {
                if Task.isCancelled { break }
                let currentTheme = capturedTheme
                let merged = spans
                // Store in cache
                Task { @MainActor in
                    capturedSink.apply(spans: merged, theme: currentTheme)
                }
            }
        }

        await engine.highlight(visible: visible, fullScan: mode == .full)
    }

    /// Notify the engine of a byte-level edit and re-highlight.
    public func notifyEdit(
        startByte: Int,
        oldEndByte: Int,
        newEndByte: Int,
        visible: Range<Int>
    ) async {
        guard mode != .disabled else { return }
        await engine.applyEdit(
            startByte: startByte,
            oldEndByte: oldEndByte,
            newEndByte: newEndByte,
            visible: visible
        )
    }

    /// Called when the user scrolls so the visible range changes.
    public func scrolled(visible: Range<Int>) async {
        guard mode == .visibleOnly else { return }
        // Lex any part of the newly-visible range not covered yet (see `highlight(fullScan:)` —
        // `.visibleOnly` never gets a full-document pass, so this is how new regions light up).
        await engine.reemitCached(visible: visible, lexingGaps: true)
    }

    // MARK: — Mode / Theme seams (PRP-10)

    /// Override the highlight mode (called by ProfileKit's adaptive engine).
    public func setMode(_ m: HighlightMode) {
        mode = m
    }

    /// Switch the theme. Re-emits cached spans without re-lexing.
    public func setTheme(_ t: Theme) {
        theme = t
        Task { [weak self] in
            guard let self = self else { return }
            // Emit a full re-render using the existing spans (no re-lex)
            await self.engine.reemitCached(visible: 0 ..< Int.max)
        }
    }

    // MARK: — Degradation helper

    /// Derive the default mode from the document's byte count.
    public static func defaultMode(forByteCount n: Int) -> HighlightMode {
        if n >= disabledThreshold   { return .disabled }
        if n >= visibleOnlyThreshold { return .visibleOnly }
        return .full
    }

    // Instance wrapper so tests can call it on an instance.
    func defaultMode(forByteCount n: Int) -> HighlightMode {
        Self.defaultMode(forByteCount: n)
    }
}
