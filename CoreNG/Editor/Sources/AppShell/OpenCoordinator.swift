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
        // A directory opens as a folder navigator (browse + open any inner file).
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            openFolder(url, focus: nil, displayName: url.lastPathComponent)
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
                    if let wc = self.controllers.first(where: { $0.isReusableEmpty }) {
                        wc.reopen(url: temp, displayName: displayName)
                        self.present(wc)
                    } else {
                        let wc = EditorWindowController.forFile(url: temp, displayName: displayName, coordinator: self)
                        self.adopt(wc)
                        self.present(wc)
                    }
                case .openFolder(let folderURL, let focus, let displayName):
                    self.openFolder(folderURL, focus: focus, displayName: displayName)
                case .handled:
                    break
                }
            }
        } else {
            openDirectly(url: url)
        }
    }

    /// Open a window rooted at `folderURL`: the sidebar shows the folder tree, and `focus`
    /// (if any) opens in the editor. Reuses an existing window already rooted there.
    func openFolder(_ folderURL: URL, focus: URL?, displayName: String) {
        // If a focus file is given and already open, just reveal that window + its navigator.
        if let focus, let ex = controllers.first(where: { $0.fileURL == focus }) {
            ex.showNavigator(root: folderURL)
            present(ex)
            return
        }
        // Always start empty + show the folder, then route the focus file through the SAME
        // open pipeline a navigator click uses — so a PDF/office/binary focus is extracted
        // (textutil, hex, …) instead of dumped raw into the editor as encoded gibberish.
        let wc = EditorWindowController.empty(coordinator: self)
        adopt(wc)
        present(wc)
        wc.showNavigator(root: folderURL)   // stashed + applied once buildUI runs
        if let focus {
            wc.openFromNavigator(focus)     // interceptors apply (office/archive/binary)
        }
        recents.record(folderURL)
        NotificationCenter.default.post(
            name: .ngArchiveExtracted, object: nil, userInfo: ["folderName": displayName])
    }

    private func openDirectly(url: URL) {
        if let ex = controllers.first(where: { $0.fileURL == url }) {
            present(ex); return
        }
        if let wc = controllers.first(where: { $0.isReusableEmpty }) {
            wc.reopen(url: url)
            present(wc)
        } else {
            let wc = EditorWindowController.forFile(url: url, coordinator: self)
            adopt(wc)
            present(wc)
        }
        recents.record(url)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func newDocument() {
        // Project mode: when the frontmost window has a folder open, create the new file on
        // disk inside that project (prompt → create → open → refresh tree) instead of spawning
        // an unrelated blank draft. `newFileInProject()` returns false when the front window
        // isn't a project window, so the common case below is completely unchanged.
        if let key = NSApp.keyWindow?.delegate as? EditorWindowController, key.newFileInProject() {
            return
        }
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
        panel.canChooseDirectories = true   // a folder opens the sidebar navigator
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
