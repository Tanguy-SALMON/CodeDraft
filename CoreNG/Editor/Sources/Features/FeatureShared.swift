import AppKit

/// A per-document feature controller bound to one editor window.
///
/// Features that mount UI per document keep an append-ordered registry of
/// `(key, ctrl)` pairs and need to route a global command (⌘F, ⌘/, ⌘L, …) to the
/// controller the user is actually looking at. Conform the controller and call
/// `controllers.frontController()` instead of hand-rolling the window lookup.
@MainActor
protocol WindowScopedController: AnyObject {
    var hostWindow: NSWindow? { get }
}

extension Array {
    /// The newest live controller whose host window is the key (else main) window —
    /// i.e. the document the user is focused on. Registries are append-ordered, so
    /// `.last` is the newest. Falls back to the newest controller overall so a
    /// shortcut fired before any window is key still lands somewhere sensible.
    @MainActor
    func frontController<C: WindowScopedController>() -> C? where Element == (key: ObjectIdentifier, ctrl: C) {
        let keyWindow = NSApp.keyWindow ?? NSApp.mainWindow
        return last(where: { $0.ctrl.hostWindow != nil && $0.ctrl.hostWindow === keyWindow })?.ctrl
            ?? last?.ctrl
    }
}

extension Dictionary where Key == ObjectIdentifier {
    /// The value bound to the key (else main) window — for feature registries keyed by
    /// buffer identity. Falls back to any value so a command fired before any window is
    /// key still lands somewhere. A bare `.values.first` is NOT a substitute: Dictionary
    /// iteration order is unspecified, so with two documents open it routinely routed
    /// commands (reformat, snippet insert, grid toggle…) to a background document.
    @MainActor
    func frontValue(window: (Value) -> NSWindow?) -> Value? {
        let keyWindow = NSApp.keyWindow ?? NSApp.mainWindow
        return values.first(where: { window($0) != nil && window($0) === keyWindow })
            ?? values.first
    }
}

// Every per-document controller already exposes `hostWindow`; conform here so the
// shared `frontController()` above can resolve the front-most one uniformly.
extension FindBarController: WindowScopedController {}
extension FindMultiController: WindowScopedController {}
extension CommentingController: WindowScopedController {}
extension GoToLineController: WindowScopedController {}
extension LineOpsController: WindowScopedController {}
