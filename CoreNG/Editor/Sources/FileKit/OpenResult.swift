import Foundation
import BufferKit

public enum OpenProgress: Sendable {
    case opened(byteCount: Int)
    case lineIndexed(upTo: Int)
    case completed
}

public struct OpenMetadata: Sendable {
    public let url: URL
    public var encoding: TextEncoding
    public let hadBOM: Bool
    public let lineEnding: LineEnding
    public let isBinary: Bool
    public let byteCount: Int
    public let isReadOnly: Bool
    public let confidence: Double
    public let modificationDate: Date?

    public init(url: URL, encoding: TextEncoding, hadBOM: Bool, lineEnding: LineEnding,
                isBinary: Bool, byteCount: Int, isReadOnly: Bool, confidence: Double,
                modificationDate: Date?) {
        self.url = url
        self.encoding = encoding
        self.hadBOM = hadBOM
        self.lineEnding = lineEnding
        self.isBinary = isBinary
        self.byteCount = byteCount
        self.isReadOnly = isReadOnly
        self.confidence = confidence
        self.modificationDate = modificationDate
    }
}

public struct OpenResult: Sendable {
    public let buffer: DocumentBuffer
    public var metadata: OpenMetadata
    public let progress: AsyncStream<OpenProgress>
    // Keep the original raw bytes for reopen(as:) — they are the mmap'd data, never mutated
    public let originalData: Data

    public init(buffer: DocumentBuffer, metadata: OpenMetadata,
                progress: AsyncStream<OpenProgress>, originalData: Data) {
        self.buffer = buffer
        self.metadata = metadata
        self.progress = progress
        self.originalData = originalData
    }
}
