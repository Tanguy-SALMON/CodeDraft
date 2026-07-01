import XCTest
@testable import FileKit

/// Locks the folder-navigator model: lazy loading, folders-first sorting, hidden-file
/// filtering, `.DS_Store` exclusion, and leaf vs directory semantics.
final class FileTreeTests: XCTestCase {

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileTreeTests-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // Layout: zebra.txt, alpha/ (with inner.txt), .hidden, .DS_Store, mango.swift
        try "z".write(to: dir.appendingPathComponent("zebra.txt"), atomically: true, encoding: .utf8)
        try "m".write(to: dir.appendingPathComponent("mango.swift"), atomically: true, encoding: .utf8)
        try "h".write(to: dir.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        try "d".write(to: dir.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        let sub = dir.appendingPathComponent("alpha", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try "i".write(to: sub.appendingPathComponent("inner.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testRootLoadsAndSortsFoldersFirst() throws {
        let root = try XCTUnwrap(FileTreeNode.root(dir))
        let names = try XCTUnwrap(root.children).map(\.name)
        // Folder "alpha" first, then files by localized name; hidden + .DS_Store excluded.
        XCTAssertEqual(names, ["alpha", "mango.swift", "zebra.txt"])
    }

    func testHiddenExcludedByDefaultIncludedWhenAsked() throws {
        let hidden = try XCTUnwrap(FileTreeNode.root(dir, includesHidden: false)?.children).map(\.name)
        XCTAssertFalse(hidden.contains(".hidden"))

        let shown = try XCTUnwrap(FileTreeNode.root(dir, includesHidden: true)?.children).map(\.name)
        XCTAssertTrue(shown.contains(".hidden"), ".hidden should appear when includesHidden")
        XCTAssertFalse(shown.contains(".DS_Store"), ".DS_Store is always excluded")
    }

    func testFileIsLeafDirectoryIsNot() throws {
        let root = try XCTUnwrap(FileTreeNode.root(dir))
        let kids = try XCTUnwrap(root.children)
        let folder = try XCTUnwrap(kids.first { $0.name == "alpha" })
        let file = try XCTUnwrap(kids.first { $0.name == "zebra.txt" })
        XCTAssertNil(file.children, "a file is a leaf (nil children → no disclosure)")
        XCTAssertEqual(folder.children?.map(\.name), ["inner.txt"], "folder loads its child")
    }

    func testLazyLoadThenReload() throws {
        let root = try XCTUnwrap(FileTreeNode.root(dir))
        XCTAssertFalse(root.isLoaded, "children not read until accessed")
        _ = root.children
        XCTAssertTrue(root.isLoaded)
        // Add a file, then reload → it appears.
        try "n".write(to: dir.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        root.reload()
        XCTAssertTrue(try XCTUnwrap(root.children).map(\.name).contains("new.txt"))
    }
}
