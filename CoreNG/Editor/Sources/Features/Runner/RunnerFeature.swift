#if canImport(AppKit)
import AppKit
import HostKit

/// #23 / #23a Smart Runner — a play-button command that routes by shebang → extension →
/// syntax → system default, then launches in the user's preferred terminal.
///
/// GLUE seams bound:
/// - `registerApp`: registers the **Command** `run.play` ("Run", ⌘R) in the palette.
/// - No per-document wiring — the command reads the front document's URL from `NSApp.keyWindow`
///   at invocation time (cold path, safe).
@MainActor
public final class RunnerFeature: AppFeature {

    private let settings: RunnerSettings

    public init(settings: RunnerSettings = .shared) {
        self.settings = settings
    }

    // MARK: - AppFeature

    /// Captured at `registerApp` time so `runFrontDocument` / `showHUD` can call back into
    /// AppShell without importing it. Stored as an optional to remain Sendable-clean.
    private var hudServices: FeatureServices?

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        hudServices = services
        app.commands.register([
            Command(
                id: "run.play",
                title: "Run",
                subtitle: "Run the front document as a script",
                symbolName: "play.fill",
                shortcut: KeyShortcut(
                    key: "r",
                    modifiers: Int(NSEvent.ModifierFlags([.command]).rawValue)),
                isEnabled: {
                    guard let w = NSApp.keyWindow else { return false }
                    if w.representedURL != nil { return true }
                    // Untitled scratch with content is runnable — it archives to a draft first.
                    return (w.windowController is ScratchRunProviding) && w.isDocumentEdited
                },
                run: { [weak self] in self?.runFrontDocument(services: services) }
            )
        ])

        // Status chip to show runner is active
        app.status.contribute(chip: StatusStripChip(
            id: "runner.chip",
            label: "Runner",
            symbolName: "play.fill"
        ))
    }

    // MARK: - Private

    /// Resolves and executes the front document's run action.
    private func runFrontDocument(services: FeatureServices) {
        Task(priority: .userInitiated) { @MainActor [weak self] in
            guard let self else { return }

            // Resolve the file to run: a backed document's URL, or — for an untitled
            // scratch — archive it to a draft (detecting language) and run that.
            let url: URL?
            if let direct = NSApp.keyWindow?.representedURL {
                url = direct
            } else if let provider = NSApp.keyWindow?.windowController as? ScratchRunProviding {
                url = await provider.runnableURL()
            } else {
                url = nil
            }
            guard let url else {
                Log.runner.error("runFrontDocument: no runnable URL (keyWindow=\(NSApp.keyWindow?.title ?? "nil", privacy: .public))")
                return
            }
            Log.runner.info("runFrontDocument: resolved \(url.lastPathComponent, privacy: .public)")

            let (firstLine, syntaxName) = await self.probe(url: url)
            let defaultAppIsSelf = self.isEditorDefaultApp(for: url)

            let action = NGSmartRunner.resolveAction(
                url: url,
                firstLine: firstLine,
                defaultAppIsSelf: defaultAppIsSelf,
                syntaxName: syntaxName
            )

            // Substitute $FILE in command templates before handing off to RunService.
            let resolvedAction = self.substituteFile(in: action, url: url)

            // Show RunnerHUD toast via the key window (delegated through FeatureServices seam).
            RunService.execute(resolvedAction, settings: self.settings) { [weak self] message in
                self?.showHUD(message)
            }
        }
    }

    /// Reads the first line of the file (for shebang detection) without loading it whole.
    private func probe(url: URL) async -> (firstLine: String?, syntaxName: String?) {
        let firstLine: String? = await Task(priority: .utility) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            // Read enough for a shebang + interpreter path (256 bytes is generous)
            let data = (try? handle.read(upToCount: 256)) ?? Data()
            let text = String(decoding: data, as: UTF8.self)
            return text.components(separatedBy: .newlines).first
        }.value

        // Syntax name: ask the NaturalLanguage-free language guesser on a small prefix.
        let syntaxName: String? = await Task(priority: .utility) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let data = (try? handle.read(upToCount: 8_192)) ?? Data()
            let text = String(decoding: data, as: UTF8.self)
            return DraftLanguageGuesser.guess(content: text)
        }.value

        return (firstLine, syntaxName)
    }

    /// Returns `true` when the default app for this URL is the running process itself.
    private func isEditorDefaultApp(for url: URL) -> Bool {
        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        let selfBundle = Bundle.main.bundleURL.standardized
        return appURL.standardized == selfBundle
    }

    /// Substitutes `$FILE` placeholder in a `run` action's command with the real path.
    /// Other action kinds are returned unchanged.
    private func substituteFile(in action: NGFileAction, url: URL) -> NGFileAction {
        guard case .run(let template) = action else { return action }
        let expanded = template.replacingOccurrences(of: "$FILE", with: "\"\(url.path)\"")
        return .run(command: expanded)
    }

    /// Shows a premium RunnerHUD toast in the key window.
    /// Delegates to `FeatureServices.showHUDInKeyWindow` so AppShell's RunnerHUD
    /// (the frosted spring-animated capsule matching the legacy app) renders the toast.
    private func showHUD(_ message: String) {
        hudServices?.showHUDInKeyWindow("play.fill", message)
    }
}
#endif
