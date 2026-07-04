import Foundation

/// Persisted snippet library — `UserDefaults`-backed, `Codable`, same shape as `RunnerSettings`.
///
/// v1 ships with an empty library (snippets are entirely user-authored via its Settings pane).
/// CoreNG has no snippet-authoring UI yet (see `SnippetsFeature.swift`), so this seeds a small
/// starter set on first launch instead — the same accommodation already made for Runner
/// ("seed starter runners on first launch") — so the ported feature is usable from the Command
/// Palette immediately. Once a settings tab exists, seeding stays harmless: it only fires when
/// the stored key is still empty.
public final class SnippetStore: @unchecked Sendable {

    public static let shared = SnippetStore()

    private let defaults: UserDefaults
    private let key = "snippets.library"
    private let seededKey = "snippets.library.seeded"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        seedIfNeeded()
    }

    public var snippets: [Snippet] {
        get {
            guard let data = defaults.data(forKey: key),
                  let decoded = try? JSONDecoder().decode([Snippet].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: key)
        }
    }

    private func seedIfNeeded() {
        guard !defaults.bool(forKey: seededKey) else { return }
        defaults.set(true, forKey: seededKey)
        guard defaults.data(forKey: key) == nil else { return }
        snippets = Self.starterSnippets
    }

    static let starterSnippets: [Snippet] = [
        Snippet(name: "TODO Comment", format: "// TODO: <<<CURSOR>>>"),
        Snippet(name: "Wrap in Function", format: "func <<<CURSOR>>>() {\n\t<<<SELECTION>>>\n}"),
        Snippet(name: "Console Log", scope: "js", format: "console.log(<<<SELECTION>>>)<<<CURSOR>>>"),
        Snippet(name: "Print", scope: "py", format: "print(<<<SELECTION>>>)<<<CURSOR>>>"),
    ]
}
