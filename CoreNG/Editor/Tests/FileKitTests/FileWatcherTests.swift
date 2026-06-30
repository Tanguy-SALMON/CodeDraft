import XCTest
@testable import FileKit

final class FileWatcherTests: XCTestCase {

    private var tmpDir: URL!

    override func setUp() {
        super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tmpDir)
        super.tearDown()
    }

    private func tmp(_ name: String) -> URL { tmpDir.appendingPathComponent(name) }

    func testModifiedOnAppend() async throws {
        let url = tmp("watch.txt")
        try Data("initial\n".utf8).write(to: url)

        let (stream, watcher) = makeFileWatcher(url: url)
        defer { watcher.stop() }

        // Give watcher time to arm
        try await Task.sleep(nanoseconds: 100_000_000)

        // Append content
        let fh = try FileHandle(forWritingTo: url)
        fh.seekToEndOfFile()
        fh.write(Data("appended\n".utf8))
        try fh.close()

        // Expect .modified within 2 seconds
        let received = await withTimeout(seconds: 2) {
            for await change in stream {
                if case .modified = change { return true }
            }
            return false
        }
        XCTAssertTrue(received ?? false, "expected .modified on append")
    }

    func testModifiedOnAtomicReplace() async throws {
        let url = tmp("atomic.txt")
        try Data("v1\n".utf8).write(to: url)

        let (stream, watcher) = makeFileWatcher(url: url)
        defer { watcher.stop() }

        try await Task.sleep(nanoseconds: 100_000_000)

        // Atomic replace over an existing file (temp + rename(2), which overwrites)
        try AtomicWriter.write(Data("v2\n".utf8), to: url)

        let received = await withTimeout(seconds: 3) {
            for await change in stream {
                if case .modified = change { return true }
            }
            return false
        }
        XCTAssertTrue(received ?? false, "expected .modified after atomic replace")
    }

    func testSelfSaveSuppressed() async throws {
        let url = tmp("self.txt")
        try Data("data\n".utf8).write(to: url)

        let (stream, watcher) = makeFileWatcher(url: url)
        defer { watcher.stop() }

        try await Task.sleep(nanoseconds: 100_000_000)

        // Suppress + save + unsuppress
        watcher.suppress()
        try AtomicWriter.write(Data("updated\n".utf8), to: url)
        watcher.unsuppress()

        let received = await withTimeout(seconds: 1) {
            for await change in stream {
                if case .modified = change { return true }
            }
            return false
        }
        // Should NOT have received a change (suppressed)
        XCTAssertNil(received, "self-save should be suppressed")
    }
}

private func withTimeout<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: Optional<T>.self) { group in
        group.addTask { await body() }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        let result = await group.next()!
        group.cancelAll()
        return result
    }
}
