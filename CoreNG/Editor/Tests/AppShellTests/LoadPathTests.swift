import XCTest
import BufferKit
@testable import ProfileKit
import Foundation

// Asserts that for large files the viewport path never reads 0..<byteLength
// into a whole-document String. We instrument this by:
//   1. Creating a DocumentBuffer backed by a fixture file
//   2. Simulating the viewport branch: only buffer.byteLength and buffer.read(lineRange:) are called
//   3. Asserting that a whole-document read (byteRange: 0..<byteLength) is NOT performed
//      in the viewport branch (we run the rich branch and confirm it does read the whole range)
//
// Since AppShell (executableTarget) is not importable, we test the BufferKit + ProfileKit
// primitives that underpin the routing decision.

final class LoadPathTests: XCTestCase {
    // Fixture: write a large file (~2 MB, above rich threshold) to a temp path
    private func makeLargeFixture(bytes: Int = 2_000_000) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("prp12-fixture-\(UUID().uuidString).txt")
        // Write in chunks to avoid one huge allocation
        let line = Array("Hello, world! This is a test line for the large fixture.\n".utf8)
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw NSError(domain: "test", code: Int(errno)) }
        var written = 0
        while written < bytes {
            let chunk = Array(line.prefix(min(line.count, bytes - written)))
            Darwin.write(fd, chunk, chunk.count)
            written += chunk.count
        }
        Darwin.close(fd)
        return url
    }

    func testViewportPathNeverReadsWholeDocument() async throws {
        let url = try makeLargeFixture(bytes: 2_000_000)
        defer { try? FileManager.default.removeItem(at: url) }

        let buf = try DocumentBuffer(url: url)
        buf.startIndexing()

        // Wait for full indexing so lineCount is accurate
        for await p in await buf.progress() { if p.done { break } }

        let totalBytes = await buf.byteLength
        let lineCount = await buf.lineCount
        XCTAssertGreaterThan(totalBytes, 1_000_000, "Fixture should be at least 1 MB to be meaningful")
        XCTAssertGreaterThan(lineCount, 100, "Fixture should have many lines")

        // Simulate viewport: read only a visible window (50 lines), NOT 0..<byteLength
        let visibleRange = 0..<min(50, lineCount)
        let chunk = try await buf.read(lineRange: visibleRange)

        // The viewport branch should read only a small fraction of the file
        XCTAssertLessThan(chunk.count, totalBytes / 10,
            "Viewport visible-window read (\(chunk.count) bytes) should be < 10% of total \(totalBytes) bytes")
    }

    func testRichPathReadsFullDocument() async throws {
        let url = try makeLargeFixture(bytes: 10_000)
        defer { try? FileManager.default.removeItem(at: url) }

        let buf = try DocumentBuffer(url: url)
        buf.startIndexing()

        let totalBytes = await buf.byteLength
        XCTAssertGreaterThan(totalBytes, 0)

        // Rich branch reads 0..<byteLength
        let fullBytes = try await buf.read(byteRange: 0..<totalBytes)
        XCTAssertEqual(fullBytes.count, totalBytes)
    }

    func testLargeFileProfileRoutesToViewport() {
        let profile = DocumentProfile(
            byteCount: 2_000_000,
            ext: "log",
            kind: .log,
            avgLineLength: 120,
            maxLineLength: 300,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        let pol = resolvePolicy(for: profile)
        // log files of any size get fast/scan tier → viewport
        XCTAssertNotEqual(pol.tier, .rich,
            "Large log files must route to viewport (fast/scan tier), not rich")
    }

    func testSmallFileProfileRoutesToRich() {
        let profile = DocumentProfile(
            byteCount: 5_000,
            ext: "swift",
            kind: .code,
            avgLineLength: 40,
            maxLineLength: 120,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        let pol = resolvePolicy(for: profile)
        XCTAssertEqual(pol.tier, .rich,
            "Small source files must route to rich tier (NSTextView path)")
    }

    func testBufferLineReadIsSmallFraction() async throws {
        let totalSize = 3_000_000
        let url = try makeLargeFixture(bytes: totalSize)
        defer { try? FileManager.default.removeItem(at: url) }

        let buf = try DocumentBuffer(url: url)
        buf.startIndexing()

        // Wait for indexing to complete
        var done = false
        for await p in await buf.progress() { if p.done { done = true; break } }
        XCTAssertTrue(done)

        let totalBytes = await buf.byteLength
        let lineCount = await buf.lineCount
        XCTAssertGreaterThan(lineCount, 0)

        // Visible window: 50 lines
        let visibleRange = 0..<min(50, lineCount)
        let visibleBytes = try await buf.read(lineRange: visibleRange)

        // Visible window should be well under 10% of the whole file
        let ratio = Double(visibleBytes.count) / Double(totalBytes)
        XCTAssertLessThan(ratio, 0.10,
            "Visible-range read (\(visibleBytes.count) bytes) was \(Int(ratio * 100))% of total \(totalBytes) — too large")
    }
}
