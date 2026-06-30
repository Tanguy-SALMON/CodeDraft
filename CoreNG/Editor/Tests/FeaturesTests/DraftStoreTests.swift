import XCTest
@testable import Features

final class DraftStoreTests: XCTestCase {

    private func makeTempStore() -> DraftStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DraftStoreTests-\(UUID().uuidString)", isDirectory: true)
        return DraftStore(directory: dir)
    }

    func testWriteListLoadRoundTrip() {
        let store = makeTempStore()
        let url = store.allocateURL(title: "hello-world")
        try? store.write("print(\"hi\")\n", to: url)

        let records = store.list()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.title, "hello-world")
        XCTAssertEqual(store.load(id: "hello-world"), "print(\"hi\")\n")
    }

    func testAllocateURLDisambiguatesCollisions() {
        let store = makeTempStore()
        let a = store.allocateURL(title: "note")
        try? store.write("a", to: a)
        let b = store.allocateURL(title: "note")
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(b.lastPathComponent.contains("note-2"))
    }

    func testReusingSameURLOverwritesRatherThanProliferating() {
        let store = makeTempStore()
        let url = store.allocateURL(title: "growing")
        try? store.write("v1", to: url)
        try? store.write("v1 and v2", to: url)   // same URL: a growing scratch
        XCTAssertEqual(store.list().count, 1)
        XCTAssertEqual(store.load(id: "growing"), "v1 and v2")
    }

    func testListSortsNewestFirst() {
        let store = makeTempStore()
        let older = store.allocateURL(title: "older")
        try? store.write("x", to: older)
        // Backdate the first file so ordering is deterministic.
        try? FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: older.path)
        let newer = store.allocateURL(title: "newer")
        try? store.write("y", to: newer)

        XCTAssertEqual(store.list().map(\.title), ["newer", "older"])
    }

    func testPreviewIsCollapsedAndBounded() {
        let store = makeTempStore()
        let url = store.allocateURL(title: "p")
        try? store.write("line one\n\n\n   spaced   out\n", to: url)
        let preview = store.list().first?.preview ?? ""
        XCTAssertEqual(preview, "line one spaced out")
        XCTAssertLessThanOrEqual(preview.count, 200)
    }
}
