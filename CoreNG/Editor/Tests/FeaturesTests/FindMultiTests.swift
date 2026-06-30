import XCTest
@testable import Features
import BufferKit
import EditKit

final class FindMultiTests: XCTestCase {

    // MARK: - FindHistoryStore

    func testHistoryPushAndRetrieve() {
        let store = FindHistoryStore()
        store.clear()
        store.push("hello")
        store.push("world")
        let entries = store.entries
        XCTAssertEqual(entries.first, "world", "Most recent push should be first")
        XCTAssertEqual(entries.count, 2)
    }

    func testHistoryDeduplicates() {
        let store = FindHistoryStore()
        store.clear()
        store.push("foo")
        store.push("bar")
        store.push("foo") // re-push moves to top
        let entries = store.entries
        XCTAssertEqual(entries.first, "foo", "Re-pushed item should move to top")
        XCTAssertEqual(entries.count, 2, "Should deduplicate — not have 3 entries")
    }

    func testHistoryCapAtMaxEntries() {
        let store = FindHistoryStore()
        store.clear()
        for i in 0..<60 {
            store.push("query-\(i)")
        }
        XCTAssertLessThanOrEqual(store.entries.count, 50, "History should be capped at 50 entries")
    }

    func testHistoryClear() {
        let store = FindHistoryStore()
        store.push("something")
        store.clear()
        XCTAssertEqual(store.entries.count, 0, "History should be empty after clear()")
    }

    // MARK: - addNextOccurrence (EditSession)

    func testAddNextOccurrenceExpandsMultiCursor() async throws {
        let buffer = DocumentBuffer.empty()
        // Content: "foo foo foo"
        try await buffer.insert(Array("foo foo foo".utf8), at: 0)
        let session = EditSession(buffer: buffer)
        // Start with "foo" selected at 0..<3
        session.setSelections(SelectionSet([Selection(anchor: 0, head: 3)]), userInitiated: true)
        XCTAssertEqual(session.selections.items.count, 1)

        // First addNextOccurrence should add the second "foo" (at 4..<7)
        await session.addNextOccurrence()
        XCTAssertEqual(session.selections.items.count, 2,
                       "Should have 2 selections after first addNextOccurrence")

        // Second call should add the third "foo" (at 8..<11)
        await session.addNextOccurrence()
        XCTAssertEqual(session.selections.items.count, 3,
                       "Should have 3 selections after second addNextOccurrence")

        // All selections should be non-overlapping ranges of length 3
        let ranges = session.selections.items.map(\.range)
        for r in ranges {
            XCTAssertEqual(r.count, 3, "Each selection should span 3 bytes ('foo')")
        }
    }

    func testMultiCursorEditProducesOneUndoStep() async throws {
        // Verify that applyCompound with multiple parts is a single undo step
        let buffer = DocumentBuffer.empty()
        try await buffer.insert(Array("aaa".utf8), at: 0)
        let session = EditSession(buffer: buffer)

        // Apply two edits as a compound (one undo step)
        let now = ContinuousClock.now
        let cmd1 = EditCommand(range: 0..<1, removedBytes: [0x61], insertedBytes: [0x62], timestamp: now)
        let cmd2 = EditCommand(range: 2..<3, removedBytes: [0x61], insertedBytes: [0x62], timestamp: now)
        let finalSels = [Selection(anchor: 1, head: 1), Selection(anchor: 3, head: 3)]
        try await session.applyCompound([cmd1, cmd2], label: "Multi Replace", finalSelections: finalSels)

        // Check buffer content
        let len = await buffer.byteLength
        let bytes = try await buffer.read(byteRange: 0..<len)
        XCTAssertEqual(String(bytes: bytes, encoding: .utf8), "bab",
                       "Two simultaneous replacements should both take effect")

        // Undo should revert both in one step
        try await session.undoLast()
        let len2 = await buffer.byteLength
        let bytes2 = try await buffer.read(byteRange: 0..<len2)
        XCTAssertEqual(String(bytes: bytes2, encoding: .utf8), "aaa",
                       "Undo should restore all replacements in one step")
    }
}
