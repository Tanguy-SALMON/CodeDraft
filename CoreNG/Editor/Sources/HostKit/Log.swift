import Foundation
import os

/// Unified logging for CodeDraft — the macOS equivalent of the Linux journal.
///
/// Everything goes to the system log under subsystem `com.codedraft.CodeDraft`, so it can be
/// streamed or queried from a terminal without attaching a debugger:
///
///     log stream --predicate 'subsystem == "com.codedraft.CodeDraft"' --level debug --style compact
///     log show   --predicate 'subsystem == "com.codedraft.CodeDraft"' --last 5m --info --debug
///
/// Filter by category, e.g. only the hotkey path:
///
///     log stream --predicate 'subsystem == "com.codedraft.CodeDraft" AND category == "hotkeys"'
///
/// Categories are coarse on purpose — one per subsystem of interest.
public enum Log {
    public static let subsystem = "com.codedraft.CodeDraft"

    /// App/feature lifecycle: bootstrap, registration, window build.
    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    /// Keyboard shortcuts: monitor install + every fire decision.
    public static let hotkeys = Logger(subsystem: subsystem, category: "hotkeys")
    /// Command palette: summon/dismiss, command dispatch.
    public static let palette = Logger(subsystem: subsystem, category: "palette")
    /// Draft archive + draft-search panel.
    public static let drafts = Logger(subsystem: subsystem, category: "drafts")
    /// Code runner: resolve target, execute.
    public static let runner = Logger(subsystem: subsystem, category: "runner")
}
