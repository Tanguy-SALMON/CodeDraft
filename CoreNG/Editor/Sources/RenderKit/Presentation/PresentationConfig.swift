import AppKit

public final class PresentationConfig {
    public var showGutter: Bool = true
    public var showInvisibles: Bool = false
    public var softWrap: Bool = false
    public var indent: IndentSettings = .default

    public weak var markerProvider: GutterMarkerProvider?

    public init() {}
}

public protocol GutterMarkerProvider: AnyObject {
    func markers(forLine line: Int) -> [GutterMarker]
}

public struct GutterMarker: Sendable {
    public var symbol: String
    public var color: NSColor
    public init(symbol: String, color: NSColor) { self.symbol = symbol; self.color = color }
}
