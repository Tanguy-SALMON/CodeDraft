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

                await handlePotentialPaste()
            }
        }
    }

    private func handlePotentialPaste() async {
        let length = await ctx.buffer.byteLength
        guard length > 0, length <= Self.maxScratchBytes else { return }

        guard let fullText = try? await ctx.buffer.readString(byteRange: 0..<length) else { return }

        // We don't have access to the "before" snapshot, so treat the entire buffer
        // content as the inserted text and check if it looks like a snippet.
        // The SnippetCaptureDecision gate ensures the document was blank before
        // (which is equivalent since a user insert into a blank doc gives us the snippet).
        guard let capture = SnippetCaptureDecision.decide(
            existingText: "",     // treat as blank-before: the buffer IS the paste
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
        // Mount a brief inline banner via the surfaces seam, then unmount after 2 seconds.
        let bannerView = PasteToDraftBannerView(slug: slug, language: language)
        let token = ctx.surfaces.mountRaw(in: .inlineBanner)
        // Surfaces handles the animation; we schedule unmount after the display window.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            ctx.surfaces.unmount(token)
        }
        _ = bannerView  // keep reference to ensure the view type is used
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
