import XCTest
import AppKit
import HighlightKit
@testable import RenderKit

// Step 5 acceptance: a marker draws at the right gutter line and shifts correctly
// when text above it changes; click maps to the decoration.
final class DecorationDrawTests: XCTestCase {

    private let tint = ThemeColor(r: 0.9, g: 0.2, b: 0.2)

    @MainActor
    func test_visibleRange_filter() {
        let src = ViewportDecorations()
        src.set([
            RenderDecoration(range: 0..<5, kind: .gutterMarker(symbolName: "circle", tint: tint), id: "a"),
            RenderDecoration(range: 100..<105, kind: .gutterMarker(symbolName: "circle", tint: tint), id: "b"),
        ])
        let visible = src.decorations(inByteRange: 90..<200)
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.id, AnyHashable("b"))
    }

    // Inserting text BEFORE a marker shifts the marker by the inserted length.
    @MainActor
    func test_marker_shifts_when_text_above_changes() {
        let src = ViewportDecorations()
        src.set([RenderDecoration(range: 100..<110, kind: .gutterMarker(symbolName: "x", tint: tint), id: "m")])
        // insert 7 bytes at offset 10 (above the marker)
        src.applyEdit(editRange: 10..<10, insertedLength: 7)
        let after = src.decorations(inByteRange: 0..<1_000)
        XCTAssertEqual(after.first?.range, 107..<117)
    }

    // Deleting text above shifts the marker back.
    @MainActor
    func test_marker_shifts_back_on_delete_above() {
        let src = ViewportDecorations()
        src.set([RenderDecoration(range: 100..<110, kind: .gutterMarker(symbolName: "x", tint: tint), id: "m")])
        src.applyEdit(editRange: 0..<5, insertedLength: 0) // delete 5 bytes above
        let after = src.decorations(inByteRange: 0..<1_000)
        XCTAssertEqual(after.first?.range, 95..<105)
    }

    // Edit fully covering the marker drops it.
    @MainActor
    func test_marker_dropped_when_overwritten() {
        let src = ViewportDecorations()
        src.set([RenderDecoration(range: 100..<110, kind: .background(tint: tint), id: "m")])
        src.applyEdit(editRange: 90..<120, insertedLength: 0)
        XCTAssertTrue(src.decorations(inByteRange: 0..<1_000).isEmpty)
    }

    // Static shift helper math for an edit entirely after the marker is a no-op.
    func test_shift_edit_after_marker_noop() {
        let items = [RenderDecoration(range: 0..<10, kind: .background(tint: tint), id: "m")]
        let out = ViewportDecorations.shifted(items, editRange: 50..<55, insertedLength: 0)
        XCTAssertEqual(out.first?.range, 0..<10)
    }

    // revert closure is invoked through the source by decoration.
    @MainActor
    func test_revert_closure_fires() {
        let src = ViewportDecorations()
        let deco = RenderDecoration(range: 0..<3, kind: .leftBorder(tint: tint), id: "r")
        src.set([deco])
        var fired = false
        src.setRevert("r", { fired = true })
        src.revert(deco)
        XCTAssertTrue(fired)
    }

    // gutter rect lands at the marker's line Y.
    func test_gutter_rect_at_line() {
        let m = ViewportMetrics()
        let rect = decoGutterRect(line: 12, metrics: m, scrollScale: 1.0, gutterWidth: 44)
        XCTAssertEqual(rect.minY, m.frameY(forLine: 12, scrollScale: 1.0), accuracy: 0.001)
        XCTAssertEqual(rect.width, 44, accuracy: 0.001)
    }

    // hit-test maps a point to the topmost decoration command.
    func test_hitTest_maps_point() {
        let deco = RenderDecoration(range: 0..<3, kind: .leftBorder(tint: tint), id: "hit")
        let rect = NSRect(x: 0, y: 0, width: 40, height: 17)
        let cmd = DecorationDrawCmd(deco: deco, rect: rect, shape: .gutterRect(rect, .red))
        XCTAssertEqual(decoHitTest(point: NSPoint(x: 5, y: 8), cmds: [cmd])?.id, AnyHashable("hit"))
        XCTAssertNil(decoHitTest(point: NSPoint(x: 500, y: 8), cmds: [cmd]))
    }
}
