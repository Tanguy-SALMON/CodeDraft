import Foundation

public enum OpenOutcome: Sendable {
    case openText(URL)
    case openTransformed(temp: URL, displayName: String, syntax: String?)
    /// Open an extracted folder. Until P02 (Project mode), AppShell reveals it in Finder.
    case openFolder(URL, displayName: String)
    case handled
}

public protocol OpenInterceptor: Sendable {
    func intercept(_ url: URL) async -> OpenOutcome?
}

public final class OpenRouter: Sendable {
    private let lock = NSLock()
    private var interceptors: [any OpenInterceptor] = []

    public init() {}

    public func add(_ interceptor: any OpenInterceptor) {
        lock.withLock { interceptors.append(interceptor) }
    }

    public func route(_ url: URL) async -> OpenOutcome {
        let current = lock.withLock { interceptors }
        for i in current {
            if let outcome = await i.intercept(url) { return outcome }
        }
        return .openText(url)
    }
}
