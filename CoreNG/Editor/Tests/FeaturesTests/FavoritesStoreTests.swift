import XCTest
@testable import Features

final class FavoritesStoreTests: XCTestCase {

    // MARK: - Helpers

    /// A fresh store backed by an isolated UserDefaults suite — no cross-test pollution.
    private func makeStore() -> FavoritesStore {
        let suite = UserDefaults(suiteName: "FavoritesStoreTests-\(UUID().uuidString)")!
        return FavoritesStore(defaults: suite)
    }

    private func makeURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("FavoritesStoreTests/\(name)")
    }

    // MARK: - Tests

    func testAddAndContains() {
        let store = makeStore()
        let url = makeURL("file.txt")
        XCTAssertFalse(store.contains(url: url))
        store.add(url: url)
        XCTAssertTrue(store.contains(url: url))
    }

    func testAddIdempotent() {
        let store = makeStore()
        let url = makeURL("dup.txt")
        store.add(url: url)
        store.add(url: url)
        XCTAssertEqual(store.all().count, 1)
    }

    func testRemove() {
        let store = makeStore()
        let url = makeURL("gone.txt")
        store.add(url: url)
        store.remove(url: url)
        XCTAssertFalse(store.contains(url: url))
        XCTAssertEqual(store.all().count, 0)
    }

    func testRemoveNonExistentIsNoop() {
        let store = makeStore()
        store.remove(url: makeURL("phantom.txt"))  // must not crash
        XCTAssertEqual(store.all().count, 0)
    }

    func testToggleAddsWhenAbsent() {
        let store = makeStore()
        let url = makeURL("toggle.txt")
        store.toggle(url: url)
        XCTAssertTrue(store.contains(url: url))
    }

    func testToggleRemovesWhenPresent() {
        let store = makeStore()
        let url = makeURL("toggle2.txt")
        store.add(url: url)
        store.toggle(url: url)
        XCTAssertFalse(store.contains(url: url))
    }

    func testStableInsertionOrder() {
        let store = makeStore()
        let urls = (1...5).map { makeURL("f\($0).txt") }
        urls.forEach { store.add(url: $0) }
        let paths = store.all().map(\.url.lastPathComponent)
        XCTAssertEqual(paths, ["f1.txt", "f2.txt", "f3.txt", "f4.txt", "f5.txt"])
    }

    func testCapAt20() {
        let store = makeStore()
        for i in 1...21 {
            store.add(url: makeURL("cap\(i).txt"))
        }
        XCTAssertEqual(store.all().count, 20)
    }

    func testStandardizesURL() {
        let store = makeStore()
        let base = makeURL("std.txt")
        // Construct a non-canonical path that standardizes to the same location.
        let parent = base.deletingLastPathComponent()
        let withExtra = parent.appendingPathComponent("subdir")
            .appendingPathComponent("..").appendingPathComponent("std.txt")
        store.add(url: withExtra)
        XCTAssertTrue(store.contains(url: base))
    }

    func testFavoriteEntryFileSymbolName() {
        let file = FavoriteEntry(url: makeURL("note.txt"))
        XCTAssertEqual(file.symbolName, "doc.fill")
    }

    func testFavoriteEntryDirectorySymbolName() {
        // Use the temp directory itself — a real existing directory — so
        // resourceValues(forKeys:) returns `true` for isDirectory.
        let dir = FileManager.default.temporaryDirectory
        let entry = FavoriteEntry(url: dir)
        XCTAssertEqual(entry.symbolName, "folder.fill")
    }

    func testFavoriteEntryDisplayName() {
        let entry = FavoriteEntry(url: makeURL("README.md"))
        XCTAssertEqual(entry.displayName, "README.md")
    }

    func testChangesStreamEmitsOnAdd() async {
        let store = makeStore()
        var iterator = store.changes.makeAsyncIterator()

        // First value is emitted immediately at subscription — the initial empty state.
        let initial = await iterator.next()
        XCTAssertEqual(initial?.count, 0)

        // Now mutate, then read the next emission.
        store.add(url: makeURL("async.txt"))
        let afterAdd = await iterator.next()
        XCTAssertEqual(afterAdd?.count, 1)
    }
}
