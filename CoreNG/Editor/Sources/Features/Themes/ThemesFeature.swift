import Foundation
import HostKit
import HighlightKit

// MARK: - ThemesFeature

/// PRP-07 Themes — registers one command per immersive dark variant in the command palette.
/// Selecting a theme calls `app.theme.set(variant.theme)` via the `ThemeProvider` seam.
///
/// GLUE seams bound:
/// - `registerApp`: registers one `Command` per `ThemeVariant` (command id: `theme.set.<slugified name>`)
///   plus a `theme.cycle` command that rotates to the next variant.
/// - No per-document wiring required — themes are global.
@MainActor
public final class ThemesFeature: AppFeature {

    private let store: ThemeStore

    public init(store: ThemeStore = .shared) {
        self.store = store
    }

    // MARK: - AppFeature

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        // One command per variant
        let perVariant: [Command] = store.variants.enumerated().map { index, variant in
            let id = commandID(for: variant.name)
            return Command(
                id: id,
                title: variant.name,
                subtitle: "Apply immersive dark theme",
                symbolName: "paintbrush.fill",
                run: {
                    app.theme.set(variant.theme)
                    UserDefaults.standard.set(variant.name, forKey: "theme.current.name")
                }
            )
        }

        // Cycle command — steps through variants in order, wrapping around. Reads the
        // current variant name fresh from UserDefaults on every invocation (rather than a
        // cached index) so it can't drift out of sync with a theme picked from the menu
        // (AppDelegate.applyTheme) or anywhere else that writes "theme.current.name".
        let cycleCommand = Command(
            id: "theme.cycle",
            title: "Cycle Theme",
            subtitle: "Switch to the next immersive dark theme",
            symbolName: "arrow.2.circlepath",
            run: { [store] in
                let variants = store.variants
                guard !variants.isEmpty else { return }
                let current = UserDefaults.standard.string(forKey: "theme.current.name") ?? ""
                let idx = variants.firstIndex(where: { $0.name == current }) ?? -1
                let next = variants[(idx + 1) % variants.count]
                app.theme.set(next.theme)
                UserDefaults.standard.set(next.name, forKey: "theme.current.name")
            }
        )

        app.commands.register(perVariant + [cycleCommand])

        // Restore the last-picked theme (written by the run closures above); fall back to the
        // first immersive dark variant (instead of plain) if nothing was ever picked.
        let savedName = UserDefaults.standard.string(forKey: "theme.current.name")
        let restored = savedName.flatMap { store.variant(named: $0) }
        if let variant = restored ?? store.variants.first {
            app.theme.set(variant.theme)
            UserDefaults.standard.set(variant.name, forKey: "theme.current.name")
        }
    }

    // MARK: - Private

    /// Converts a variant display name to a stable command ID slug.
    /// e.g. "Black Magic Forest — Deep Undergrowth" → "theme.set.black-magic-forest-deep-undergrowth"
    private func commandID(for name: String) -> String {
        let slug = name
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return "theme.set.\(slug)"
    }
}
