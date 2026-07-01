import XCTest
@testable import Features
import HostKit
import BufferKit
import EditKit
import SearchKit

/// P00 — Text-Model Bridge regression lock.
///
/// These tests pin the seam the bridge feeds: (1) a full-document replace of the
/// `DocumentBuffer` faithfully reflects the editor's live text (the mirror mechanism),
/// (2) the `TextChangeStream` actually delivers an edit event to observers, and
/// (3) — the money test — a scratch whose buffer carries content archives a draft on
/// close. Before the bridge, the buffer was frozen `.empty()` and #3 silently never fired.
final class TextModelBridgeTests: XCTestCase {

    // MARK: - The mirror mechanism (full-document replace)

    func testBufferFullReplaceReflectsLiveText() async throws {
        let buf = DocumentBuffer.empty()
        // Seed with some text, then do the whole-document replace that `performMirror` performs.
        try await buf.applyBatch([Edit(range: 0..<0, replacement: Array("hello".utf8))])

        let newText = "goodbye, world 🌍 — with multibyte"
        let oldLen = await buf.byteLength
        try await buf.applyBatch([Edit(range: 0..<oldLen, replacement: Array(newText.utf8))])

        let len = await buf.byteLength
        XCTAssertEqual(len, newText.utf8.count, "byteLength must match the new UTF-8 length")

        let roundTrip = try await buf.readString(byteRange: 0..<len)
        XCTAssertEqual(roundTrip, newText, "Full replace must reproduce the text exactly, multibyte included")
    }

    // MARK: - The change stream actually delivers

    func testChangeStreamFiresOnEdit() async {
        let stream = TextChangeStream()
        let received = expectation(description: "a TextChange batch is delivered")

        let observer = Task {
            for await batch in stream.stream where !batch.isEmpty {
                XCTAssertEqual(batch.first?.provenance, .user)
                received.fulfill()
                break
            }
        }

        // Let the observer register its continuation before we yield (flush targets the
        // currently-registered continuations).
        try? await Task.sleep(for: .milliseconds(30))
        stream.yield(TextChange(range: 0..<0, insertedLength: 5, provenance: .user))

        await fulfillment(of: [received], timeout: 2.0)
        observer.cancel()
    }

    // MARK: - The regression: a scratch with buffer content archives on close

    @MainActor
    func testScratchWithBufferContentArchivesOnClose() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("P00-DraftBridge-\(UUID().uuidString)", isDirectory: true)
        let store = DraftStore(directory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        // A buffer FILLED with content — exactly what the bridge guarantees the archiver sees.
        let buf = DocumentBuffer.empty()
        let text = "def greet(name):\n    return f\"hi {name}\"\n"
        try await buf.applyBatch([Edit(range: 0..<0, replacement: Array(text.utf8))])

        let editor = EditSession(buffer: buf)
        let search = SearchSession(buffer: buf, session: editor)
        let appCtx = AppContext(commands: CommandRegistry(), openRouter: OpenRouter(),
                                theme: ThemeProvider(), status: StatusContributions())
        let ctx = appCtx.makeDocumentContext(buffer: buf, editor: editor, search: search)

        let feature = DraftsFeature(store: store)
        // Untitled scratch (url == nil) — the only case that should archive.
        feature.wireDocument(ctx) { FeatureDocumentInfo(url: nil, displayName: nil) }

        // Give the archiver's observing task a beat to subscribe, then close.
        try await Task.sleep(for: .milliseconds(50))
        ctx.lifecycle.emit(.willClose)

        // The archiver writes asynchronously — poll briefly (up to ~2s).
        var archived = false
        for _ in 0..<40 {
            if !store.list().isEmpty { archived = true; break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(archived, "A scratch whose buffer has content must archive a draft on close")

        // And it must be smart-named from the content, not left blank.
        let record = store.list().first
        XCTAssertNotNil(record)
        XCTAssertFalse(record?.title.isEmpty ?? true, "Archived draft should be named from content")
    }

    /// Guard rail: a saved (non-scratch) document must NOT be archived to the draft store.
    @MainActor
    func testSavedDocumentDoesNotArchive() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("P00-DraftBridge-\(UUID().uuidString)", isDirectory: true)
        let store = DraftStore(directory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let buf = DocumentBuffer.empty()
        try await buf.applyBatch([Edit(range: 0..<0, replacement: Array("saved file body\n".utf8))])
        let editor = EditSession(buffer: buf)
        let search = SearchSession(buffer: buf, session: editor)
        let appCtx = AppContext(commands: CommandRegistry(), openRouter: OpenRouter(),
                                theme: ThemeProvider(), status: StatusContributions())
        let ctx = appCtx.makeDocumentContext(buffer: buf, editor: editor, search: search)

        let feature = DraftsFeature(store: store)
        let fileURL = dir.appendingPathComponent("real.txt")
        feature.wireDocument(ctx) { FeatureDocumentInfo(url: fileURL, displayName: "real.txt") }

        try await Task.sleep(for: .milliseconds(50))
        ctx.lifecycle.emit(.willClose)
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertTrue(store.list().isEmpty, "A saved file must never be archived as a draft")
    }
}
