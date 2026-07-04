import BufferKit
import SearchKit

public enum EngineTier: String, Sendable, Equatable {
    case rich, fast, scan
    /// Clean-room large-file text tier: read-mostly, virtualized `LargeTextView`
    /// (windowed line fetch, no syntax highlighting). Routed to `.hugeText` surface.
    case huge
}

public enum ViewMode: Sendable, Equatable {
    case text, hex, columns, follow, image
}

public enum HighlightStrategy: Sendable, Equatable {
    case full
    case visibleOnly
    case levelColoring
    case hunkColoring
    case none
}

public struct RenderPolicy: Sendable {
    public var softWrap: Bool
    public var showInvisibles: Bool
    public var charBudgetPerFrame: Int?
    public init(softWrap: Bool, showInvisibles: Bool, charBudgetPerFrame: Int? = nil) {
        self.softWrap = softWrap
        self.showInvisibles = showInvisibles
        self.charBudgetPerFrame = charBudgetPerFrame
    }
}

public struct RenderedLines: Sendable {
    public let lines: [String]
    public init(lines: [String]) { self.lines = lines }
}

public protocol EditorEngine: AnyObject, Sendable {
    var buffer: DocumentBuffer { get }
    var tier: EngineTier { get }
    var capabilities: Capability { get }
    var statusLabel: String { get }

    func supports(_ cap: Capability) -> Bool
    func render(viewport: Range<Int>) async -> RenderedLines
    func insert(_ bytes: [UInt8], at offset: Int) async throws
    func delete(_ range: Range<Int>) async throws
    func search(_ query: SearchQuery) -> AsyncStream<Match>
    func promote() async -> any EditorEngine
}

public extension EditorEngine {
    func supports(_ cap: Capability) -> Bool { capabilities.contains(cap) }
}
