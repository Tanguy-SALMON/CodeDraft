import XCTest
@testable import HostKit
import BufferKit
import EditKit
import SearchKit
import HighlightKit

final class ContextTests: XCTestCase {
    @MainActor func testAppContextFields() {
        let cmds = CommandRegistry()
        let router = OpenRouter()
        let theme = ThemeProvider()
        let status = StatusContributions()
        let ctx = AppContext(commands: cmds, openRouter: router, theme: theme, status: status)
        XCTAssertIdentical(ctx.commands, cmds)
        XCTAssertIdentical(ctx.openRouter, router)
        XCTAssertIdentical(ctx.theme, theme)
        XCTAssertIdentical(ctx.status, status)
    }

    @MainActor func testMakeDocumentContext() {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let search = SearchSession(buffer: buf, session: editor)
        let ctx = AppContext(commands: CommandRegistry(), openRouter: OpenRouter(), theme: ThemeProvider(), status: StatusContributions())
        let doc = ctx.makeDocumentContext(buffer: buf, editor: editor, search: search)
        // concrete engine references are the same objects
        XCTAssertTrue(doc.buffer === buf)
        XCTAssertTrue(doc.editor === editor)
        XCTAssertTrue(doc.search === search)
    }

    @MainActor func testDocumentContextSeamFieldsPresent() {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let search = SearchSession(buffer: buf, session: editor)
        let ctx = AppContext(commands: CommandRegistry(), openRouter: OpenRouter(), theme: ThemeProvider(), status: StatusContributions())
        let doc = ctx.makeDocumentContext(buffer: buf, editor: editor, search: search)
        // just ensure all seam objects are non-nil (are value/ref types)
        _ = doc.decorations
        _ = doc.changes
        _ = doc.lifecycle
        _ = doc.surfaces
    }

    @MainActor func testTypealias() {
        // public typealias Editor = EditSession, SearchEngine = SearchSession (PRP naming)
        let buf = DocumentBuffer.empty()
        let ed: EditSession = EditSession(buffer: buf)
        // Verify Editor typealias resolves to EditSession
        let _: Editor = ed
        // SearchEngine typealias verified by makeDocumentContext accepting SearchSession
        let se: SearchSession = SearchSession(buffer: buf, session: ed)
        _ = se
    }
}
