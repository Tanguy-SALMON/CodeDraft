import Foundation
import BufferKit
import HostKit

/// #1 Silent Close — auto-archive untitled scratch drafts, no modal.
///
/// Pure GLUE: observes the document **lifecycle** seam and reads text through the
/// **buffer** seam. It never touches a text view, never blocks the UI, and — critically —
/// never reads a huge buffer whole (the archive only applies to small untitled scratches,
/// so the P9 streaming guarantee is preserved).
@MainActor
final class DraftsFeature: AppFeature {

    private let store: DraftStore

    init(store: DraftStore) {
        self.store = store
    }

    func wireDocument(_ ctx: DocumentContext,
                      info: @escaping @MainActor () -> FeatureDocumentInfo) {
        // One archiver per document window. The observing Task keeps it alive until the
        // window closes; `willClose` ends the loop so nothing leaks.
        let archiver = DraftArchiver(store: store, ctx: ctx, info: info)
        archiver.start()
    }
}

/// Per-document archiving coordinator. All state (the allocated draft URL, the last
/// archived hash) is private to one document — no shared mutable state across windows.
@MainActor
private final class DraftArchiver {

    private let store: DraftStore
    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo

    /// Allocated lazily on first archive, then reused so a growing scratch keeps the same file.
    private var draftURL: URL?
    /// Skips redundant writes when the content hasn't changed since the last archive.
    private var lastHash: Int?
    /// Cached file extension for this draft session — resolved once on first archive,
    /// never re-guessed per tick to keep the hot path free of NLP work.
    private var cachedFileExtension: String?

    /// Drafts are small by nature; anything larger is a real file, not a scratch to archive.
    private let maxScratchBytes = 1 << 18  // 256 KB

    init(store: DraftStore, ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo) {
        self.store = store
        self.ctx = ctx
        self.info = info
    }

    func start() {
        Task { @MainActor in
            for await event in ctx.lifecycle.events {
                switch event {
                case .willClose:
                    await archiveIfNeeded()
                    return  // ends the loop → releases self + ctx, no leak
                case .willSave, .didSave, .autosaveTick:
                    await archiveIfNeeded()
                case .didOpen:
                    break
                }
            }
        }
    }

    private func archiveIfNeeded() async {
        // Saved files keep their own name and path — only untitled scratches archive.
        guard info().isUntitledScratch else { return }

        let length = await ctx.buffer.byteLength
        guard length > 0, length <= maxScratchBytes else { return }

        guard let text = try? await ctx.buffer.readString(byteRange: 0..<length) else { return }
        guard text.contains(where: { !$0.isWhitespace }) else { return }

        let hash = text.hashValue
        guard hash != lastHash else { return }
        lastHash = hash

        if draftURL == nil {
            // Guess the language once and cache it for the lifetime of this draft session.
            // DraftLanguageGuesser scans at most 8 KB, but we keep it off the repeat path.
            let language = DraftLanguageGuesser.guess(content: text)
            let ext = language.flatMap { DraftLanguageGuesser.fileExtension(for: $0) }
            cachedFileExtension = ext

            let title = DraftNaming.slug(fromContent: text)
            draftURL = store.allocateURL(title: title, fileExtension: ext)
        }
        guard let url = draftURL else { return }
        try? store.write(text, to: url)
    }

}

// MARK: - Language → Extension Mapping

extension DraftLanguageGuesser {

    /// Canonical file extension for each language name that `DraftLanguageGuesser.guess`
    /// can return. Returns `nil` when the language is unknown — callers fall back to their
    /// own default (`DraftStore` uses `"draft"`, the save panel keeps its bare name).
    ///
    /// Shared by draft auto-archiving (`DraftArchiver`) and manual Save As so both settle on
    /// the *same* extension for identical content.
    public static func fileExtension(for language: String) -> String? {
        switch language {
        case "PHP":           return "php"
        case "HTML":          return "html"
        case "JSON":          return "json"
        case "XML":           return "xml"
        case "SQL":           return "sql"
        case "Go":            return "go"
        case "Rust":          return "rs"
        case "Java":          return "java"
        case "Swift":         return "swift"
        case "C++":           return "cpp"
        case "C":             return "c"
        case "TypeScript":    return "ts"
        case "JavaScript":    return "js"
        case "Python":        return "py"
        case "CSS":           return "css"
        case "Shell Script":  return "sh"
        case "YAML":          return "yaml"
        case "Markdown":      return "md"
        default:              return nil
        }
    }
}
