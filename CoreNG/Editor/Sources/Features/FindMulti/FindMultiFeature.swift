import Foundation
import HostKit
import SearchKit
import EditKit
import BufferKit

// MARK: - PRP-19 Multi-Cursor Find (#19)
//
// ⌘D: add next match of current selection to multi-cursor selection set.
// Multi-cursor edit = one undo (via applyCompound in EditSession, already the case).
// Search history MRU persisted per process via FindHistoryStore.
//
// Builds on Find (Feature 2) — shares SearchKit but is a separate feature.

#if canImport(AppKit)
import AppKit

@MainActor
public final class FindMultiFeature: AppFeature {

    private var controllers: [ObjectIdentifier: FindMultiController] = [:]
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
                run: { [weak self] in self?.addNextMatchInFrontDocument() }
            )
        ])
        installShortcutMonitor()
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = FindMultiController(ctx: ctx, history: history)
        let key = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "d" {
                self.addNextMatchInFrontDocument()
                return nil
            }
            return event
        }
    }

    private func addNextMatchInFrontDocument() {
        guard let ctrl = controllers.values.first else { return }
        ctrl.addNextMatch()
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

    /// ⌘D: add next occurrence of the current primary selection to the multi-cursor set.
    func addNextMatch() {
        // Record the current selection text in history (best-effort, non-blocking)
        Task { @MainActor in
            let sel = ctx.editor.selections.items.last
            if let sel, !sel.isCaret {
                let bytes = (try? await ctx.buffer.read(byteRange: sel.range)) ?? []
                if let text = String(bytes: bytes, encoding: .utf8), !text.isEmpty {
                    history.push(text)
                }
            }
            // Delegate to EditSession.addNextOccurrence (already in EditKit)
            await ctx.editor.addNextOccurrence()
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
