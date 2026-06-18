//
//  PluginGrants.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  Persists the user's capability consent per plugin. A grant is tied to a
//  fingerprint of the exact capability set that was approved, so a plugin update
//  that widens its capabilities re-prompts rather than silently inheriting the
//  old consent.
//

import Foundation

enum PluginGrants {

    private static let defaults = UserDefaults.standard

    private static func key(for id: String) -> String { "plugin.grant.\(id)" }

    /// A stable string describing exactly which capabilities were requested.
    static func fingerprint(_ capabilities: PluginManifest.Capabilities?) -> String {
        guard let capabilities else { return "none" }
        return [
            "r:\(capabilities.readBuffer)",
            "m:\(capabilities.modifyBuffer)",
            "p:\(capabilities.panel)",
            "x:\(capabilities.process)",
            "f:\(capabilities.filesystem.rawValue)",
            "n:\(capabilities.network.sorted().joined(separator: ","))",
        ].joined(separator: "|")
    }

    /// True only when the stored grant matches the manifest's current capabilities.
    static func isGranted(_ manifest: PluginManifest) -> Bool {
        self.defaults.string(forKey: self.key(for: manifest.id)) == self.fingerprint(manifest.capabilities)
    }

    static func grant(_ manifest: PluginManifest) {
        self.defaults.set(self.fingerprint(manifest.capabilities), forKey: self.key(for: manifest.id))
    }

    static func revoke(_ manifest: PluginManifest) {
        self.defaults.removeObject(forKey: self.key(for: manifest.id))
    }
}
