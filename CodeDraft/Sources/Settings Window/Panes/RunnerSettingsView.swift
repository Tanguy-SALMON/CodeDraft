//
//  RunnerSettingsView.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import SwiftUI
import Defaults


// MARK: - Model

struct RunnerConfig: Identifiable, Equatable {

    var id: String
    var name: String
    var command: String


    init(id: String = UUID().uuidString, name: String = "", command: String = "") {

        self.id = id
        self.name = name
        self.command = command
    }


    var dictionary: [String: String] {
        ["id": self.id, "name": self.name, "command": self.command]
    }


    init?(dictionary: [String: String]) {

        guard let id = dictionary["id"], let name = dictionary["name"], let command = dictionary["command"] else { return nil }
        self.id = id
        self.name = name
        self.command = command
    }


    /// A curated starter set, written once so the Runner pane and play-button menu aren't empty
    /// on first run. Mirrors the most common Smart Run interpreters; the user can edit or delete any.
    static let starterRunners: [RunnerConfig] = [
        RunnerConfig(name: "Python", command: "python3 $FILE"),
        RunnerConfig(name: "Node", command: "node $FILE"),
        RunnerConfig(name: "Bash", command: "bash $FILE"),
        RunnerConfig(name: "Ruby", command: "ruby $FILE"),
        RunnerConfig(name: "PHP", command: "php $FILE"),
        RunnerConfig(name: "Go", command: "go run $FILE"),
        RunnerConfig(name: "Swift", command: "swift $FILE"),
    ]


    /// Writes `starterRunners` into defaults exactly once (tracked by `.runnersSeeded`), and only
    /// while the list is still empty — so a user who deletes every runner never gets them back.
    @MainActor static func seedStarterRunnersIfNeeded() {

        guard !UserDefaults.standard[.runnersSeeded] else { return }
        UserDefaults.standard[.runnersSeeded] = true

        guard UserDefaults.standard[.runners].isEmpty else { return }
        UserDefaults.standard[.runners] = Self.starterRunners.map(\.dictionary)
    }
}


// MARK: - Terminal Choice

/// Which terminal app the runner opens scripts in. Persisted as a raw string in `.runnerTerminal`.
enum RunnerTerminal: String, CaseIterable, Identifiable {

    /// Prefer Ghostty when installed, otherwise the system default (Terminal).
    case automatic
    case terminal
    case iTerm
    case ghostty


    var id: String { self.rawValue }


    /// Menu label shown in the Runner settings picker.
    var label: String {

        switch self {
            case .automatic: String(localized: "Automatic", table: "RunnerSettings", comment: "terminal choice")
            case .terminal:  "Terminal"
            case .iTerm:     "iTerm"
            case .ghostty:   "Ghostty"
        }
    }


    /// The app bundle identifier, or `nil` for `.automatic`.
    var bundleID: String? {

        switch self {
            case .automatic: nil
            case .terminal:  "com.apple.Terminal"
            case .iTerm:     "com.googlecode.iterm2"
            case .ghostty:   "com.mitchellh.ghostty"
        }
    }


    /// The user's current choice, read from defaults.
    static var current: RunnerTerminal {

        RunnerTerminal(rawValue: UserDefaults.standard[.runnerTerminal]) ?? .automatic
    }
}


// MARK: - Terminal Launch

/// Runs a configured command for a file in an external terminal.
///
/// The strategy avoids AppleScript entirely (which fails silently without the user
/// granting Automation permission). Instead it writes a self-contained `.command`
/// wrapper that `cd`s into the file's directory — so relative paths like `.env`
/// resolve — runs the command, then reports the exit status and waits for a keypress
/// so output stays visible. Ghostty (if installed) runs the same wrapper directly;
/// otherwise the wrapper is opened by the user's default terminal, no permissions needed.
enum RunnerLauncher {

    private static let ghosttyBundleID = "com.mitchellh.ghostty"


    /// Launches `command` (with `$FILE` substituted) for `filePath` in the user's chosen terminal.
    static func launch(command: String, filePath: String) {

        let fileURL = URL(filePath: filePath)
        let directory = fileURL.deletingLastPathComponent().path
        let fileName = fileURL.lastPathComponent
        let resolved = command.replacingOccurrences(of: "$FILE", with: Self.shellQuoted(filePath))

        guard let scriptURL = Self.writeWrapperScript(directory: directory, fileName: fileName, command: resolved)
        else { return }

        Self.open(scriptURL, in: RunnerTerminal.current)
    }


    /// Opens the wrapper `.command` script in the requested terminal, falling back to
    /// Terminal.app whenever the preferred app is missing or fails to launch.
    private static func open(_ scriptURL: URL, in terminal: RunnerTerminal) {

        switch terminal {
            case .ghostty:
                Self.launchGhostty(scriptURL)

            case .iTerm:
                // iTerm runs an executable `.command` passed to it; fall back if it isn't installed.
                if !Self.runOpen(["-a", "iTerm", scriptURL.path]) {
                    Self.launchTerminal(scriptURL)
                }

            case .terminal:
                Self.launchTerminal(scriptURL)

            case .automatic:
                // Prefer Ghostty when installed, otherwise the system default terminal.
                if Self.isInstalled(Self.ghosttyBundleID) {
                    Self.launchGhostty(scriptURL)
                } else {
                    Self.launchTerminal(scriptURL)
                }
        }
    }


    /// Launches Ghostty with the wrapper script, or Terminal.app if Ghostty isn't installed.
    ///
    /// Ghostty on macOS can't be driven by `NSWorkspace` arguments once it's already running,
    /// so it must be launched as documented: `open -na … --args -e <cmd>`.
    private static func launchGhostty(_ scriptURL: URL) {

        guard Self.isInstalled(Self.ghosttyBundleID) else { return Self.launchTerminal(scriptURL) }
        Self.runOpen(["-na", "Ghostty.app", "--args", "-e", "/bin/zsh", scriptURL.path])
    }


    /// Launches Terminal.app with the wrapper script (LaunchServices default handler as a last resort).
    private static func launchTerminal(_ scriptURL: URL) {

        // Terminal.app always executes a `.command` file passed to it. If that ever
        // fails, fall back to LaunchServices' default handler for `.command`.
        if !Self.runOpen(["-a", "Terminal", scriptURL.path]) {
            Self.runOpen([scriptURL.path])
        }
    }


    /// Whether an app with the given bundle identifier is installed.
    private static func isInstalled(_ bundleID: String) -> Bool {

        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }


    /// Runs `/usr/bin/open` with the given arguments.
    ///
    /// - Returns: `true` if `open` exited cleanly (the target app was found and launched).
    @discardableResult
    private static func runOpen(_ arguments: [String]) -> Bool {

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = arguments
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }


    /// Removes the quarantine attribute from a freshly written script so Terminal runs
    /// it without a Gatekeeper prompt. Harmless if the attribute is absent.
    private static func stripQuarantine(_ url: URL) {

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xattr")
        process.arguments = ["-d", "com.apple.quarantine", url.path]
        try? process.run()
        process.waitUntilExit()
    }


    /// Writes a premium, self-cleaning wrapper script and returns its URL.
    private static func writeWrapperScript(directory: String, fileName: String, command: String) -> URL? {

        let dir = Self.shellQuoted(directory)
        let name = Self.shellQuoted(fileName)
        let display = Self.shellQuoted(command)

        // Dynamic values are passed as printf `%s` arguments (single-quoted) so user
        // content can never be misread as escape sequences. The command itself is raw
        // shell — `$FILE` was already shell-quoted by the caller.
        let body = """
        #!/bin/zsh -l
        [ -f "$HOME/.zshrc" ] && source "$HOME/.zshrc" 2>/dev/null
        cd \(dir) || { printf '\\033[38;5;203m✗ could not open %s\\033[0m\\n' \(dir); printf 'Press ⏎ to close'; read; rm -f "$0"; exit 1; }
        printf '\\033]0;CodeDraft Runner · %s\\007' \(name)
        printf '\\n\\033[38;5;75m▸ CodeDraft Runner\\033[0m  \\033[38;5;245m%s\\033[0m\\n' \(name)
        printf '\\033[38;5;245m  $ %s\\033[0m\\n\\n' \(display)
        __cd_start=$SECONDS
        \(command)
        __cd_status=$?
        __cd_elapsed=$(( SECONDS - __cd_start ))
        printf '\\n'
        if [ $__cd_status -eq 0 ]; then
          printf '\\033[38;5;78m● done\\033[0m  \\033[38;5;245mexit 0 · %ss\\033[0m\\n' "$__cd_elapsed"
        else
          printf '\\033[38;5;203m● failed\\033[0m  \\033[38;5;245mexit %s · %ss\\033[0m\\n' "$__cd_status" "$__cd_elapsed"
        fi
        printf '\\033[38;5;245mPress ⏎ to close this window\\033[0m'
        read
        rm -f "$0"
        """

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodeDraftRunner-\(UUID().uuidString).command")
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            Self.stripQuarantine(url)
            return url
        } catch {
            return nil
        }
    }


    /// Wraps a string in single quotes, safely escaping embedded single quotes for POSIX shells.
    private static func shellQuoted(_ string: String) -> String {

        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}


// MARK: - Settings View

struct RunnerSettingsView: View {

    @State private var runners: [RunnerConfig] = UserDefaults.standard[.runners].compactMap(RunnerConfig.init(dictionary:))
    @State private var selection: String?
    @AppStorage(.runnerTerminal) private var runnerTerminal


    var body: some View {

        VStack(alignment: .leading, spacing: 0) {
            Text("Configure named runners that appear in the toolbar play button.", tableName: "RunnerSettings")
                .foregroundStyle(.secondary)
                .controlSize(.small)
                .padding(.bottom, 10)

            Picker(selection: $runnerTerminal) {
                ForEach(RunnerTerminal.allCases) { terminal in
                    Text(terminal.label).tag(terminal.rawValue)
                }
            } label: {
                Text("Open scripts in:", tableName: "RunnerSettings")
            }
            .pickerStyle(.menu)
            .fixedSize()
            .padding(.bottom, 12)

            HStack(alignment: .top, spacing: 0) {
                // Runner list
                List(self.runners, selection: $selection) { runner in
                    RunnerRow(runner: runner)
                        .tag(runner.id)
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                .frame(minHeight: 200)
                .animation(.spring(duration: 0.25), value: self.runners)

                // Detail / empty state
                VStack {
                    if let runner = self.runners.first(where: { $0.id == self.selection }) {
                        RunnerDetailView(runner: runner) { updated in
                            self.save(updated)
                        }
                        .transition(.opacity)
                    } else {
                        ContentUnavailableView("Select a Runner", systemImage: "play.circle", description: Text("Select a runner on the left to edit it."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: 260)
                .animation(.spring(duration: 0.2), value: self.selection)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator, lineWidth: 0.5))

            // Add / Remove bar
            HStack(spacing: 0) {
                Button(action: self.addRunner) {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.borderless)
                .help("Add runner")

                Divider().frame(height: 20)

                Button(action: self.removeSelected) {
                    Image(systemName: "minus")
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.borderless)
                .help("Remove selected runner")
                .disabled(self.selection == nil)

                Spacer()
            }
            .padding(.horizontal, 4)
            .background(.windowBackground)
            .overlay(alignment: .top) {
                Divider()
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.separator, lineWidth: 0.5)
                    .padding(.top, -6)
                    .clipped()
            )
            .padding(.top, -6)
        }
        .padding()
        .fixedSize(horizontal: false, vertical: true)
    }


    private func persist() {

        UserDefaults.standard[.runners] = self.runners.map(\.dictionary)
    }


    private func addRunner() {

        let runner = RunnerConfig(name: "New Runner", command: "bash $FILE")
        self.runners.append(runner)
        self.persist()
        self.selection = runner.id
    }


    private func removeSelected() {

        guard let id = self.selection else { return }
        self.runners.removeAll { $0.id == id }
        self.persist()
        self.selection = self.runners.last?.id
    }


    private func save(_ runner: RunnerConfig) {

        guard let idx = self.runners.firstIndex(where: { $0.id == runner.id }) else { return }
        self.runners[idx] = runner
        self.persist()
    }
}


private struct RunnerRow: View {

    let runner: RunnerConfig


    var body: some View {

        VStack(alignment: .leading, spacing: 2) {
            Text(runner.name.isEmpty ? "Untitled" : runner.name)
                .font(.body)
            Text(runner.command)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}


private struct RunnerDetailView: View {

    var runner: RunnerConfig
    var onSave: (RunnerConfig) -> Void

    @State private var name: String
    @State private var command: String


    init(runner: RunnerConfig, onSave: @escaping (RunnerConfig) -> Void) {

        self.runner = runner
        self.onSave = onSave
        self._name = State(initialValue: runner.name)
        self._command = State(initialValue: runner.command)
    }


    var body: some View {

        Form {
            LabeledContent("Name:") {
                TextField("Run Python", text: $name)
                    .onChange(of: self.name) { _, _ in self.commit() }
            }

            LabeledContent("Command:") {
                TextField("python3 $FILE", text: $command)
                    .font(.system(.body, design: .monospaced))
                    .onChange(of: self.command) { _, _ in self.commit() }
            }

            LabeledContent("") {
                Text("Use $FILE for the document path.")
                    .foregroundStyle(.secondary)
                    .controlSize(.small)
            }
        }
        .padding()
        .onChange(of: self.runner.id) { _, _ in
            // Reset fields when selection changes
            self.name = self.runner.name
            self.command = self.runner.command
        }
    }


    private func commit() {

        var updated = self.runner
        updated.name = self.name
        updated.command = self.command
        self.onSave(updated)
    }
}


// MARK: - Preview

#Preview {
    RunnerSettingsView()
        .scenePadding()
        .frame(width: 580)
}
