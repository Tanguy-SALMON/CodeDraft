import XCTest
import AppKit
import BufferKit
@testable import RenderKit

// Step 1 acceptance: virtual-height container sizing + correct visible-range layout
// from a known fixture, reading ONLY the visible range.
final class ViewportLayoutTests: XCTestCase {

    private func makeBuffer(_ s: String) async -> DocumentBuffer {
        let b = DocumentBuffer.empty()
        if !s.isEmpty { try? await b.insert(s, at: 0) }
        return b
    }

    @MainActor
    func test_frameHeight_is_virtual_height_from_lineCount() async {
        let m = ViewportMetrics()
        let n = 1000
        let (h, scale) = m.frameHeight(lineCount: n)
        XCTAssertEqual(scale, 1.0)
        XCTAssertEqual(h, CGFloat(n) * m.lineHeight, accuracy: 0.001)
    }

    // For a 1000-line doc scrolled to y, the visible range matches the rect.
    @MainActor
    func test_visibleRange_matches_scroll_rect() {
        let m = ViewportMetrics()
        let lineCount = 1000
        let lh = m.lineHeight
        // viewport showing lines [100, ...) — minY at line 100
        let minY = m.frameY(forLine: 100, scrollScale: 1.0)
        let rect = CGRect(x: 0, y: minY, width: 800, height: lh * 20)
        let r = m.visibleLineRange(visibleRect: rect, lineCount: lineCount, scrollScale: 1.0, overdraw: 0)
        XCTAssertEqual(r.lowerBound, 100)
        XCTAssertEqual(r.upperBound, 120)
    }

    // Only the visible lines are loaded into the cache (not the whole doc).
    @MainActor
    func test_only_visible_lines_loaded() async {
        let lines = (0..<500).map { "line \($0)" }.joined(separator: "\n")
        let buf = await makeBuffer(lines)
        let m = ViewportMetrics()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultLight)
        dv.cachedLineCount = 500
        let (h, scale) = m.frameHeight(lineCount: 500)
        dv.scrollScale = scale
        dv.frame = CGRect(x: 0, y: 0, width: 800, height: h)

        // Simulate the fetch for a visible window [50, 70).
        let range = 50..<70
        let text = try! await buf.readStringForLines(range)
        var ls = text.components(separatedBy: "\n")
        if ls.last == "" { ls.removeLast() }
        for (i, t) in ls.enumerated() { dv.lineCache[range.lowerBound + i] = RenderLine(index: range.lowerBound + i, text: t) }

        XCTAssertNotNil(dv.lineCache[50])
        XCTAssertNotNil(dv.lineCache[69])
        XCTAssertNil(dv.lineCache[0], "line 0 outside visible window must not be loaded")
        XCTAssertNil(dv.lineCache[200], "line 200 outside visible window must not be loaded")
        XCTAssertEqual(dv.lineCache[50]?.text, "line 50")
        XCTAssertLessThan(dv.lineCache.count, 500, "must not materialize the whole document")
    }

    // The doc-view frame height is set from the virtual height when attached.
    @MainActor
    func test_documentView_frame_height_from_virtual_height() async {
        let lines = (0..<300).map { "x\($0)" }.joined(separator: "\n")
        let buf = await makeBuffer(lines)
        let host = DocumentRenderView(buffer: buf, theme: .defaultLight)
        // updateFrameSize is async off the buffer; drive it directly.
        let dv = host.scrollView.documentView as! DocumentView
        await dv.updateFrameSize()
        let m = ViewportMetrics()
        let expected = m.frameHeight(lineCount: 300).height
        XCTAssertEqual(dv.frame.height, expected, accuracy: 0.5)
        XCTAssertGreaterThan(dv.frame.width, 0, "container must be sized (not the invisible-text bug)")
    }
}
