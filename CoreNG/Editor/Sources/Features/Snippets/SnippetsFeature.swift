import Foundation
import HostKit
import EditKit
import BufferKit

/// Port of v1's Snippet system — user-defined text templates inserted at the caret(s),
/// replacing the selection, with `<<<SELECTION>>>` / `<<<CURSOR>>>` placeholder tokens and
/// full multi-cursor support (every current selection expands independently; every
/// `<<<CURSOR>>>` inside a snippet becomes its own caret afterwards).
///
/// GLUE seams bound:
/// - `registerApp`: registers one Command per stored snippet. v1 builds a dynamic per-syntax
///   menu (general snippets + a section for the document's current syntax); CoreNG's Command
///   Palette is the trigger surface instead, so `isEnabled` gates a scoped snippet against the
///   front document's file extension — Features have no syntax-name surface to read yet, so
///   `Snippet.scope` here holds a lowercased extension ("py", "js"), not a syntax display name.
/// - `wireDocument`: tracks per-window bindings (same pattern as `ReformatFeature`) so a
///   command's `run` closure can reach the key window's `DocumentContext`.
///
/// Edit-with-provenance: builds `EditCommand`s directly and calls the public
/// `EditSession.applyCompound(_:label:finalSelections:)` — not the `Editor.applyEdit` wrapper,
/// which pins selections to their pre-edit value — so the caret lands after the inserted text
/// (or on the snippet's own `<<<CURSOR>>>` stops), then yields to `ctx.changes` itself to keep
/// other change-stream observers (ChangeMarkers, minimap) in sync, matching what the wrapper
/// would have done.
///
/// Deferred: the Settings pane for authoring/reordering snippets (v1's Table + syntax picker +
/// shortcut field + token-insert menu). CoreNG has no equivalent AppKit components yet
/// (ShortcutField, TokenTextEditor, drag-reorder Table) and porting those is its own scoped
/// effort; `SnippetStore` seeds a small starter set in the meantime (see SnippetStore.swift).
@MainActor
public final class SnippetsFeature: AppFeature {

    private struct DocBinding {
        let ctx: DocumentContext
        let infoProvider: @MainActor () -> FeatureDocumentInfo
    }
    private var bindings: [ObjectIdentifier: DocBinding] = [:]

    private let store: SnippetStore

    public init(store: SnippetStore = .shared) {
        self.store = store
    }

    // MARK: - AppFeature

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        let commands = store.snippets.map { snippet in
            Command(
                id: "snippet.insert.\(snippet.id.uuidString)",
                title: snippet.name,
                subtitle: snippet.scope.map { "Snippet · \($0)" } ?? "Snippet",
                symbolName: "text.insert",
                shortcut: snippet.shortcut,
                isEnabled: { [weak self] in self?.isAvailable(snippet) ?? (snippet.scope == nil) },
                run: { [weak self] in self?.insert(snippet) }
            )
        }
        app.commands.register(commands)
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let key = ObjectIdentifier(ctx.buffer)
        bindings[key] = DocBinding(ctx: ctx, infoProvider: info)

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.bindings.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    // MARK: - Availability

    private func isAvailable(_ snippet: Snippet) -> Bool {
        guard let scope = snippet.scope else { return true }
        guard let ext = frontBinding()?.infoProvider().url?.pathExtension, !ext.isEmpty else { return false }
        return ext.lowercased() == scope.lowercased()
    }

    // MARK: - Insertion

    private func insert(_ snippet: Snippet) {
        guard let binding = frontBinding() else { return }
        let ctx = binding.ctx
        // Only the rich editor exposes a live selection seam; on other tiers (read-only
        // huge-file viewer, images) `EditSession`'s default caret still exists, and inserting
        // there would silently mutate a buffer the on-screen view never re-renders.
        guard ctx.surfaces.editorSelectionOrCaretByteRange?() != nil else {
            ctx.surfaces.showHUD?("text.badge.plus", "Snippets aren't available in this view.")
            return
        }
        Task(priority: .userInitiated) { [weak self] in
            await self?.applyInsertion(of: snippet, ctx: ctx)
        }
    }

    private func applyInsertion(of snippet: Snippet, ctx: DocumentContext) async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        // Gate the apply on the revision captured before the per-selection reads below, so an
        // edit landing mid-loop can't make the accumulated byte offsets splice stale content.
        let rev = await ctx.buffer.revision

        var edits: [EditCommand] = []
        var finalSelections: [Selection] = []
        var offset = 0

        for selection in selections {
            let range = selection.range
            let removedBytes = (try? await ctx.buffer.read(byteRange: range)) ?? []
            let selectedText = String(decoding: removedBytes, as: UTF8.self)
            let indent = await lineIndent(before: range.lowerBound, in: ctx.buffer)

            let (text, caretOffsets) = snippet.expansion(selectedText: selectedText, indent: indent)
            let insertedBytes = Array(text.utf8)

            edits.append(EditCommand(range: range, removedBytes: removedBytes,
                                     insertedBytes: insertedBytes, timestamp: ContinuousClock.now))

            let base = range.lowerBound + offset
            if caretOffsets.isEmpty {
                let caret = base + insertedBytes.count
                finalSelections.append(Selection(anchor: caret, head: caret))
            } else {
                for caretOffset in caretOffsets {
                    let caret = base + caretOffset
                    finalSelections.append(Selection(anchor: caret, head: caret))
                }
            }
            offset += insertedBytes.count - removedBytes.count
        }

        do {
            try await ctx.editor.applyCompound(edits, label: "Insert Snippet",
                                                finalSelections: finalSelections, ifRevision: rev)
            for edit in edits {
                ctx.changes.yield(TextChange(range: edit.range, insertedLength: edit.insertedBytes.count, provenance: .user))
            }
        } catch is EditSessionError {
            ctx.surfaces.showHUD?("lock.fill", "File is locked")
        } catch {
            // Includes BufferError.staleRevision — buffer changed mid-insert; drop silently.
            return
        }
    }

    /// Leading whitespace of the line containing `offset`, read via a bounded single-line
    /// window so huge files never materialize more than that.
    private func lineIndent(before offset: Int, in buffer: DocumentBuffer) async -> String {
        let lineColumn = await buffer.lineColumn(atByteOffset: offset)
        let lineStart = await buffer.byteOffset(ofLineStart: lineColumn.line)
        guard lineStart < offset else { return "" }
        guard let bytes = try? await buffer.read(byteRange: lineStart..<offset) else { return "" }
        let line = String(decoding: bytes, as: UTF8.self)
        return String(line.prefix(while: \.isWhitespace))
    }

    // MARK: - Helpers

    private func frontBinding() -> DocBinding? {
        bindings.frontValue { $0.ctx.surfaces.overlayContainerView?()?.window }
    }
}
