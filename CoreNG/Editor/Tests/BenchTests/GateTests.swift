import XCTest
import AppKit
import BenchKit

// GateTests: one assert per view-dependent P-target.
// P1/P5/P12: run on small fixtures — always execute in CI.
// P2/P3/P4/P9: require the large corpus — XCTSkip if absent.
//
// A failure here means a view-level regression against the PRP.md §7 bar.

final class GateTests: XCTestCase {

    // Corpus directory: same default as Bench CLI (cwd/Bench)
    private static let corpusDir: URL = {
        if let env = ProcessInfo.processInfo.environment["BENCH_CORPUS"] {
            return URL(fileURLWithPath: env)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Bench")
    }()

    private var sourceFixture: URL { Self.corpusDir.appendingPathComponent("source.swift") }
    private var onelineFixture: URL { Self.corpusDir.appendingPathComponent("small/oneline.txt") }
    private var millionFixture: URL { Self.corpusDir.appendingPathComponent("million.txt") }
    private var hugeFixture: URL { Self.corpusDir.appendingPathComponent("huge.log") }

    override class func setUp() {
        super.setUp()
        let app = NSApplication.shared
        if app.delegate == nil {
            app.setActivationPolicy(.accessory)
        }
    }

    // P1: cold launch → interactive < 300ms (small fixture, always run)
    func testP1_launch_interactive() async throws {
        if !FileManager.default.fileExists(atPath: onelineFixture.path) {
            throw XCTSkip("P1: corpus not generated — run 'swift run Bench gen' first")
        }
        let result = await runP1(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P1 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P1: \(result.measured)")
        }
    }

    // P5: first paint of 10k-line source file < 100ms (always run)
    func testP5_first_paint_source() async throws {
        if !FileManager.default.fileExists(atPath: sourceFixture.path) {
            throw XCTSkip("P5: source.swift not found — run 'swift run Bench gen' first")
        }
        let result = await runP5(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P5 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P5: \(result.measured)")
        }
    }

    // P12: palette summon key→visible < 50ms (always run, no corpus needed)
    func testP12_palette_summon() async throws {
        let result = await runP12(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P12 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P12: \(result.measured)")
        }
    }

    // P2: open 1GB → interactive + full nav — skip if huge corpus absent
    func testP2_huge_file_open() async throws {
        if !FileManager.default.fileExists(atPath: hugeFixture.path) {
            throw XCTSkip("P2: huge.log not present — generate with BENCH_HUGE=1 swift run Bench gen")
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: hugeFixture.path)
        let size = (attrs?[.size] as? Int) ?? 0
        if size < 900_000_000 {
            throw XCTSkip("P2: huge.log is \(size) bytes — need ≥900 MB")
        }
        let result = await runP2(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P2 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P2: \(result.measured)")
        }
    }

    // P9: RSS with 1GB open ≤1.5× file size — skip if huge corpus absent
    func testP9_rss_huge_file() async throws {
        if !FileManager.default.fileExists(atPath: hugeFixture.path) {
            throw XCTSkip("P9: huge.log not present — generate with BENCH_HUGE=1 swift run Bench gen")
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: hugeFixture.path)
        let size = (attrs?[.size] as? Int) ?? 0
        if size < 900_000_000 {
            throw XCTSkip("P9: huge.log is \(size) bytes — need ≥900 MB")
        }
        let result = await runP9(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P9 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P9: \(result.measured)")
        }
    }

    // P3: keystroke latency @ 1M lines — requires BENCH_HUGE=1 (headless AppKit CG drain slow)
    func testP3_keystroke_latency() async throws {
        if !FileManager.default.fileExists(atPath: millionFixture.path) {
            throw XCTSkip("P3: million.txt not present — run 'swift run Bench gen' first")
        }
        if ProcessInfo.processInfo.environment["BENCH_HUGE"] == nil {
            throw XCTSkip("P3: set BENCH_HUGE=1 to enable million-line headless rendering tests")
        }
        let result = await runP3(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P3 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P3: \(result.measured)")
        }
    }

    // P4: scroll 1M lines 60fps — requires BENCH_HUGE=1 (headless AppKit CG drain slow)
    func testP4_scroll_fps() async throws {
        if !FileManager.default.fileExists(atPath: millionFixture.path) {
            throw XCTSkip("P4: million.txt not present — run 'swift run Bench gen' first")
        }
        if ProcessInfo.processInfo.environment["BENCH_HUGE"] == nil {
            throw XCTSkip("P4: set BENCH_HUGE=1 to enable million-line headless rendering tests")
        }
        let result = await runP4(corpusDir: Self.corpusDir)
        await MainActor.run { flushParkedWindows() }
        switch result.verdict {
        case .pass: break
        case .fail: XCTFail("P4 FAILED: \(result.measured) (target: \(result.target))")
        case .skip: throw XCTSkip("P4: \(result.measured)")
        }
    }
}
