import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// The terminal application to use when running scripts.
public enum TerminalChoice: String, CaseIterable, Sendable, Codable {
    /// The system-default Terminal.app.
    case terminal = "Terminal"
    /// iTerm2, if installed.
    case iterm = "iTerm"
    /// Ghostty, if installed.
    case ghostty = "Ghostty"
    /// Automatically select the first installed terminal from the preference order.
    case automatic = "Automatic"

    /// Human-readable display name shown in preferences UI.
    public var displayName: String { rawValue }

    /// Preference order for `.automatic` resolution.
    private static let preferenceOrder: [TerminalChoice] = [.iterm, .ghostty, .terminal]

    /// Resolves `.automatic` to the first installed terminal, falling back to Terminal.app.
    /// Other choices are returned unchanged.
    public func resolved() -> TerminalChoice {
        guard self == .automatic else { return self }
#if canImport(AppKit)
        for choice in Self.preferenceOrder {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: choice.bundleID) != nil {
                return choice
            }
        }
#endif
        return .terminal
    }

    /// The macOS bundle identifier for this terminal.
    public var bundleID: String {
        switch self {
        case .terminal:  return "com.apple.Terminal"
        case .iterm:     return "com.googlecode.iterm2"
        case .ghostty:   return "com.mitchellh.ghostty"
        case .automatic: return "com.apple.Terminal"
        }
    }
}

/// Persisted runner preferences (terminal choice).
///
/// Stored in `UserDefaults.standard` under a namespaced key so they don't
/// collide with other preferences.
public final class RunnerSettings: @unchecked Sendable {

    public static let shared = RunnerSettings()

    private let defaults: UserDefaults
    private let terminalKey = "runner.terminalChoice"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The user's preferred terminal. Defaults to `.automatic`.
    public var terminalChoice: TerminalChoice {
        get {
            guard let raw = defaults.string(forKey: terminalKey),
                  let choice = TerminalChoice(rawValue: raw)
            else { return .automatic }
            return choice
        }
        set {
            defaults.set(newValue.rawValue, forKey: terminalKey)
        }
    }

    /// The effective (resolved) terminal — never `.automatic`.
    public var resolvedTerminal: TerminalChoice {
        terminalChoice.resolved()
    }
}
