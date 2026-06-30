import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Executes a `NGFileAction` by spawning the appropriate subprocess or using system services.
///
/// Interpreter resolution: tool names like `python3`, `node`, `swift` are looked up via
/// `$SHELL -ilc 'command -v <name>'` -- resolving the user's login-shell PATH -- so Homebrew,
/// pyenv, nvm, asdf, and similar version managers all work without hardcoding any prefix.
public enum RunService {

    // MARK: - Public API

    /// Execute the given action. Long-running work is done off the main thread.
    public static func execute(
        _ action: NGFileAction,
        settings: RunnerSettings = .shared,
        feedback: (@MainActor (String) -> Void)? = nil
    ) {
        switch action {
        case .run(let commandTemplate):
            Task(priority: .userInitiated) {
                let message = await launch(commandTemplate: commandTemplate, settings: settings)
                if let feedback {
                    await MainActor.run { feedback(message) }
                }
            }

        case .openExternally(let url):
#if canImport(AppKit)
            NSWorkspace.shared.open(url)
#endif
            Task { @MainActor in feedback?("Opened externally") }

        case .revealInFinder(let url, let reason):
#if canImport(AppKit)
            NSWorkspace.shared.activateFileViewerSelecting([url])
#endif
            Task { @MainActor in feedback?("Revealed in Finder — \(reason)") }
        }
    }

    // MARK: - Terminal launch

    private static func launch(commandTemplate: String, settings: RunnerSettings) async -> String {
        let terminal = settings.resolvedTerminal
        return await openInTerminal(command: commandTemplate, terminal: terminal)
    }

    /// Opens a command in the chosen terminal. Faithful port of `RunnerLauncher` from legacy:
    /// - .automatic prefers Ghostty when installed, otherwise Terminal.app.
    /// - All terminals use a premium .command wrapper (not AppleScript).
    private static func openInTerminal(command: String, terminal: TerminalChoice) async -> String {
        switch terminal {
        case .terminal:
            return await launchViaCommandFile(command: command, in: .terminal)
        case .iterm:
            return await launchViaCommandFile(command: command, in: .iterm)
        case .ghostty:
            return await launchViaCommandFile(command: command, in: .ghostty)
        case .automatic:
            // Prefer Ghostty when installed, otherwise Terminal.app -- matches legacy RunnerLauncher.
            let ghosttyID = "com.mitchellh.ghostty"
#if canImport(AppKit)
            let hasGhostty = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ghosttyID) != nil
#else
            let hasGhostty = false
#endif
            return await launchViaCommandFile(command: command, in: hasGhostty ? .ghostty : .terminal)
        }
    }

    /// Writes a premium, self-cleaning wrapper `.command` script and opens it in the target terminal.
    ///
    /// The wrapper cd's into the file's directory, shows coloured progress, reports exit status,
    /// waits for Return so output stays visible, and self-deletes on exit.
    private static func launchViaCommandFile(command: String, in terminal: TerminalChoice) async -> String {
        guard let scriptURL = writeWrapperScript(command: command) else {
            return "Failed to write launcher script"
        }

        switch terminal {
        case .ghostty:
            let code = await runProcess(
                executable: "/usr/bin/open",
                arguments: ["-na", "Ghostty.app", "--args", "-e", "/bin/zsh", scriptURL.path]
            )
            if code == 0 { return "Launched in Ghostty" }
            let fallback = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "Terminal", scriptURL.path])
            return fallback == 0 ? "Launched in Terminal (Ghostty unavailable)" : "Opened Terminal (could not run command)"

        case .iterm:
            let code = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "iTerm", scriptURL.path])
            if code == 0 { return "Launched in iTerm" }
            let fallback = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "Terminal", scriptURL.path])
            return fallback == 0 ? "Launched in Terminal (iTerm unavailable)" : "Opened Terminal (could not run command)"

        default:
            let code = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "Terminal", scriptURL.path])
            if code != 0 {
                _ = await runProcess(executable: "/usr/bin/open", arguments: [scriptURL.path])
            }
            return code == 0 ? "Launched in Terminal" : "Opened Terminal (could not run command)"
        }
    }

    /// Builds the premium wrapper script and writes it to a temp `.command` file.
    /// Returns `nil` on write failure.
    private static func writeWrapperScript(command: String) -> URL? {
        // Extract the first absolute quoted path from the command string.
        let fileURL: URL? = {
            var idx = command.startIndex
            while idx < command.endIndex {
                guard let qs = command[idx...].firstIndex(of: Character("\"")) else { break }
                let after = command.index(after: qs)
                guard after < command.endIndex,
                      let qe = command[after...].firstIndex(of: Character("\"")) else { break }
                let path = String(command[after..<qe])
                if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
                idx = command.index(after: qe)
            }
            return nil
        }()

        let directory = fileURL?.deletingLastPathComponent().path
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let fileName  = fileURL?.lastPathComponent ?? "script"
        let dirQ      = shellQuoted(directory)
        let nameQ     = shellQuoted(fileName)
        let displayQ  = shellQuoted(command)

        // Build the shell wrapper body line-by-line to avoid multiline-string escaping complexity.
        // These are the lines that will be in the .command file the shell executes.
        // Shell variables use $var; Swift interpolations use \(var).
        var scriptLines: [String] = []
        scriptLines.append("#!/bin/zsh -l")
        scriptLines.append("[ -f \"$HOME/.zshrc\" ] && source \"$HOME/.zshrc\" 2>/dev/null")
        scriptLines.append("cd \(dirQ) || { printf '\\033[38;5;203m✗ could not open %s\\033[0m\\n' \(dirQ); printf 'Press Return to close'; read; rm -f \"$0\"; exit 1; }")
        scriptLines.append("printf '\\033]0;CodeDraft Runner · %s\\007' \(nameQ)")
        scriptLines.append("printf '\\n\\033[38;5;75m▸ CodeDraft Runner\\033[0m  \\033[38;5;245m%s\\033[0m\\n' \(nameQ)")
        scriptLines.append("printf '\\033[38;5;245m  $ %s\\033[0m\\n\\n' \(displayQ)")
        scriptLines.append("__cd_start=$SECONDS")
        scriptLines.append(command)
        scriptLines.append("__cd_status=$?")
        scriptLines.append("__cd_elapsed=$(( SECONDS - __cd_start ))")
        scriptLines.append("printf '\\n'")
        scriptLines.append("if [ $__cd_status -eq 0 ]; then")
        scriptLines.append("  printf '\\033[38;5;78m● done\\033[0m  \\033[38;5;245mexit 0 · %ss\\033[0m\\n' \"$__cd_elapsed\"")
        scriptLines.append("else")
        scriptLines.append("  printf '\\033[38;5;203m● failed\\033[0m  \\033[38;5;245mexit %s · %ss\\033[0m\\n' \"$__cd_status\" \"$__cd_elapsed\"")
        scriptLines.append("fi")
        scriptLines.append("printf '\\033[38;5;245mPress Return to close this window\\033[0m'")
        scriptLines.append("read")
        scriptLines.append("rm -f \"$0\"")
        let script = scriptLines.joined(separator: "\n")

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodeDraftRunner-\(UUID().uuidString).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o755))],
                ofItemAtPath: url.path
            )
            // Strip quarantine so Terminal does not show a Gatekeeper prompt.
            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-d", "com.apple.quarantine", url.path]
            try? xattr.run()
            xattr.waitUntilExit()
            return url
        } catch {
            return nil
        }
    }

    /// Wraps a string in single quotes, safely escaping embedded single quotes for POSIX shells.
    /// POSIX idiom: end-quote + backslash-quote + start-quote  ==>  '\''
    private static func shellQuoted(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Process helpers

    private static func runProcess(executable: String, arguments: [String]) async -> Int32 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.standardOutput = Pipe()
                process.standardError = Pipe()
                do {
                    try process.run()
                    process.waitUntilExit()
                    continuation.resume(returning: process.terminationStatus)
                } catch {
                    continuation.resume(returning: -1)
                }
            }
        }
    }

    // MARK: - Interpreter resolution

    /// Resolves a bare tool name (e.g. `"python3"`) via the user's login-shell PATH.
    /// Never hardcodes `/opt/homebrew` or any other prefix.
    public static func resolveInterpreter(name: String) async -> String? {
        guard let shell = ProcessInfo.processInfo.environment["SHELL"],
              !shell.isEmpty else { return nil }

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: shell)
                process.arguments = ["-ilc", "command -v \(name)"]

                let outPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = Pipe()

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                let deadline = DispatchTime.now() + .seconds(5)
                let timedOut = DispatchSemaphore(value: 0)
                DispatchQueue.global().asyncAfter(deadline: deadline) {
                    if process.isRunning { process.terminate() }
                    timedOut.signal()
                }

                process.waitUntilExit()
                timedOut.signal()

                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                continuation.resume(returning: output.flatMap { $0.isEmpty ? nil : $0 })
            }
        }
        return result
    }
}
