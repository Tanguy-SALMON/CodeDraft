import AppKit
import HostKit

/// #2 / #26 Draft Search — ⌘⇧K summons a Spotlight-style panel that ranks the draft archive.
///
/// GLUE: binds the **command** seam. The registered shortcut is dispatched by the app-wide
/// `CommandKeyDispatcher`, not by a monitor of its own.
@MainActor
final class DraftSearchFeature: AppFeature {

    private let store: DraftStore
    private let services: FeatureServices

    private lazy var controller = DraftSearchPanelController(
        store: store, openURL: services.openURL)

    init(store: DraftStore, services: FeatureServices) {
        self.store = store
        self.services = services
    }

    func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "drafts.search",
                title: "Search Drafts…",
                subtitle: "Find an archived draft",
                symbolName: "magnifyingglass",
                shortcut: KeyShortcut(
                    key: "k",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)),
                run: { [weak self] in self?.controller.toggle() }
            )
        ])
    }
}
