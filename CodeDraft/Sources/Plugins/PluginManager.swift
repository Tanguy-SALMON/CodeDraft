//
//  PluginManager.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  Discovers installed plugins, registers their declarative contributions, and
//  routes command invocations. Plugins live in ~/.local/CodeDraft/Plugins/<id>/
//  (next to the draft archive). Processes are spawned lazily — nothing runs
//  until a contributed command is actually invoked — and consent is requested
//  on first use.
//

import AppKit

@MainActor
final class PluginManager {

    struct LoadedPlugin {
        let manifest: PluginManifest
        let folder: URL
        let connection: PluginConnection
    }

    struct MenuCommand {
        let commandID: String
        let title: String
        let pluginName: String
    }

    static let pluginsDirectory: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: ".local/CodeDraft/Plugins", directoryHint: .isDirectory)

    private(set) var plugins: [String: LoadedPlugin] = [:]
    private var commandIndex: [String: String] = [:]   // commandID → pluginID

    private var hostVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    // MARK: - Discovery

    /// Scans the plugins directory, (re)loading every valid manifest. Malformed
    /// plugins are skipped with a log line — never fatal.
    func discover() {
        // Tear down any running connections from a previous scan.
        for plugin in self.plugins.values {
            let connection = plugin.connection
            Task { await connection.close() }
        }
        self.plugins.removeAll()
        self.commandIndex.removeAll()

        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: Self.pluginsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return   // No plugins directory yet — nothing to do.
        }

        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            do {
                let manifest = try PluginManifest.load(from: entry)
                guard self.plugins[manifest.id] == nil else {
                    NSLog("[Plugins] duplicate id '%@' — skipping %@", manifest.id, entry.lastPathComponent)
                    continue
                }
                let connection = PluginConnection(manifest: manifest, folder: entry, host: .shared, hostVersion: self.hostVersion)
                self.plugins[manifest.id] = LoadedPlugin(manifest: manifest, folder: entry, connection: connection)
                for command in manifest.contributes?.commands ?? [] {
                    self.commandIndex[command.id] = manifest.id
                }
                NSLog("[Plugins] loaded '%@' (%@) — %d command(s)", manifest.name, manifest.id, manifest.contributes?.commands?.count ?? 0)
            } catch {
                NSLog("[Plugins] skipped %@: %@", entry.lastPathComponent, error.localizedDescription)
            }
        }
    }

    /// Every contributed command, sorted by title — for menu population.
    func menuCommands() -> [MenuCommand] {
        self.plugins.values
            .flatMap { plugin in
                (plugin.manifest.contributes?.commands ?? []).map {
                    MenuCommand(commandID: $0.id, title: $0.title, pluginName: plugin.manifest.name)
                }
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // MARK: - Invocation

    /// Runs a contributed command: requests consent if needed, lazily spawns the
    /// plugin, and dispatches `command/execute`.
    func invoke(commandID: String) {
        guard let pluginID = self.commandIndex[commandID],
              let plugin = self.plugins[pluginID] else { return }
        Task { await self.run(plugin, commandID: commandID) }
    }

    private func run(_ plugin: LoadedPlugin, commandID: String) async {
        if !PluginGrants.isGranted(plugin.manifest) {
            let approved = await PluginConsentPresenter.present(plugin.manifest)
            guard approved else { return }
            PluginGrants.grant(plugin.manifest)
        }

        let documentURI = PluginHost.shared.currentDocumentURI()
        do {
            _ = try await plugin.connection.executeCommand(commandID, documentURI: documentURI)
        } catch {
            NSLog("[Plugins] command '%@' failed: %@", commandID, error.localizedDescription)
            if let host = NSApp.keyWindow?.contentView {
                RunnerHUD.show(in: host,
                               symbol: "exclamationmark.triangle",
                               message: "Plugin “\(plugin.manifest.name)” failed",
                               isError: true)
            }
        }
    }

    // MARK: - Teardown

    /// Terminates every running plugin process. Called on app quit.
    func reapAll() {
        for plugin in self.plugins.values {
            let connection = plugin.connection
            Task { await connection.close() }
        }
    }
}
