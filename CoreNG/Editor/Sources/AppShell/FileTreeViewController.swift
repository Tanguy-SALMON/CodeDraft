import AppKit
import SwiftUI
import FileKit
import HighlightKit

/// The sidebar folder navigator. Hosts the SwiftUI `FileTreeView`, exposes a simple
/// `setRoot(_:)` seam for AppShell, and watches the root directory live so external
/// changes (e.g. an archive finishing extraction) refresh the tree without a manual poke.
@MainActor
final class FileTreeViewController: NSViewController {

    private let model = FileTreeModel()

    /// Called when the user activates a file row. Wired by AppShell to the open pipeline.
    var onOpenFile: ((URL) -> Void)?

    private var watchSource: DispatchSourceFileSystemObject?
    private var debounce: DispatchWorkItem?

    override func loadView() {
        // A visual-effect backdrop so the sidebar reads as a proper macOS source list,
        // with the SwiftUI tree layered on top.
        let backing = NSVisualEffectView()
        backing.material = .sidebar
        backing.blendingMode = .behindWindow
        backing.state = .followsWindowActiveState

        let host = NSHostingView(rootView: FileTreeView(model: model) { [weak self] url in
            self?.onOpenFile?(url)
        })
        host.translatesAutoresizingMaskIntoConstraints = false
        backing.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: backing.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: backing.trailingAnchor),
            host.topAnchor.constraint(equalTo: backing.topAnchor),
            host.bottomAnchor.constraint(equalTo: backing.bottomAnchor),
        ])
        self.view = backing
    }

    /// Point the navigator at a folder (or clear it with `nil`).
    func setRoot(_ url: URL?) {
        model.rootURL = url
        startWatching(url)
    }

    var rootURL: URL? { model.rootURL }

    /// Retint the tree's icon colours from the active editor theme (called on open + on switch).
    func applyTheme(_ theme: Theme) {
        model.palette = NavigatorPalette(theme: theme)
    }

    // MARK: - Live filesystem watching (DispatchSource, not NSFilePresenter)

    private func startWatching(_ url: URL?) {
        stopWatching()
        guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return }

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleReload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchSource = source
    }

    private func stopWatching() {
        watchSource?.cancel()
        watchSource = nil
        debounce?.cancel()
        debounce = nil
    }

    /// Coalesce bursts of filesystem events into a single reload.
    private func scheduleReload() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.model.reload() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    deinit { watchSource?.cancel() }
}
