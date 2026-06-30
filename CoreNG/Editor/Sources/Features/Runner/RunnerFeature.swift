#if canImport(AppKit)
import AppKit
import SwiftUI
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

    public func registerApp(_ app: AppContext, services: FeatureServices) {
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
            guard let url else { return }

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

            // Show feedback banner via the key window's surfaces.
            RunService.execute(resolvedAction, settings: self.settings) { [weak self] message in
                self?.showBanner(message)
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

    /// Shows a brief inline banner in the key window via the surfaces seam.
    private func showBanner(_ message: String) {
        // Banner is a lightweight SwiftUI toast anchored to the window.
        // We mount it temporarily without a document context (app-level action).
        // If no key window is present we silently drop the feedback.
        guard let window = NSApp.keyWindow,
              let contentView = window.contentView else { return }

        let banner = RunnerBannerView(message: message)
        let hosting = NSHostingView(rootView: banner)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
        ])

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        hosting.alphaValue = reduceMotion ? 1 : 0

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0 : 0.15
            hosting.animator().alphaValue = 1
        }, completionHandler: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = reduceMotion ? 0 : 0.2
                    hosting.animator().alphaValue = 0
                }, completionHandler: {
                    hosting.removeFromSuperview()
                })
            }
        })
    }
}

// MARK: - RunnerBannerView

/// A lightweight inline toast shown after the play button is pressed.
private struct RunnerBannerView: View {
    let message: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill")
                .foregroundStyle(.secondary)
                .imageScale(.small)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
        .accessibilityLabel(message)
    }
}
#endif
