import Foundation
import HighlightKit

public protocol ThemeProviding: Sendable {
    var current: Theme { get }
    var changes: AsyncStream<Theme> { get }
}

public final class ThemeProvider: ThemeProviding, Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var _current: Theme
    private nonisolated(unsafe) var continuations: [UUID: AsyncStream<Theme>.Continuation] = [:]

    public init(initial: Theme = .defaultLight) {
        _current = initial
    }

    public var current: Theme { lock.withLock { _current } }

    public func set(_ theme: Theme) {
        lock.withLock { _current = theme }
        let conts = lock.withLock { Array(continuations.values) }
        for cont in conts { cont.yield(theme) }
    }

    public var changes: AsyncStream<Theme> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock { continuations[key] = cont }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations.removeValue(forKey: key) }
            }
        }
    }
}
