import AppKit
import HostKit

/// #2 / #26 Draft Search — ⌘⇧K summons a Spotlight-style two-pane panel that ranks the draft
/// archive and previews the selected draft, syntax-highlighted with the active theme.
///
/// GLUE: binds the **command** seam. The registered shortcut is dispatched by the app-wide
/// `CommandKeyDispatcher`, not by a monitor of its own. The active theme is injected via the
/// `AppContext.theme` seam so the panel accent + preview colours track theme switches live.
@MainActor
final class DraftSearchFeature: AppFeature {

    private let store: DraftStore
    private let services: FeatureServices
    private var themeProvider: ThemeProviding?

    /// Built lazily on first summon — after `registerApp` has supplied `app.theme`.
    private var _controller: DraftSearchPanelController?
    private var controller: DraftSearchPanelController {
        if let existing = _controller { return existing }
        let created = DraftSearchPanelController(
            store: store, themeProvider: themeProvider, openURL: services.openURL)
        _controller = created
        return created
    }

    init(store: DraftStore, services: FeatureServices) {
        self.store = store
        self.services = services
    }

    func registerApp(_ app: AppContext, services: FeatureServices) {
        self.themeProvider = app.theme
        app.commands.register([
            Command(
                id: "drafts.search",
                title: "Search Drafts…",
                subtitle: "Find an archived draft",
                symbolName: "magnifyingglass",
                shortcut: KeyShortcut(
                    key: "k",
                    modifiers: Int(NSEvent.ModifierFlags([.command]).rawValue)),
                run: { [weak self] in self?.controller.toggle() }
            )
        ])
    }
}
