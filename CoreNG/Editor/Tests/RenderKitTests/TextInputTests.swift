import XCTest
import AppKit
import BufferKit
@testable import RenderKit

// Step 2 acceptance: insert / delete / marked-text(IME) route through the delegate;
// selection + marked state behave correctly. Headless (no window/runloop).
@MainActor
final class TextInputTests: XCTestCase {

    final class MockDelegate: DocumentViewDelegate {
        var inserts: [(text: String, range: Range<Int>)] = []
        var deleteBackwardCount = 0
        var deleteForwardCount = 0
        var lastSelection: SelectionModel?
        func documentView(_ v: DocumentView, insertText: String, replacing: Range<Int>) {
            inserts.append((insertText, replacing))
        }
        func documentViewDeleteBackward(_ v: DocumentView) { deleteBackwardCount += 1 }
        func documentViewDeleteForward(_ v: DocumentView) { deleteForwardCount += 1 }
        func documentView(_ v: DocumentView, selectionDidChange sel: SelectionModel) { lastSelection = sel }
        func documentView(_ v: DocumentView, didMutate byteRange: Range<Int>) {}
        func documentViewRequestUndo(_ v: DocumentView) {}
        func documentViewRequestRedo(_ v: DocumentView) {}
    }

    private func makeView(_ s: String) async -> (DocumentView, MockDelegate, DocumentBuffer) {
        let buf = DocumentBuffer.empty()
        if !s.isEmpty { try? await buf.insert(s, at: 0) }
        let dv = DocumentView(buffer: buf, metrics: ViewportMetrics(), theme: .defaultLight)
        let del = MockDelegate()
        dv.editingDelegate = del
        return (dv, del, buf)
    }

    func test_insertText_routes_to_delegate() async {
        let (dv, del, _) = await makeView("hello")
        dv.selection = SelectionModel(anchor: 5, head: 5)
        dv.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(del.inserts.count, 1)
        XCTAssertEqual(del.inserts.first?.text, "a")
        XCTAssertEqual(del.inserts.first?.range, 5..<5)
    }

    func test_deleteBackward_and_forward_route() async {
        let (dv, del, _) = await makeView("hello")
        dv.deleteBackward(nil)
        dv.deleteForward(nil)
        XCTAssertEqual(del.deleteBackwardCount, 1)
        XCTAssertEqual(del.deleteForwardCount, 1)
    }

    func test_tab_routes_as_insert() async {
        let (dv, del, _) = await makeView("x")
        dv.selection = SelectionModel(anchor: 1, head: 1)
        dv.insertText("\t", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(del.inserts.count, 1)
        XCTAssertFalse(del.inserts[0].text.isEmpty)
    }

    // newline path is async (reads the current line for auto-indent) — await it.
    func test_newline_routes_as_insert() async throws {
        let (dv, del, _) = await makeView("x")
        dv.selection = SelectionModel(anchor: 1, head: 1)
        dv.insertText("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
        for _ in 0..<50 {
            if !del.inserts.isEmpty { break }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertEqual(del.inserts.count, 1)
        XCTAssertTrue(del.inserts[0].text.hasPrefix("\n"))
    }

    func test_selectedRange_reflects_selection() async {
        let (dv, _, _) = await makeView("hello")
        dv.selection = SelectionModel(anchor: 1, head: 4)
        let r = dv.selectedRange()
        XCTAssertEqual(r.location, 1)
        XCTAssertEqual(r.length, 3)
    }

    // Two-phase IME: setMarkedText composes (no buffer write), insertText commits.
    func test_marked_text_two_phase_commit() async {
        let (dv, del, _) = await makeView("")
        dv.selection = SelectionModel(anchor: 0, head: 0)

        // Phase 1: compose — marked, but NOT routed to the delegate (no buffer write yet).
        dv.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(dv.hasMarkedText())
        XCTAssertEqual(del.inserts.count, 0, "marked text must not commit to the buffer")
        XCTAssertEqual(dv.markedRange().location, 0)

        // Phase 1b: update composition.
        dv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(dv.hasMarkedText())
        XCTAssertEqual(del.inserts.count, 0)

        // Phase 2: commit.
        dv.insertText("\u{4F60}", replacementRange: NSRange(location: NSNotFound, length: 0)) // 你
        XCTAssertFalse(dv.hasMarkedText(), "commit clears marked state")
        XCTAssertEqual(del.inserts.count, 1)
        XCTAssertEqual(del.inserts.first?.text, "\u{4F60}")
    }

    func test_unmarkText_clears_without_commit() async {
        let (dv, del, _) = await makeView("")
        dv.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(dv.hasMarkedText())
        dv.unmarkText()
        XCTAssertFalse(dv.hasMarkedText())
        XCTAssertEqual(del.inserts.count, 0)
    }

    func test_acceptsFirstResponder() async {
        let (dv, _, _) = await makeView("x")
        XCTAssertTrue(dv.acceptsFirstResponder)
    }
}
