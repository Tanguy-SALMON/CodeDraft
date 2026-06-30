import XCTest
import AppKit
import HighlightKit
@testable import RenderKit

private final class StubSource: ViewportDecorationSource {
    var stored: [RenderDecoration]
    init(_ decos: [RenderDecoration]) { stored = decos }
    func decorations(inByteRange range: Range<Int>) -> [RenderDecoration] {
        decoFilterByRange(stored, visibleRange: range)
    }
}

final class DecorationTests: XCTestCase {

    // 1. nil source → empty filter
    func test_nilSource_emptyFilter() {
        let result = decoFilterByRange([], visibleRange: 0..<100)
        XCTAssertTrue(result.isEmpty)
    }

    // 2. stub source returns only decorations intersecting visible range
    func test_stubSource_returnsVisibleSubset() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let d0 = RenderDecoration(range: 0..<10, kind: .background(tint: red), id: "a")
        let d1 = RenderDecoration(range: 50..<60, kind: .background(tint: red), id: "b")
        let d2 = RenderDecoration(range: 200..<210, kind: .background(tint: red), id: "c")
        let src = StubSource([d0, d1, d2])

        let visible = 40..<100
        let result = src.decorations(inByteRange: visible)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, AnyHashable("b"))
    }

    // 3. gutter marker geometry: gutter rect lands at line Y
    func test_gutterMarker_rect_geometry() {
        let m = ViewportMetrics()
        let lh = m.lineHeight
        let gutterWidth: CGFloat = 40
        let lineIdx = 5
        let rect = decoGutterRect(line: lineIdx, metrics: m, scrollScale: 1.0, gutterWidth: gutterWidth)
        let expectedY = m.frameY(forLine: lineIdx, scrollScale: 1.0)
        XCTAssertEqual(rect.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, expectedY, accuracy: 0.001)
        XCTAssertEqual(rect.width, gutterWidth, accuracy: 0.001)
        XCTAssertEqual(rect.height, lh, accuracy: 0.001)
    }

    // 4. hit-test: point inside first cmd returns that decoration
    func test_hitTest_pointInRect_returnsDecoration() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let deco = RenderDecoration(range: 0..<10, kind: .leftBorder(tint: red), id: "border")
        let rect = NSRect(x: 10, y: 20, width: 3, height: 17)
        let cmd = DecorationDrawCmd(deco: deco, rect: rect, shape: .borderRect(rect, NSColor.red))

        let hit = decoHitTest(point: NSPoint(x: 11, y: 25), cmds: [cmd])
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.id, AnyHashable("border"))
    }

    // 5. hit-test: point outside all rects returns nil
    func test_hitTest_pointOutside_returnsNil() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let deco = RenderDecoration(range: 0..<10, kind: .leftBorder(tint: red), id: "x")
        let rect = NSRect(x: 10, y: 20, width: 3, height: 17)
        let cmd = DecorationDrawCmd(deco: deco, rect: rect, shape: .borderRect(rect, NSColor.red))

        let miss = decoHitTest(point: NSPoint(x: 100, y: 100), cmds: [cmd])
        XCTAssertNil(miss)
    }

    // 6. hit-test: last-wins (reversed) for overlapping rects
    func test_hitTest_overlapping_lastWins() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let blue = ThemeColor(r: 0, g: 0, b: 1)
        let d1 = RenderDecoration(range: 0..<10, kind: .background(tint: red), id: "first")
        let d2 = RenderDecoration(range: 0..<10, kind: .background(tint: blue), id: "second")
        let rect = NSRect(x: 0, y: 0, width: 100, height: 17)
        let c1 = DecorationDrawCmd(deco: d1, rect: rect, shape: .fillRect(rect, NSColor.red))
        let c2 = DecorationDrawCmd(deco: d2, rect: rect, shape: .fillRect(rect, NSColor.blue))

        let hit = decoHitTest(point: NSPoint(x: 50, y: 8), cmds: [c1, c2])
        XCTAssertEqual(hit?.id, AnyHashable("second"))
    }

    // 7. filter: decoration touching upper bound is excluded
    func test_filter_touchingUpperBound_excluded() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let d = RenderDecoration(range: 100..<200, kind: .background(tint: red), id: "d")
        let result = decoFilterByRange([d], visibleRange: 0..<100)
        XCTAssertTrue(result.isEmpty)
    }

    // 8. filter: decoration entirely before visible range excluded
    func test_filter_beforeRange_excluded() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let d = RenderDecoration(range: 0..<10, kind: .background(tint: red), id: "e")
        let result = decoFilterByRange([d], visibleRange: 50..<100)
        XCTAssertTrue(result.isEmpty)
    }

    // 9. filter: empty visible range → empty
    func test_filter_emptyVisibleRange_empty() {
        let red = ThemeColor(r: 1, g: 0, b: 0)
        let d = RenderDecoration(range: 0..<10, kind: .background(tint: red), id: "f")
        let result = decoFilterByRange([d], visibleRange: 5..<5)
        XCTAssertTrue(result.isEmpty)
    }

    // 10. RenderDecorationKind patterns round-trip correctly
    func test_decoKind_gutterMarker_fields() {
        let tint = ThemeColor(r: 0.5, g: 0.5, b: 0.5)
        let kind = RenderDecorationKind.gutterMarker(symbolName: "circle.fill", tint: tint)
        if case .gutterMarker(let sym, let t) = kind {
            XCTAssertEqual(sym, "circle.fill")
            XCTAssertEqual(t, tint)
        } else {
            XCTFail("wrong kind")
        }
    }
}
