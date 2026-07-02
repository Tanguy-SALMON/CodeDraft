import Foundation

public struct StatusItemSection: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let items: [StatusMenuItem]
    public init(id: String, title: String, items: [StatusMenuItem]) {
        self.id = id; self.title = title; self.items = items
    }
}

public struct StatusMenuItem: Sendable, Identifiable {
    public let id: String
    public let label: String
    public let symbolName: String?
    public let action: @MainActor @Sendable () -> Void
    public init(id: String, label: String, symbolName: String? = nil, action: @escaping @MainActor @Sendable () -> Void) {
        self.id = id; self.label = label; self.symbolName = symbolName; self.action = action
    }
}

public struct StatusStripChip: Sendable, Identifiable {
    public let id: String
    public let label: String
    public let symbolName: String?
    public let action: (@MainActor @Sendable () -> Void)?
    public init(id: String, label: String, symbolName: String? = nil, action: (@MainActor @Sendable () -> Void)? = nil) {
        self.id = id; self.label = label; self.symbolName = symbolName; self.action = action
    }
}

public final class StatusContributions: Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var sections: [String: StatusItemSection] = [:]
    private nonisolated(unsafe) var chips: [String: StatusStripChip] = [:]
    private nonisolated(unsafe) var continuations: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init() {}

    public func contribute(section: StatusItemSection) {
        lock.withLock { sections[section.id] = section }
        fire()
    }

    public func contribute(chip: StatusStripChip) {
        lock.withLock { chips[chip.id] = chip }
        fire()
    }

    public func removeSection(id: String) {
        lock.withLock { sections.removeValue(forKey: id) }
        fire()
    }

    public func removeChip(id: String) {
        lock.withLock { chips.removeValue(forKey: id) }
        fire()
    }

    public func allSections() -> [StatusItemSection] { lock.withLock { Array(sections.values) } }
    public func allChips() -> [StatusStripChip] { lock.withLock { Array(chips.values) } }

    public var changes: AsyncStream<Void> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock { continuations[key] = cont }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations.removeValue(forKey: key) }
            }
        }
    }

    private func fire() {
        let conts = lock.withLock { Array(continuations.values) }
        for cont in conts { cont.yield(()) }
    }
}
