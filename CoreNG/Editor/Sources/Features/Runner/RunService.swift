import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Executes a `NGFileAction` by spawning the appropriate subprocess or using system services.
///
/// Interpreter resolution: tool names like `python3`, `node`, `swift` are looked up via
/// `$SHELL -ilc 'command -v <name>'` — resolving the user's login-shell PATH — so Homebrew,
/// pyenv, nvm, asdf, and similar version managers all work without hardcoding any prefix.
public enum RunService {

    // MARK: - Public API

    /// Execute the given action. Long-running work is done off the main thread.
    ///
    /// - Parameters:
    ///   - action: The resolved `NGFileAction` to perform.
    ///   - settings: Terminal preference (defaults to shared settings).
    ///   - feedback: Optional closure called on the main thread with a short status string
    ///               ("Launching python3…", "Opened in Finder", "Opened externally").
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

    /// Resolves and executes a command template in the user's preferred terminal.
    /// Returns a short feedback string describing what was done.
    private static func launch(commandTemplate: String, settings: RunnerSettings) async -> String {
        let terminal = settings.resolvedTerminal
        let expandedCommand = commandTemplate  // $FILE substitution is handled by the caller
        return await openInTerminal(command: expandedCommand, terminal: terminal)
    }

    /// Opens a command in the chosen terminal. Uses `open -a` so the system resolves
    /// the bundle for us -- no hardcoded application paths.
    private static func openInTerminal(command: String, terminal: TerminalChoice) async -> String {
        switch terminal {
        case .terminal, .automatic:
            return await launchViaCommandFile(command: command)
        case .iterm:
            let script = terminalAppleScript(command: command, terminalApp: .iterm)
            let result = await runAppleScript(script)
            if result.exitCode == 0 { return "Launched in iTerm" }
            _ = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "iTerm"])
            return "Opened iTerm (could not pass command)"
        case .ghostty:
            return await launchInGhostty(command: command)
        }
    }

    /// Writes the command to a self-deleting `.command` file and opens it in Terminal.app.
    /// Avoids all AppleScript string-escaping issues -- paths with spaces, quotes, or any
    /// special characters are written verbatim to the file.
    private static func launchViaCommandFile(command: String) async -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).command")
        let escapedPath = tmp.path.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "#!/bin/bash\n\(command)\nrm -f \"\(escapedPath)\"\n"
        do {
            try script.write(to: tmp, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o755))],
                ofItemAtPath: tmp.path
            )
        } catch {
            return "Failed to write launcher: \(error.localizedDescription)"
        }
        let code = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "Terminal", tmp.path])
        return code == 0 ? "Launched in Terminal" : "Opened Terminal (could not run command)"
    }

    /// Launches a command in Ghostty via CLI args (avoids the broken keystroke AppleScript).
    private static func launchInGhostty(command: String) async -> String {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let code = await runProcess(
            executable: "/usr/bin/open",
            arguments: ["-a", "Ghostty", "--args", shell, "-c", command]
        )
        if code == 0 { return "Launched in Ghostty" }
        _ = await runProcess(executable: "/usr/bin/open", arguments: ["-a", "Ghostty"])
        return "Opened Ghostty (could not pass command)"
    }

    // MARK: - AppleScript helpers

    private static func terminalAppleScript(command: String, terminalApp: TerminalChoice) -> String {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
                             .replacingOccurrences(of: "\"", with: "\\\"")
        switch terminalApp {
        case .terminal, .automatic:
            return """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
        case .iterm:
            return """
            tell application "iTerm"
                activate
                tell current window
                    create tab with default profile
                    tell current session
                        write text "\(escaped)"
                    end tell
                end tell
            end tell
            """
        case .ghostty:
            return """
            tell application "Ghostty"
                activate
                tell application "System Events"
                    keystroke "n" using {command down}
                end tell
            end tell
            """
        }
    }

    /// Runs an AppleScript string and returns the exit code.
    private static func runAppleScript(_ script: String) async -> (exitCode: Int32, error: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]

                let errPipe = Pipe()
                process.standardError = errPipe
                process.standardOutput = Pipe()

                do {
                    try process.run()
                    process.waitUntilExit()
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                    return
                }

                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                continuation.resume(returning: (process.terminationStatus, err))
            }
        }
    }

    /// Runs a process and returns its exit code.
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
    ///
    /// - Returns: The full path to the executable, or `nil` if not found.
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
                timedOut.signal()  // harmless if deadline hasn't fired yet

                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                continuation.resume(returning: output.flatMap { $0.isEmpty ? nil : $0 })
            }
        }
        return result
    }
}
