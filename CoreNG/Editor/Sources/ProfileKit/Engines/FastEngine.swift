import BufferKit
import SearchKit

// Tail ring buffer: fixed-capacity circular buffer of recent line-start byte offsets.
// Used for growing logs in follow mode — only the tail is re-indexed on append.
final class TailRing: @unchecked Sendable {
    private var buf: ContiguousArray<Int>
    private var head: Int = 0
    private var count: Int = 0
    let capacity: Int

    init(capacity: Int = 4096) {
        self.capacity = capacity
        self.buf = ContiguousArray(repeating: 0, count: capacity)
    }

    func push(_ offset: Int) {
        buf[head % capacity] = offset
        head = (head + 1) % capacity
        if count < capacity { count += 1 }
    }

    var recentOffsets: [Int] {
        guard count > 0 else { return [] }
        var result = [Int]()
        result.reserveCapacity(count)
        let start = count < capacity ? 0 : head
        for i in 0 ..< count {
            result.append(buf[(start + i) % capacity])
        }
        return result
    }
}

public final class FastEngine: EditorEngine, @unchecked Sendable {
    public let buffer: DocumentBuffer
    public let tier: EngineTier = .fast
    public let capabilities: Capability
    public let statusLabel: String
    let policy: Policy
    let tailRing: TailRing

    init(buffer: DocumentBuffer, policy: Policy) {
        self.buffer = buffer
        self.policy = policy
        self.capabilities = policy.capabilities
        self.statusLabel = policy.statusLabel
        self.tailRing = TailRing()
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

    public func promote() async -> any EditorEngine {
        var richPol = policy
        richPol.tier = .rich
        richPol.capabilities = policy.capabilities.union(.richDefaults)
        richPol.render.softWrap = true
        richPol.statusLabel = policy.statusLabel
        return RichEngine(buffer: buffer, policy: richPol)
    }

    // Called by FS-watch on append: index only new tail bytes and push line starts into ring.
    public func appendedBytes(_ newBytes: [UInt8], at startOffset: Int) {
        var off = startOffset
        for b in newBytes {
            if b == 0x0A { tailRing.push(off + 1) }
            off += 1
        }
    }
}
