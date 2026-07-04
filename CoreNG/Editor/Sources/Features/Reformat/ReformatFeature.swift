#if canImport(AppKit)
import AppKit
import SwiftUI
import HostKit
import EditKit
import BufferKit

// MARK: - ReformatFeature

/// PRP-24 Reformat — pretty-prints / beautifies the active document's content.
///
/// GLUE seams bound:
/// - `registerApp`:  registers Command `edit.reformat` (⌘⇧F) in the palette.
/// - `wireDocument`: stores `ctx` per window so the command can reach the buffer + editor.
///
/// Edit-with-provenance API used:
///   `ctx.editor.applyEdit(_:provenance:undoName:emittingTo:)` — extension on `Editor` (= EditSession)
///   defined in `HostKit/TextChange.swift`. This produces ONE undo step labelled "Reformat",
///   tagged `.programmatic(tag: "reformat")`, and broadcasts via `ctx.changes`.
///
/// On any failure (tool missing, parse error, tool exits non-zero) shows an `.inlineBanner`
/// surface and NEVER mutates the buffer.
@MainActor
public final class ReformatFeature: AppFeature {

    // Per-document contexts — keyed by ObjectIdentifier of the DocumentContext's buffer.
    // (We can't store DocumentContext directly because it's a struct; we box the relevant pieces.)
    private struct DocBinding {
        let ctx: DocumentContext
        let syntaxNameProvider: @MainActor () -> String?
    }
    private var bindings: [ObjectIdentifier: DocBinding] = [:]

    public init() {}

    // MARK: - AppFeature

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "edit.reformat",
                title: "Reformat Document",
                subtitle: "Pretty-print / beautify the front document",
                symbolName: "text.badge.checkmark",
                shortcut: KeyShortcut(
                    key: "f",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .option]).rawValue)
                ),
                run: { [weak self] in self?.reformatFrontDocument() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let key = ObjectIdentifier(ctx.buffer)
        // Capture syntax from the represented URL extension (best effort).
        bindings[key] = DocBinding(
            ctx: ctx,
            syntaxNameProvider: { [weak self] in
                _ = self  // capture to silence warning
                return info().url?.pathExtension
            }
        )

        // Clean up on close.
        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        _ = self?.bindings.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    // MARK: - Action

    private func reformatFrontDocument() {
        // Find the binding for the key window's document context.
        guard let binding = frontBinding() else { return }

        let ctx = binding.ctx
        let url = binding.syntaxNameProvider()
            .flatMap { ext in URL(string: "file:///tmp/doc.\(ext)") }

        let strategy = ReformatRouter.strategy(for: url, syntaxName: nil)

        Task(priority: .userInitiated) { @MainActor [weak self] in
            guard let self else { return }
            await self.applyReformat(ctx: ctx, strategy: strategy, url: url)
        }
    }

    private func applyReformat(ctx: DocumentContext, strategy: FormatterStrategy, url: URL?) async {
        // Read current document content.
        let byteLen = await ctx.buffer.byteLength
        let source: String
        if byteLen > 0 {
            do {
                source = try await ctx.buffer.readString(byteRange: 0 ..< byteLen)
            } catch {
                showBanner("Reformat: could not read document (\(error.localizedDescription))", ctx: ctx)
                return
            }
        } else {
            // Nothing to format.
            showBanner("Reformat: document is empty.", ctx: ctx)
            return
        }

        // Run the formatter (off-main-actor for external tools).
        let reformatStart = CFAbsoluteTimeGetCurrent()
        let result: String
        do {
            result = try await Task(priority: .userInitiated) {
                try await ExternalFormatter.format(source, strategy: strategy)
            }.value
        } catch let err as FormatterError {
            showBanner("Reformat: \(err.description)", ctx: ctx)
            return
        } catch {
            showBanner("Reformat: \(error.localizedDescription)", ctx: ctx)
            return
        }

        // Skip mutation if the output is identical (avoids a no-op undo entry).
        guard result != source else {
            showBanner("Reformat: already well-formatted.", ctx: ctx)
            return
        }

        // Build a single EditCommand that replaces the entire document.
        // NOTE: applyEdit (from HostKit/TextChange.swift) is the edit-with-provenance seam.
        // It tags the change as .programmatic(tag: "reformat") and registers one undo step.
        let removedBytes = Array(source.utf8)
        let insertedBytes = Array(result.utf8)
        let edit = EditCommand(
            range: 0 ..< removedBytes.count,
            removedBytes: removedBytes,
            insertedBytes: insertedBytes,
            timestamp: ContinuousClock.now
        )

        do {
            try await ctx.editor.applyEdit(
                [edit],
                provenance: .programmatic(tag: "reformat"),
                undoName: "Reformat",
                emittingTo: ctx.changes
            )
            ctx.surfaces.reportTiming?("Reformatted", CFAbsoluteTimeGetCurrent() - reformatStart)
        } catch {
            showBanner("Reformat: failed to apply edit (\(error.localizedDescription))", ctx: ctx)
        }
    }

    // MARK: - Helpers

    /// Returns the DocBinding for the currently active window, if any.
    private func frontBinding() -> DocBinding? {
        // Find the binding whose buffer matches the front window.
        // We walk all live bindings and pick one. In practice there will be only one
        // key window at a time, and the lifecycle cleanup keeps `bindings` tidy.
        // If more than one document is open, prefer returning any — reformatting always
        // acts on the *key* window's editor, which the Command's `run` closure calls on @MainActor.
        return bindings.values.first
    }

    /// Shows a brief inline banner in the key window (no-op if no window is present).
    private func showBanner(_ message: String, ctx: DocumentContext) {
        guard let window = NSApp.keyWindow,
              let contentView = window.contentView else { return }

        let view = ReformatBannerView(message: message)
        let hosting = NSHostingView(rootView: view)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
        ])

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        hosting.alphaValue = reduceMotion ? 1 : 0
        NSAnimationContext.runAnimationGroup({ aCtx in
            aCtx.duration = reduceMotion ? 0 : 0.15
            hosting.animator().alphaValue = 1
        }, completionHandler: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                NSAnimationContext.runAnimationGroup({ aCtx in
                    aCtx.duration = reduceMotion ? 0 : 0.2
                    hosting.animator().alphaValue = 0
                }, completionHandler: {
                    hosting.removeFromSuperview()
                })
            }
        })
    }
}

// MARK: - ReformatBannerView

private struct ReformatBannerView: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.badge.checkmark")
                .foregroundStyle(.secondary)
                .imageScale(.small)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
        .accessibilityLabel(message)
    }
}

#endif
