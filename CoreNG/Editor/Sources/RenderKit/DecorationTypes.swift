import AppKit
import HighlightKit

public struct RenderDecoration: Sendable {
    public let range: Range<Int>
    public let kind: RenderDecorationKind
    public let id: AnyHashable
    public init(range: Range<Int>, kind: RenderDecorationKind, id: AnyHashable) {
        self.range = range; self.kind = kind; self.id = id
    }
}

public enum RenderDecorationKind: Sendable {
    case gutterMarker(symbolName: String, tint: ThemeColor)
    case inlineRun(tint: ThemeColor)
    case leftBorder(tint: ThemeColor)
    case background(tint: ThemeColor)
}

public protocol ViewportDecorationSource: AnyObject {
    func decorations(inByteRange range: Range<Int>) -> [RenderDecoration]
}

struct DecorationDrawCmd {
    enum Shape {
        case gutterRect(NSRect, NSColor)
        case fillRect(NSRect, NSColor)
        case borderRect(NSRect, NSColor)
        case gutterText(String, NSPoint, NSColor)
    }
    let deco: RenderDecoration
    let rect: NSRect
    let shape: Shape
}

func decoFilterByRange(_ decos: [RenderDecoration], visibleRange: Range<Int>) -> [RenderDecoration] {
    guard !visibleRange.isEmpty else { return [] }
    return decos.filter { $0.range.upperBound > visibleRange.lowerBound && $0.range.lowerBound < visibleRange.upperBound }
}

func decoGutterRect(line: Int, metrics: ViewportMetrics, scrollScale: CGFloat, gutterWidth: CGFloat) -> NSRect {
    let y = metrics.frameY(forLine: line, scrollScale: scrollScale)
    return NSRect(x: 0, y: y, width: gutterWidth, height: metrics.lineHeight)
}

func decoHitTest(point: NSPoint, cmds: [DecorationDrawCmd]) -> RenderDecoration? {
    for cmd in cmds.reversed() {
        if cmd.rect.contains(point) { return cmd.deco }
    }
    return nil
}
