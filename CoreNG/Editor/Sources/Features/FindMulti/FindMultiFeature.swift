import Foundation
import HostKit
import SearchKit

// MARK: - PRP-10/19 Multi-cursor (⌘D add-next-match, ⌘⇧L select-all-matches)
//
// Both commands operate directly on the rich editor's `NSTextView.selectedRanges` via the
// `ctx.surfaces.addNextCaretMatch` / `.selectAllCaretMatches` seams (see `CodeEditorView`'s
// multi-caret section) — AppKit's native multi-insertion-point mechanism, so typing/deleting
// at every caret is one storage edit, one undo, for free. This feature is just the command/
// shortcut plumbing + search history; it owns no selection state of its own.
//
// Builds on Find (Feature 2) — shares SearchKit history but is a separate feature.

#if canImport(AppKit)
import AppKit

@MainActor
public final class FindMultiFeature: AppFeature {

    private var controllers: [(key: ObjectIdentifier, ctrl: FindMultiController)] = []
    private var shortcutMonitor: Any?
    let history: FindHistoryStore

    public init() {
        self.history = FindHistoryStore.shared
    }

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "find.addNextMatch",
                title: "Add Next Match",
                subtitle: "⌘D — Add the next occurrence to the selection",
                symbolName: "text.cursor",
                shortcut: KeyShortcut(
                    key: "d",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)
                ),
                run: { [weak self] in self?.frontController()?.addNextMatch() }
            ),
            Command(
                id: "find.selectAllMatches",
                title: "Select All Occurrences",
                subtitle: "⌘⇧L — Select every occurrence of the current selection at once",
                symbolName: "selection.pin.in.out",
                shortcut: KeyShortcut(
                    key: "l",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)
                ),
                run: { [weak self] in self?.frontController()?.selectAllMatches() }
            ),
        ])
        installShortcutMonitor()
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = FindMultiController(ctx: ctx, history: history)
        let key = ObjectIdentifier(ctx.buffer)
        controllers.append((key, ctrl))

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeAll { $0.key == key }
                    }
                }
            }
        }
    }

    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
            case ([.command], "d"):
                self.frontController()?.addNextMatch(); return nil
            case ([.command, .shift], "l"):
                self.frontController()?.selectAllMatches(); return nil
            default:
                return event
            }
        }
    }

    /// Newest controller attached to the key window; falls back to the newest overall so a
    /// shortcut fired before any window has become key yet still lands somewhere sensible.
    private func frontController() -> FindMultiController? {
        let keyWin = NSApp.keyWindow ?? NSApp.mainWindow
        return controllers.last(where: { $0.ctrl.hostWindow != nil && $0.ctrl.hostWindow === keyWin })?.ctrl
            ?? controllers.last?.ctrl
    }
}

// MARK: - FindMultiController

@MainActor
final class FindMultiController {
    private let ctx: DocumentContext
    private let history: FindHistoryStore

    init(ctx: DocumentContext, history: FindHistoryStore) {
        self.ctx = ctx
        self.history = history
    }

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }

    /// ⌘D: add the next occurrence of the current selection as one more caret.
    func addNextMatch() {
        recordSelectionInHistory()
        ctx.surfaces.addNextCaretMatch?()
    }

    /// ⌘⇧L: select every occurrence of the current selection at once.
    func selectAllMatches() {
        recordSelectionInHistory()
        ctx.surfaces.selectAllCaretMatches?()
    }

    private func recordSelectionInHistory() {
        if let text = ctx.surfaces.editorSelectedText?(), !text.isEmpty {
            history.push(text)
        }
    }
}

#else
@MainActor
public final class FindMultiFeature: AppFeature {
    public init() {}
}
#endif

// MARK: - FindHistoryStore (MRU, persisted per process)

/// Thread-safe MRU search history. Persisted to UserDefaults per-process, capped at 50 entries.
public final class FindHistoryStore: @unchecked Sendable {
    public static let shared = FindHistoryStore()

    private let lock = NSLock()
    private var _entries: [String] = []
    private let maxEntries = 50
    private let userDefaultsKey = "ng.find.history"

    public init() {
        let saved = UserDefaults.standard.stringArray(forKey: userDefaultsKey) ?? []
        _entries = saved
    }

    /// Push a query to the top of the MRU (deduplicates and caps at maxEntries).
    public func push(_ query: String) {
        lock.withLock {
            _entries.removeAll { $0 == query }
            _entries.insert(query, at: 0)
            if _entries.count > maxEntries {
                _entries = Array(_entries.prefix(maxEntries))
            }
        }
        persist()
    }

    /// Most-recent-first ordered entries.
    public var entries: [String] {
        lock.withLock { _entries }
    }

    /// Clear all history.
    public func clear() {
        lock.withLock { _entries = [] }
        persist()
    }

    private func persist() {
        let snapshot = lock.withLock { _entries }
        UserDefaults.standard.set(snapshot, forKey: userDefaultsKey)
    }
}
