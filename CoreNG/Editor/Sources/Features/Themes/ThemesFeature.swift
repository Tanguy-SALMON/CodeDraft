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
    private var currentIndex: Int = 0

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
                run: { [weak self] in
                    app.theme.set(variant.theme)
                    self?.currentIndex = index
                    UserDefaults.standard.set(variant.name, forKey: "theme.current.name")
                }
            )
        }

        // Cycle command — steps through variants in order, wrapping around
        let cycleCommand = Command(
            id: "theme.cycle",
            title: "Cycle Theme",
            subtitle: "Switch to the next immersive dark theme",
            symbolName: "arrow.2.circlepath",
            run: { [weak self] in
                guard let self else { return }
                let variants = self.store.variants
                guard !variants.isEmpty else { return }
                self.currentIndex = (self.currentIndex + 1) % variants.count
                let v = variants[self.currentIndex]
                app.theme.set(v.theme)
                UserDefaults.standard.set(v.name, forKey: "theme.current.name")
            }
        )

        app.commands.register(perVariant + [cycleCommand])

        // Restore the last-picked theme (written by the run closures above); fall back to the
        // first immersive dark variant (instead of plain) if nothing was ever picked.
        let savedName = UserDefaults.standard.string(forKey: "theme.current.name")
        let restored = savedName.flatMap { store.variant(named: $0) }
        if let variant = restored ?? store.variants.first {
            app.theme.set(variant.theme)
            currentIndex = store.variants.firstIndex { $0.name == variant.name } ?? 0
        }

        // Status chip so the themes feature is visible in the status strip
        app.status.contribute(chip: StatusStripChip(
            id: "themes.chip",
            label: "Themes",
            symbolName: "paintbrush.fill"
        ))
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
