#if canImport(AppKit)
import AppKit
import SwiftUI
import HostKit
import BufferKit

/// #20/#30 AI Chat — a `claude` CLI chat mounted in the inspector seam, with keyboard-first input
/// (Enter=send, ⇧⏎=newline, ⌘↩ send, ↑↓ history, Esc/Stop), per-tab draft + history.
///
/// GLUE seams bound:
/// - `registerApp`: a **Command** ("AI Chat") + a local ⌃⌘C key monitor to toggle the panel.
/// - `wireDocument`: mounts `ChatView` via `ctx.surfaces.mount(_, in: .inspector)` and adds the
///   returned effect view to the key window's contentView (DemoAddon's AutoLayout pattern). The
///   chat reads its document-context line from `ctx.buffer` on demand, gated so a huge buffer is
///   never read whole.
@MainActor
final class ChatFeature: AppFeature {

    /// Max document bytes folded into the context line handed to Claude — a hard gate so a huge
    /// buffer is never read whole on a cold path. (≈8k matched the old app's `prefix(8000)`.)
    private static let contextByteCap = 8_192

    /// Inset width of the inspector strip on the trailing edge.
    private static let panelWidth: CGFloat = 280

    /// Per-window mount bookkeeping, so the toggle command can mount/unmount the right panel.
    private struct Mount {
        let token: MountToken
        weak var surfaces: WindowSurfaces?
        weak var effectView: NSView?
    }

    /// One entry per wired document window, keyed by the window it belongs to.
    private var mounts: [ObjectIdentifier: Mount] = [:]
    /// Pending mounts for windows that the toggle command should respect once they appear.
    private var shortcutMonitor: Any?

    // MARK: AppFeature

    func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "chat.toggle",
                title: "AI Chat",
                subtitle: "Chat with Claude about this file",
                symbolName: "bubble.left.and.bubble.right",
                shortcut: KeyShortcut(
                    key: "c",
                    modifiers: Int(NSEvent.ModifierFlags([.control, .command]).rawValue)),
                run: { [weak self] in self?.toggleKeyWindowPanel() }
            )
        ])
        installShortcutMonitor()
    }

    func wireDocument(_ ctx: DocumentContext, info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let buffer = ctx.buffer

        // Build the chat with on-demand seams: it reads the document context (path + capped content)
        // and the working directory lazily, every turn, so they always reflect the live document.
        let view = ChatView(
            documentContext: { await Self.makeContext(buffer: buffer, info: info()) },
            workingDirectory: { info().url?.deletingLastPathComponent() }
        )

        let token = ctx.surfaces.mount(view, in: .inspector)

        // Defer one runloop hop so the document window exists, then attach to its contentView
        // following DemoAddon's AutoLayout pattern (trailing inspector strip).
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let effectView = ctx.surfaces.mountedView(for: token),
                  let window = effectView.window ?? NSApp.keyWindow ?? NSApp.mainWindow,
                  let contentView = window.contentView
            else { return }

            if effectView.superview == nil {
                effectView.translatesAutoresizingMaskIntoConstraints = false
                contentView.addSubview(effectView)
                NSLayoutConstraint.activate([
                    effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    effectView.topAnchor.constraint(equalTo: contentView.topAnchor),
                    effectView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                    effectView.widthAnchor.constraint(equalToConstant: Self.panelWidth),
                ])
            }

            effectView.isHidden = true   // hidden by default — toggle on with ⌃⌘C
            self.mounts[ObjectIdentifier(window)] = Mount(
                token: token, surfaces: ctx.surfaces, effectView: effectView)
        }
    }

    // MARK: Toggle

    /// Reliable ⌃⌘C trigger that doesn't depend on the menu builder picking up the shortcut.
    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.control, .command],
               event.charactersIgnoringModifiers?.lowercased() == "c" {
                self.toggleKeyWindowPanel()
                return nil
            }
            return event
        }
    }

    /// Show/hide the chat panel hosted in the current key window.
    private func toggleKeyWindowPanel() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let key = ObjectIdentifier(window)
        guard let mount = self.mounts[key], let effectView = mount.effectView else { return }
        effectView.isHidden.toggle()
    }

    // MARK: Document context

    /// Builds the document-context line handed to Claude: the open file's path and a capped snapshot
    /// of its current contents, with an instruction to edit it directly when asked. Reads at most
    /// `contextByteCap` bytes from the buffer actor (`await`) — never the whole document.
    private static func makeContext(buffer: DocumentBuffer, info: FeatureDocumentInfo) async -> String? {
        let total = await buffer.byteLength
        guard total > 0 else {
            // An empty document: still tell Claude what's open, if anything.
            if let url = info.url {
                return "The user is editing this (currently empty) file in the editor: \(url.path)"
            }
            return nil
        }

        let end = min(total, contextByteCap)
        let snapshot = (try? await buffer.readString(byteRange: 0..<end)) ?? ""
        guard !snapshot.isEmpty else { return nil }
        let truncated = end < total

        if let url = info.url {
            return """
            The user is editing this file in the editor: \(url.path)
            Its current contents\(truncated ? " (truncated)" : ""):
            ```
            \(snapshot)
            ```
            If the user asks you to change the code, edit this file directly with your tools.
            """
        } else {
            return """
            The user is editing an unsaved document. Its current contents\(truncated ? " (truncated)" : ""):
            ```
            \(snapshot)
            ```
            """
        }
    }
}
#endif
