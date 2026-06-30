import AppKit
import HostKit

/// #12 Favorites — pin files/folders, ⌘⇧B toggle, status-menu section.
///
/// GLUE: binds the **command** seam (palette + ⌘⇧B) and the **status** seam
/// (a live section listing every pinned item, one-click open).
///
/// `NSApp.keyWindow` is acceptable in the feature layer for reading the front
/// document's represented URL; it touches no document internals.
@MainActor
final class FavoritesFeature: AppFeature {

    private let store: FavoritesStore
    private var watchTask: Task<Void, Never>?

    init(store: FavoritesStore = .shared) {
        self.store = store
    }

    // MARK: - AppFeature

    func registerApp(_ app: AppContext, services: FeatureServices) {
        // Register the toggle command (⌘⇧B).
        app.commands.register([
            Command(
                id: "favorites.toggle",
                title: "Pin/Unpin File",
                subtitle: "Add or remove the front document from Favorites",
                symbolName: "star",
                shortcut: KeyShortcut(
                    key: "b",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)),
                isEnabled: { NSApp.keyWindow?.representedURL != nil },
                run: { [weak self] in self?.toggleFrontDocument() }
            )
        ])

        // Push the initial section, then keep it live as favorites change.
        pushStatusSection(entries: store.all(), app: app, services: services)

        watchTask = Task { [weak self] in
            guard let self else { return }
            for await entries in self.store.changes {
                // First yield is the initial state (emitted immediately by the stream).
                // Subsequent yields are triggered by mutations — rebuild the section.
                await MainActor.run {
                    self.pushStatusSection(entries: entries, app: app, services: services)
                }
            }
        }
    }

    // MARK: - Private

    private func toggleFrontDocument() {
        guard let url = NSApp.keyWindow?.representedURL else { return }
        store.toggle(url: url)
    }

    /// Rebuilds and re-contributes the favorites status section.
    private func pushStatusSection(entries: [FavoriteEntry], app: AppContext, services: FeatureServices) {
        let items: [StatusMenuItem] = entries.map { entry in
            let url = entry.url
            return StatusMenuItem(
                id: "favorites.item.\(entry.id)",
                label: entry.displayName,
                symbolName: entry.symbolName,
                action: { services.openURL(url) }
            )
        }
        app.status.contribute(section: StatusItemSection(
            id: "favorites.pins",
            title: "Favorites",
            items: items
        ))
    }
}
