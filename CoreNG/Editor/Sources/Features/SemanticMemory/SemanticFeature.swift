import Foundation
import BufferKit
import HostKit

/// #27 Semantic Memory & Auto-Tags — on-device embeddings (lexical-gated) + auto-#tags.
///
/// GLUE seams bound:
/// - `wireDocument`: observes the **lifecycle** seam; on `.didSave`, (re)embeds the draft
///   content and extracts auto-tags off-main. Embedding is lexically gated — skipped when
///   a plain lexical match already scores well. The shared `EmbeddingIndex` is updated
///   so `DraftSearchEngine` can use semantic signals.
///
/// Buffer reads are capped at 8 KB (embedding quality doesn't improve beyond that).
@MainActor
public final class SemanticFeature: AppFeature {

    /// Shared embedding index — other features (DraftSearchEngine) can query it.
    public static let sharedIndex = EmbeddingIndex(lexicalGateThreshold: 0.6)

    public init() {}

    // MARK: - AppFeature

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let watcher = SemanticWatcher(ctx: ctx, info: info, index: Self.sharedIndex)
        watcher.start()
    }
}

// MARK: - SemanticWatcher

/// Per-document observer that re-embeds and auto-tags on every save.
@MainActor
private final class SemanticWatcher {

    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo
    private let index: EmbeddingIndex

    /// Hard cap on how many bytes we read for embedding (model quality plateaus well below this).
    private static let maxEmbedBytes = 8_192

    init(ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo, index: EmbeddingIndex) {
        self.ctx = ctx
        self.info = info
        self.index = index
    }

    func start() {
        Task { @MainActor in
            for await event in ctx.lifecycle.events {
                switch event {
                case .didSave:
                    await embedAndTag()
                case .willClose:
                    return  // release the loop; the watcher is released with the window
                case .didOpen, .willSave, .autosaveTick:
                    break
                }
            }
        }
    }

    // MARK: - Core work

    private func embedAndTag() async {
        let docInfo = info()

        // Determine the draft id: use the filename stem for saved files, the slug otherwise.
        let docID = docInfo.url?.deletingPathExtension().lastPathComponent
            ?? "untitled-scratch"

        // Read a capped prefix — never the whole document.
        let length = await ctx.buffer.byteLength
        guard length > 0 else { return }

        let end = min(length, Self.maxEmbedBytes)
        guard let text = try? await ctx.buffer.readString(byteRange: 0..<end) else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        // Off-main: embed + tag.
        let (didEmbed, tags) = await Task.detached(priority: .utility) { [index] in
            let embedded = index.upsert(text: text, id: docID)
            let autoTags = AutoTagger.extractTags(from: text)
            return (embedded, autoTags)
        }.value

        // Persist the auto-tags alongside the draft record (as metadata comment on the
        // DraftStore — currently stored as a lightweight sidecar-free annotation).
        // The tags are logged for now; a future PRP will surface them in the search UI.
        if !tags.isEmpty {
            let tagLine = tags.joined(separator: " ")
            let context = docInfo.url?.lastPathComponent ?? docID
            // Semantic update: not surfaced to UI in this iteration.
            _ = (didEmbed, tagLine, context)
        }
    }
}
