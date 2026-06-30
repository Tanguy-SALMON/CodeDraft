import BufferKit
import SearchKit

public final class RichEngine: EditorEngine, @unchecked Sendable {
    public let buffer: DocumentBuffer
    public let tier: EngineTier = .rich
    public let capabilities: Capability
    public let statusLabel: String
    let policy: Policy

    init(buffer: DocumentBuffer, policy: Policy) {
        self.buffer = buffer
        self.policy = policy
        self.capabilities = policy.capabilities
        self.statusLabel = policy.statusLabel
    }

    public func render(viewport: Range<Int>) async -> RenderedLines {
        let text = (try? await buffer.read(lineRange: viewport)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        return RenderedLines(lines: text.components(separatedBy: "\n"))
    }

    public func insert(_ bytes: [UInt8], at offset: Int) async throws {
        try await buffer.insert(bytes, at: offset)
    }

    public func delete(_ range: Range<Int>) async throws {
        try await buffer.delete(range)
    }

    public func search(_ query: SearchQuery) -> AsyncStream<Match> {
        let (stream, cont) = AsyncStream<Match>.makeStream()
        cont.finish()
        return stream
    }

    public func promote() async -> any EditorEngine { self }
}
