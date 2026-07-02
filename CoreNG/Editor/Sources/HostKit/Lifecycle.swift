import Foundation

public enum DocumentEvent: Sendable, Equatable {
    case didOpen
    case willSave
    case didSave
    case willClose
    case autosaveTick
}

public final class DocumentLifecycle: Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var continuations: [UUID: AsyncStream<DocumentEvent>.Continuation] = [:]

    public init() {}

    public var events: AsyncStream<DocumentEvent> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock { continuations[key] = cont }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations.removeValue(forKey: key) }
            }
        }
    }

    public func emit(_ event: DocumentEvent) {
        let conts = lock.withLock { Array(continuations.values) }
        for cont in conts { cont.yield(event) }
    }
}

public protocol LifecycleObserving: AnyObject {
    func handle(_ event: DocumentEvent) async
}
