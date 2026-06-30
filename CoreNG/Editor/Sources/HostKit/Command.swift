import Foundation

public struct KeyShortcut: Sendable, Equatable {
    public let key: String
    public let modifiers: Int // NSEvent.ModifierFlags raw value
    public init(key: String, modifiers: Int = 0) { self.key = key; self.modifiers = modifiers }
}

public struct Command: Identifiable, @unchecked Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let symbolName: String?
    public let shortcut: KeyShortcut?
    public let isEnabled: @MainActor () -> Bool
    public let run: @MainActor () -> Void

    public init(id: String, title: String, subtitle: String? = nil, symbolName: String? = nil,
                shortcut: KeyShortcut? = nil,
                isEnabled: @escaping @MainActor () -> Bool = { true },
                run: @escaping @MainActor () -> Void) {
        self.id = id; self.title = title; self.subtitle = subtitle
        self.symbolName = symbolName; self.shortcut = shortcut
        self.isEnabled = isEnabled; self.run = run
    }
}

@MainActor
public final class CommandRegistry {
    private var store: [String: Command] = [:]
    private var continuations: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init() {}

    public func register(_ cmds: [Command]) {
        for c in cmds { store[c.id] = c }
        fire()
    }

    public func unregister(ids: [String]) {
        for id in ids { store.removeValue(forKey: id) }
        fire()
    }

    public func all() -> [Command] { Array(store.values) }

    public func command(id: String) -> Command? { store[id] }

    public var changes: AsyncStream<Void> {
        AsyncStream { cont in
            let key = UUID()
            continuations[key] = cont
            cont.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in self?.continuations.removeValue(forKey: key) }
            }
        }
    }

    private func fire() {
        for cont in continuations.values { cont.yield(()) }
    }
}

public protocol CommandProviding {
    func provideCommands() -> [Command]
}
