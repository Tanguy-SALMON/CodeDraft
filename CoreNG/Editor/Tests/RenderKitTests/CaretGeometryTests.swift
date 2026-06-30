import XCTest
import AppKit
import BufferKit
@testable import RenderKit

// Step 3 acceptance: caret rect, selection rect, click<->offset, grapheme stepping.
final class CaretGeometryTests: XCTestCase {

    private func makeBuffer(_ s: String) async -> DocumentBuffer {
        let b = DocumentBuffer.empty()
        if !s.isEmpty { try? await b.insert(s, at: 0) }
        return b
    }

    func test_caretRect_at_line_has_correct_y_and_height() {
        let m = ViewportMetrics()
        let y = m.frameY(forLine: 7, scrollScale: 1.0)
        let r = CaretGeometry.caretRect(lineY: y, x: 40, lineHeight: m.lineHeight, backingScale: 2)
        XCTAssertEqual(r.origin.y, y, accuracy: 0.001)
        XCTAssertEqual(r.origin.x, 40, accuracy: 0.001)
        XCTAssertEqual(r.height, m.lineHeight, accuracy: 0.001)
        XCTAssertEqual(r.width, 1.5, accuracy: 0.001)
    }

    func test_caretWidth_scales_with_backing() {
        XCTAssertEqual(CaretGeometry.caretWidth(backingScale: 1), 1, accuracy: 0.001)
        XCTAssertEqual(CaretGeometry.caretWidth(backingScale: 2), 1.5, accuracy: 0.001)
    }

    func test_selectionRect_on_line_nil_when_disjoint() {
        let r = CaretGeometry.selectionRectOnLine(selRange: 0..<5, lineStart: 10, lineEnd: 20,
                                                  lineY: 0, lineHeight: 17, x0: 0, x1: 10)
        XCTAssertNil(r)
    }

    func test_selectionRect_on_line_present_when_overlap() throws {
        let r = CaretGeometry.selectionRectOnLine(selRange: 12..<18, lineStart: 10, lineEnd: 20,
                                                  lineY: 34, lineHeight: 17, x0: 5, x1: 30)
        let rect = try XCTUnwrap(r)
        XCTAssertEqual(rect.minX, 5, accuracy: 0.001)
        XCTAssertEqual(rect.width, 25, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 34, accuracy: 0.001)
    }

    func test_invalidationRect_spans_both_lines() {
        let m = ViewportMetrics()
        let y0 = m.frameY(forLine: 3, scrollScale: 1.0)
        let y1 = m.frameY(forLine: 8, scrollScale: 1.0)
        let r = CaretGeometry.invalidationRect(fromLineY: y1, toLineY: y0, lineHeight: m.lineHeight, width: 800)
        XCTAssertEqual(r.minY, y0, accuracy: 0.001)
        XCTAssertEqual(r.maxY, y1 + m.lineHeight, accuracy: 0.001)
        XCTAssertEqual(r.width, 800, accuracy: 0.001)
    }

    // Grapheme-correct stepping: one visible char (emoji) = one caret step.
    func test_caret_steps_over_emoji_in_one_step() async throws {
        let buf = await makeBuffer("a\u{1F600}b") // a, emoji(4 bytes), b
        let afterA = await buf.graphemeStep(fromByteOffset: 0, by: 1)
        XCTAssertEqual(afterA, 1)
        let afterEmoji = await buf.graphemeStep(fromByteOffset: afterA, by: 1)
        XCTAssertEqual(afterEmoji, 5, "one step must clear the whole 4-byte emoji")
    }

    // Click -> offset via a real CTLine (RenderLine.byteColumn).
    @MainActor
    func test_click_to_offset_via_renderline() {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]
        let rl = RenderLine(index: 0, text: "hello world")
        // x at the very start maps to column 0.
        XCTAssertEqual(rl.byteColumn(forX: 0, attrs: attrs), 0)
        // x far to the right clamps to end (11 bytes).
        XCTAssertEqual(rl.byteColumn(forX: 10_000, attrs: attrs), 11)
        // offset 5 ('o' end / space start) is monotonic with x.
        let x5 = rl.xOffset(forByteColumn: 5, attrs: attrs)
        let x6 = rl.xOffset(forByteColumn: 6, attrs: attrs)
        XCTAssertGreaterThan(x6, x5)
    }
}
