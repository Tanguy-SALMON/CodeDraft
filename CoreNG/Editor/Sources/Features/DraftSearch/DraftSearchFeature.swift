import AppKit
import HostKit

/// #2 / #26 Draft Search — ⌘⇧K summons a Spotlight-style panel that ranks the draft archive.
///
/// GLUE: binds the **command** seam (so it appears in the palette) and mounts its own
/// floating panel. A local key monitor guarantees ⌘⇧K works regardless of menu wiring.
@MainActor
final class DraftSearchFeature: AppFeature {

    private let store: DraftStore
    private let services: FeatureServices
    private var shortcutMonitor: Any?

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
        installShortcutMonitor()
    }

    /// Reliable ⌘⇧K trigger that doesn't depend on the menu builder picking up the shortcut.
    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if flags == [.command, .shift],
               event.charactersIgnoringModifiers?.lowercased() == "k" {
                Log.drafts.info("⌘⇧K matched → DraftSearch panel toggle()")
                self.controller.toggle()
                return nil
            }
            return event
        }
        Log.drafts.info("draft-search hotkey monitor installed (⌘⇧K)")
    }
}
