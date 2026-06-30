import AppKit
import FileKit
import HostKit

@MainActor
final class OpenCoordinator {
    private(set) var controllers: Set<EditorWindowController> = []
    let recents = RecentFilesStore()
    let fileService = FileService()
    var appContext: AppContext?

    func open(url: URL) {
        // Folders aren't openable as text (project/folder mode is not built yet).
        // Drop the directory silently instead of letting FileKit fail with "FileKitError 0".
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            NSSound.beep()
            return
        }
        if let ex = controllers.first(where: { $0.fileURL == url }) {
            present(ex); return
        }
        if let ctx = appContext {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let outcome = await ctx.openRouter.route(url)
                switch outcome {
                case .openText(let u):
                    self.openDirectly(url: u)
                case .openTransformed(let temp, let displayName, _):
                    let wc = EditorWindowController.forFile(url: temp, displayName: displayName, coordinator: self)
                    self.adopt(wc)
                    self.present(wc)
                case .openFolder(let folderURL, let displayName):
                    // Project mode not yet available — reveal in Finder + notify for banner
                    NSWorkspace.shared.activateFileViewerSelecting([folderURL])
                    NotificationCenter.default.post(
                        name: .ngArchiveExtracted,
                        object: nil,
                        userInfo: ["folderName": displayName])
                case .handled:
                    break
                }
            }
        } else {
            openDirectly(url: url)
        }
    }

    private func openDirectly(url: URL) {
        if let ex = controllers.first(where: { $0.fileURL == url }) {
            present(ex); return
        }
        let wc = EditorWindowController.forFile(url: url, coordinator: self)
        adopt(wc)
        present(wc)
        recents.record(url)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func newDocument() {
        let wc = EditorWindowController.empty(coordinator: self)
        adopt(wc)
        present(wc)
    }

    func adopt(_ wc: EditorWindowController) {
        controllers.insert(wc)
        wc.onClose = { [weak self, weak wc] in
            guard let wc else { return }
            self?.controllers.remove(wc)
        }
    }

    func runOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            for url in panel.urls { open(url: url) }
        }
    }

    var dirtyControllers: [EditorWindowController] {
        Array(controllers.filter { $0.isDirty })
    }

    var hasWindows: Bool { !controllers.isEmpty }

    private func present(_ wc: EditorWindowController) {
        NSApp.activate(ignoringOtherApps: true)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
    }
}
