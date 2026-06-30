import Foundation

/// The action the play button should take for a given file.
///
/// `NGSmartRunner` resolves a file to exactly one of these; the feature
/// performs the side effect. Keeping the decision pure makes it unit-testable.
public enum NGFileAction: Equatable {

    /// Execute `command` (with `$FILE` substituted) in a terminal.
    case run(command: String)

    /// Hand the URL to LaunchServices to open in its system-default app.
    case openExternally(URL)

    /// Reveal the URL in Finder — used when no other app can sensibly open it.
    /// `reason` is an optional user-facing explanation.
    case revealInFinder(URL, reason: String)
}

/// Decides, purely, what the play button should do for a file.
///
/// Decision order:
/// 1. A `#!` shebang → run the file directly (`chmod +x` then execute).
/// 2. A known script extension → run with its mapped interpreter.
/// 3. A detected syntax name (e.g. for an extension-less `.draft`) → run with mapped interpreter.
/// 4. Otherwise open in the system-default app — unless that app is the editor itself,
///    in which case reveal in Finder (so the action is never a silent no-op).
public enum NGSmartRunner {

    /// Resolves the action for an on-disk file.
    ///
    /// - Parameters:
    ///   - url: The resolved file URL on disk (already saved).
    ///   - firstLine: The file's first line, for shebang sniffing (may be `nil`).
    ///   - defaultAppIsSelf: `true` when LaunchServices' default handler is the editor itself.
    ///   - syntaxName: The syntax display name detected for the file (may be `nil`).
    /// - Returns: The single action to perform.
    public static func resolveAction(
        url: URL,
        firstLine: String?,
        defaultAppIsSelf: Bool,
        syntaxName: String? = nil
    ) -> NGFileAction {

        if NGScriptCatalog.hasShebang(firstLine) {
            return .run(command: "chmod +x $FILE && $FILE")
        }

        if let command = NGScriptCatalog.command(forExtension: url.pathExtension) {
            return .run(command: command)
        }

        if let command = NGScriptCatalog.command(forSyntaxName: syntaxName) {
            return .run(command: command)
        }

        if defaultAppIsSelf {
            let reason = "The editor is the default app for this file type."
            return .revealInFinder(url, reason: reason)
        }

        return .openExternally(url)
    }
}
