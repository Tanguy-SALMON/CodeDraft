// PluginManifest.swift — Plugin manifest model + validation
// Part of the CodeDraft plugin protocol core (PRP 32).
// Foundation-only — no AppKit / SwiftUI.

import Foundation

// MARK: - PluginManifestError

enum PluginManifestError: LocalizedError {
    case unsupportedSchemaVersion(Int)
    case invalidID(String)
    case emptyField(String)
    case unsupportedEntryType(String)
    case emptyInterpreter
    case fileNotFound(URL)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
            case .unsupportedSchemaVersion(let version):
                return "Plugin manifest schemaVersion \(version) is not supported (expected 1)."
            case .invalidID(let id):
                return "Plugin id '\(id)' is invalid — must match ^[A-Za-z0-9_.-]+$ (reverse-DNS style, e.g. 'com.example.myplugin')."
            case .emptyField(let field):
                return "Plugin manifest field '\(field)' must not be empty."
            case .unsupportedEntryType(let entryType):
                return "Plugin entry type '\(entryType)' is not supported; only 'process' is currently accepted."
            case .emptyInterpreter:
                return "Plugin entry.interpreter must not be empty."
            case .fileNotFound(let url):
                return "Plugin manifest file not found: \(url.path)"
            case .decodingFailed(let reason):
                return "Failed to decode plugin manifest: \(reason)"
        }
    }
}

// MARK: - PluginManifest

/// Decoded representation of a `codedraft.plugin.json` file.
struct PluginManifest: Codable, Sendable, Equatable {

    // MARK: Nested types

    /// Describes how the plugin process is launched.
    struct Entry: Codable, Sendable, Equatable {
        /// Launch mechanism — currently only "process" is supported.
        let type: String
        /// Path to the interpreter binary (e.g. "/usr/bin/node" or "python3").
        let interpreter: String
        /// Arguments passed after the interpreter (e.g. ["main.js"]).
        let args: [String]

        init(type: String, interpreter: String, args: [String] = []) {
            self.type = type
            self.interpreter = interpreter
            self.args = args
        }

        private enum CodingKeys: String, CodingKey {
            case type, interpreter, args
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type        = try container.decode(String.self, forKey: .type)
            interpreter = try container.decode(String.self, forKey: .interpreter)
            args        = (try? container.decode([String].self, forKey: .args)) ?? []
        }
    }

    // MARK: Contributes sub-types

    struct Command: Codable, Sendable, Equatable {
        let id: String
        let title: String
        let category: String?

        init(id: String, title: String, category: String? = nil) {
            self.id = id
            self.title = title
            self.category = category
        }
    }

    struct MenuItem: Codable, Sendable, Equatable {
        let command: String
        let location: String
    }

    struct Keybinding: Codable, Sendable, Equatable {
        let command: String
        let key: String
    }

    struct Runner: Codable, Sendable, Equatable {
        let syntax: String
        let title: String
    }

    struct Panel: Codable, Sendable, Equatable {
        let id: String
        let title: String
    }

    struct Contributes: Codable, Sendable, Equatable {
        let commands: [Command]?
        let menus: [MenuItem]?
        let keybindings: [Keybinding]?
        let runners: [Runner]?
        let panels: [Panel]?

        init(
            commands: [Command]? = nil,
            menus: [MenuItem]? = nil,
            keybindings: [Keybinding]? = nil,
            runners: [Runner]? = nil,
            panels: [Panel]? = nil
        ) {
            self.commands    = commands
            self.menus       = menus
            self.keybindings = keybindings
            self.runners     = runners
            self.panels      = panels
        }
    }

    // MARK: Capabilities

    enum FileSystemAccess: String, Codable, Sendable, Equatable {
        case none
        case readonly
        case readwrite
    }

    struct Capabilities: Codable, Sendable, Equatable {
        let readBuffer: Bool
        let modifyBuffer: Bool
        let panel: Bool
        let process: Bool
        let filesystem: FileSystemAccess
        let network: [String]

        init(
            readBuffer: Bool = false,
            modifyBuffer: Bool = false,
            panel: Bool = false,
            process: Bool              = false,
            filesystem: FileSystemAccess = .none,
            network: [String]          = []
        ) {
            self.readBuffer   = readBuffer
            self.modifyBuffer = modifyBuffer
            self.panel        = panel
            self.process      = process
            self.filesystem   = filesystem
            self.network      = network
        }

        private enum CodingKeys: String, CodingKey {
            case readBuffer, modifyBuffer, panel, process, filesystem, network
        }

        /// All missing keys fall back to the safe defaults above.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            readBuffer   = (try? container.decode(Bool.self, forKey: .readBuffer)) ?? false
            modifyBuffer = (try? container.decode(Bool.self, forKey: .modifyBuffer)) ?? false
            panel        = (try? container.decode(Bool.self, forKey: .panel)) ?? false
            process      = (try? container.decode(Bool.self, forKey: .process)) ?? false
            filesystem   = (try? container.decode(FileSystemAccess.self, forKey: .filesystem)) ?? .none
            network      = (try? container.decode([String].self, forKey: .network)) ?? []
        }
    }

    // MARK: Top-level manifest fields

    let schemaVersion: Int
    let id: String
    let name: String
    let version: String
    let author: String?
    let description: String?
    let minHostVersion: String?
    let entry: Entry
    let contributes: Contributes?
    let activationEvents: [String]?
    let capabilities: Capabilities?

    init(
        schemaVersion: Int,
        id: String,
        name: String,
        version: String,
        author: String? = nil,
        description: String? = nil,
        minHostVersion: String? = nil,
        entry: Entry,
        contributes: Contributes? = nil,
        activationEvents: [String]? = nil,
        capabilities: Capabilities? = nil
    ) {
        self.schemaVersion    = schemaVersion
        self.id               = id
        self.name             = name
        self.version          = version
        self.author           = author
        self.description      = description
        self.minHostVersion   = minHostVersion
        self.entry            = entry
        self.contributes      = contributes
        self.activationEvents = activationEvents
        self.capabilities     = capabilities
    }

    // MARK: Load

    /// Read and validate a `codedraft.plugin.json` from a plugin bundle directory.
    static func load(from url: URL) throws -> PluginManifest {
        let manifestURL = url.appendingPathComponent("codedraft.plugin.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw PluginManifestError.fileNotFound(manifestURL)
        }
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw PluginManifestError.fileNotFound(manifestURL)
        }
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch {
            throw PluginManifestError.decodingFailed(error.localizedDescription)
        }
        try manifest.validate()
        return manifest
    }

    // MARK: Validate

    /// Enforce semantic constraints that cannot be expressed purely via types.
    func validate() throws {
        // schemaVersion: only 1 is currently supported.
        guard schemaVersion == 1 else {
            throw PluginManifestError.unsupportedSchemaVersion(schemaVersion)
        }

        // id: non-empty, reverse-DNS-ish pattern.
        if id.isEmpty {
            throw PluginManifestError.emptyField("id")
        }
        let idPattern = "^[A-Za-z0-9_.\\-]+$"
        let idRegex = try? NSRegularExpression(pattern: idPattern)
        let range = NSRange(id.startIndex..., in: id)
        if idRegex?.firstMatch(in: id, range: range) == nil {
            throw PluginManifestError.invalidID(id)
        }

        // name / version: must be non-empty.
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            throw PluginManifestError.emptyField("name")
        }
        if version.trimmingCharacters(in: .whitespaces).isEmpty {
            throw PluginManifestError.emptyField("version")
        }

        // entry.type: only "process" is supported.
        if entry.type != "process" {
            throw PluginManifestError.unsupportedEntryType(entry.type)
        }

        // entry.interpreter: must be non-empty.
        if entry.interpreter.trimmingCharacters(in: .whitespaces).isEmpty {
            throw PluginManifestError.emptyInterpreter
        }
    }
}
