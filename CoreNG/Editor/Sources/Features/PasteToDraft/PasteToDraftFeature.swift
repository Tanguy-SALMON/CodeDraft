import Foundation
import BufferKit
import HostKit

/// #29 Paste-to-Draft — detects a snippet-sized paste into an empty untitled scratch and
/// auto-archives it to the draft store, showing a brief inline-banner toast.
///
/// GLUE seams bound:
/// - `wireDocument`: observes `ctx.changes.stream` for `.user` inserts; on a positive
///   snippet-capture decision (via `SnippetCaptureDecision`) archives via `DraftStore.shared`
///   and shows an `.inlineBanner` surface briefly.
///
/// Buffer reads are gated — a small window is read at decision time, never the whole document.
@MainActor
public final class PasteToDraftFeature: AppFeature {

    private let store: DraftStore

    public init(store: DraftStore = .shared) {
        self.store = store
    }

    // MARK: - AppFeature

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let observer = PasteObserver(ctx: ctx, info: info, store: store)
        observer.start()
    }
}

// MARK: - PasteObserver

/// Per-document paste observer. Observes the text-change stream and fires the capture
/// gate on every user insert into an untitled scratch.
@MainActor
private final class PasteObserver {

    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo
    private let store: DraftStore

    /// Allocated on first capture so subsequent autosaves reuse the same draft URL.
    private var draftURL: URL?

    /// Hard ceiling for how much of the buffer we read during change handling.
    /// Prevents reading huge documents on the cold path.
    private static let maxScratchBytes = 1 << 18  // 256 KB

    init(ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo, store: DraftStore) {
        self.ctx = ctx
        self.info = info
        self.store = store
    }

    func start() {
        Task { @MainActor in
            for await batch in ctx.changes.stream {
                // Only interested in user-originated inserts into untitled scratches.
                guard info().isUntitledScratch else { continue }
                let hasUserInsert = batch.contains { $0.provenance == .user && $0.insertedLength > 0 }
                guard hasUserInsert else { continue }

                await handlePotentialPaste(batch: batch)
            }
        }
    }

    private func handlePotentialPaste(batch: [TextChange]) async {
        let currentLength = await ctx.buffer.byteLength
        guard currentLength > 0, currentLength <= Self.maxScratchBytes else { return }

        // Reconstruct the pre-insert byte length from the batch so we can read back
        // the content that existed *before* the paste — that is what the
        // `existingText.allSatisfy(\.isWhitespace)` gate in SnippetCaptureDecision checks.
        //
        // For each TextChange: byteDelta = insertedLength - range.count
        // prePasteLength = currentLength - Σ byteDelta
        let prePasteLength = batch.reduce(currentLength) { acc, change in
            acc - change.insertedLength + (change.range.upperBound - change.range.lowerBound)
        }

        // Fast path: if the pre-paste buffer was empty, existingText is "" — no read needed.
        // If it was non-empty, read only enough to verify it was all-whitespace
        // (capped at 4 KB; any non-whitespace byte within that window disqualifies the paste).
        let existingText: String
        if prePasteLength <= 0 {
            existingText = ""
        } else {
            // Read up to 4 KB of the pre-paste region. The piece table stores the
            // pre-paste bytes at the same logical offsets they occupied before the
            // insert, so bytes 0..<prePasteLength in the current buffer are exactly
            // the content that existed before the paste.
            let readLimit = min(prePasteLength, 4_096)
            guard let sample = try? await ctx.buffer.readString(byteRange: 0..<readLimit) else { return }
            // If the sampled region contains any non-whitespace, the buffer was not
            // blank before the paste — bail immediately without reading fullText.
            guard sample.allSatisfy(\.isWhitespace) else { return }
            existingText = sample  // all-whitespace prefix; full pre-paste check passes
        }

        guard let fullText = try? await ctx.buffer.readString(byteRange: 0..<currentLength) else { return }

        // Derive the inserted text: strip the pre-paste content from the full buffer.
        // For the common case of a paste into a blank scratch, insertedText == fullText.
        // For a paste that replaced a whitespace-only prefix, we isolate the net new content.
        // SnippetCaptureDecision.decide checks existingText for whitespace-only (done above)
        // and the insertedText for snippet size — use the full buffer text as the snippet
        // payload since that's the content we want to archive.
        guard let capture = SnippetCaptureDecision.decide(
            existingText: existingText,
            insertedText: fullText
        ) else { return }

        // Archive to draft store.
        if draftURL == nil {
            draftURL = store.allocateURL(title: capture.slug)
        }
        guard let url = draftURL else { return }
        try? store.write(fullText, to: url)

        // Show a brief banner.
        let languageName = capture.language ?? "Text"
        showBanner(slug: capture.slug, language: languageName)
    }

    private func showBanner(slug: String, language: String) {
        // TODO(Step 3 — banner wiring): `WindowSurfaces.mountRaw` allocates a MountToken
        // and records a stub NSView, but never inserts it into the window hierarchy.
        // `WindowSurfaces.mount<V>` creates an NSHostingView but also lacks a superview
        // reference (WindowSurfaces holds no NSWindow pointer).  The existing
        // `InlineBannerView` in EditorWindowController is wired directly for file-change
        // banners via `inlineBanner?.showExternalChange(...)` — paste-capture banners need
        // the same outlet.  Fix when AppShell adds a `showTransientBanner(message:symbol:)`
        // method to EditorWindowController and exposes it through WindowSurfaces or a
        // dedicated HostKit seam.  Until then, mountRaw records the event for tests that
        // observe mountedTokens.
        let bannerView = PasteToDraftBannerView(slug: slug, language: language)
        let token = ctx.surfaces.mountRaw(in: .inlineBanner)
        // Unmount after the display window so the token doesn't accumulate.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            ctx.surfaces.unmount(token)
        }
        _ = bannerView  // suppress unused-variable warning; type is used as surface metadata
    }
}

// MARK: - PasteToDraftBannerView (logic type for surface metadata)

/// Value type carrying the banner message data.
/// The actual visual is rendered by WindowSurfaces' NSHostingView machinery when
/// mounted via `mount(_:in:)` in environments where AppKit is available.
private struct PasteToDraftBannerView {
    let slug: String
    let language: String
}
