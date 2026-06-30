import BufferKit
import SearchKit

public final class ScanEngine: EditorEngine, @unchecked Sendable {
    public let buffer: DocumentBuffer
    public let tier: EngineTier = .scan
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
        let budget = policy.render.charBudgetPerFrame ?? 8192
        if policy.viewMode == .hex {
            return await renderHex(viewport: viewport, budget: budget)
        }
        let text = (try? await buffer.read(lineRange: viewport)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        let lines = text.components(separatedBy: "\n")
        // apply char budget: cap total chars across all lines
        var result: [String] = []
        var remaining = budget
        for line in lines {
            if remaining <= 0 { break }
            let clamped = line.count <= remaining ? line : String(line.prefix(remaining))
            result.append(clamped)
            remaining -= clamped.count
        }
        return RenderedLines(lines: result)
    }

    private func renderHex(viewport: Range<Int>, budget: Int) async -> RenderedLines {
        let byteLen = await buffer.byteLength
        guard byteLen > 0 else { return RenderedLines(lines: []) }
        let bytesPerRow = 16
        let startRow = viewport.lowerBound
        let rowCount = min(viewport.count, budget / (bytesPerRow * 3 + 18))
        let startByte = startRow * bytesPerRow
        let endByte = min(byteLen, startByte + rowCount * bytesPerRow)
        guard startByte < endByte else { return RenderedLines(lines: []) }
        let bytes = (try? await buffer.read(byteRange: startByte ..< endByte)) ?? []
        var lines: [String] = []
        var i = 0
        while i < bytes.count {
            let rowBytes = bytes[i ..< min(i + bytesPerRow, bytes.count)]
            let addr = String(format: "%08X", startByte + i)
            let hex = rowBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = rowBytes.map { b -> Character in
                (b >= 0x20 && b < 0x7F) ? Character(UnicodeScalar(b)) : "."
            }
            let asciiStr = String(ascii)
            lines.append("\(addr)  \(hex.padding(toLength: bytesPerRow * 3 - 1, withPad: " ", startingAt: 0))  \(asciiStr)")
            i += bytesPerRow
        }
        return RenderedLines(lines: lines)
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
