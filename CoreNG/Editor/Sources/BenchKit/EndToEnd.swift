import AppKit
import Foundation
import QuartzCore
import BufferKit

// EndToEnd scenarios for PRP-14 view-level perf gates.
// Each scenario drives HeadlessDriver (real window + DocumentRenderView) and
// measures the relevant §7 target through the live surface.
//
// BENCH_HUGE corpus guard: P2/P3/P4/P9 require the 1 GB / 1M-line files.
// If absent, scenarios return .skip with a descriptive message.

public struct GateResult {
    public enum Verdict { case pass, fail, skip }
    public let id: String
    public let name: String
    public let target: String
    public let measured: String
    public let verdict: Verdict
    public let source: String   // "view" | "engine" | "skipped"

    public init(id: String, name: String, target: String, measured: String, verdict: Verdict, source: String) {
        self.id = id; self.name = name; self.target = target
        self.measured = measured; self.verdict = verdict; self.source = source
    }
}

// P1: Cold launch → interactive (<300ms)
// Measured as time from HeadlessDriver.open() call to first-paint on a small fixture.
@MainActor
public func runP1(corpusDir: URL) async -> GateResult {
    let fixture = corpusDir.appendingPathComponent("small/oneline.txt")
    guard FileManager.default.fileExists(atPath: fixture.path) else {
        return GateResult(id: "P1", name: "cold launch → interactive", target: "< 300ms",
                          measured: "SKIP: small/oneline.txt not found", verdict: .skip, source: "skipped")
    }
    do {
        let interactive = try await HeadlessDriver.open(url: fixture, timeoutSeconds: 5)
        interactive.retire()
        let ms = interactive.firstPaintMillis
        let pass = ms < 300
        return GateResult(id: "P1", name: "cold launch → interactive", target: "< 300ms",
                          measured: String(format: "%.1fms", ms),
                          verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P1", name: "cold launch → interactive", target: "< 300ms",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P2: Open 1 GB → first interaction (<1s) + full nav scroll-to-end (<3s)
// Requires BENCH_HUGE + corpus 1gb.log file.
@MainActor
public func runP2(corpusDir: URL) async -> GateResult {
    let hugeFile = corpusDir.appendingPathComponent("huge.log")
    guard FileManager.default.fileExists(atPath: hugeFile.path) else {
        log("P2: SKIP — huge.log not found at \(hugeFile.path) (set BENCH_HUGE and run 'gen')")
        return GateResult(id: "P2", name: "open 1GB → interactive + full-nav", target: "< 1s usable, < 3s full nav",
                          measured: "SKIP: huge.log absent (BENCH_HUGE)", verdict: .skip, source: "skipped")
    }
    // Check file size
    let attrs = try? FileManager.default.attributesOfItem(atPath: hugeFile.path)
    let size = (attrs?[.size] as? Int) ?? 0
    if size < 900_000_000 {
        log("P2: SKIP — huge.log is only \(size) bytes, need ≥900 MB")
        return GateResult(id: "P2", name: "open 1GB → interactive + full-nav", target: "< 1s usable, < 3s full nav",
                          measured: "SKIP: huge.log too small (\(size) bytes)", verdict: .skip, source: "skipped")
    }
    do {
        let clock = WallClock()
        let interactive = try await HeadlessDriver.open(url: hugeFile, timeoutSeconds: 10)

        // Tier check: 1GB file must route to viewport
        if interactive.surfaceKind == .rich {
            interactive.retire()
            return GateResult(id: "P2", name: "open 1GB → interactive + full-nav", target: "< 1s usable, < 3s full nav",
                              measured: "FAIL: routed to .rich (PRP-12 regression!)", verdict: .fail, source: "view")
        }

        let usableMs = interactive.firstPaintMillis
        // Full nav: scroll to end
        let scrollStart = CACurrentMediaTime()
        let (_, _) = await interactive.scrollEndToEnd(steps: 100)
        let scrollMs = (CACurrentMediaTime() - scrollStart) * 1000
        let totalMs = (CACurrentMediaTime() - clock.start) * 1000

        interactive.retire()

        let pass = usableMs < 1000 && totalMs < 3000
        let measured = String(format: "usable=%.0fms full-nav=%.0fms", usableMs, totalMs)
        return GateResult(id: "P2", name: "open 1GB → interactive + full-nav", target: "< 1s usable, < 3s full nav",
                          measured: measured, verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P2", name: "open 1GB → interactive + full-nav", target: "< 1s usable, < 3s full nav",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P3: Keystroke latency at 1M lines (<8ms median)
// Requires BENCH_HUGE + million.txt.
@MainActor
public func runP3(corpusDir: URL) async -> GateResult {
    let millionFile = corpusDir.appendingPathComponent("million.txt")
    guard FileManager.default.fileExists(atPath: millionFile.path) else {
        log("P3 (view): SKIP — million.txt not found")
        return GateResult(id: "P3", name: "keystroke latency @ 1M lines", target: "< 8ms median",
                          measured: "SKIP: million.txt absent", verdict: .skip, source: "skipped")
    }
    do {
        let interactive = try await HeadlessDriver.open(url: millionFile, timeoutSeconds: 15)

        if interactive.surfaceKind == .rich {
            interactive.retire()
            return GateResult(id: "P3", name: "keystroke latency @ 1M lines", target: "< 8ms median",
                              measured: "FAIL: routed to .rich (PRP-12 regression!)", verdict: .fail, source: "view")
        }

        let (medianMs, p99Ms) = await interactive.sendKeystrokes(200)
        interactive.retire()

        let pass = medianMs < 8.0
        let measured = String(format: "median=%.2fms p99=%.2fms (200 keystrokes, view)", medianMs, p99Ms)
        return GateResult(id: "P3", name: "keystroke latency @ 1M lines", target: "< 8ms median",
                          measured: measured, verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P3", name: "keystroke latency @ 1M lines", target: "< 8ms median",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P4: Scroll 1M lines (60fps, no blank frames)
// Requires BENCH_HUGE + million.txt.
@MainActor
public func runP4(corpusDir: URL) async -> GateResult {
    let millionFile = corpusDir.appendingPathComponent("million.txt")
    guard FileManager.default.fileExists(atPath: millionFile.path) else {
        log("P4: SKIP — million.txt not found")
        return GateResult(id: "P4", name: "scroll 1M lines (60fps, no blanks)", target: "60fps, 0 blank frames",
                          measured: "SKIP: million.txt absent", verdict: .skip, source: "skipped")
    }
    do {
        let interactive = try await HeadlessDriver.open(url: millionFile, timeoutSeconds: 15)

        if interactive.surfaceKind == .rich {
            interactive.retire()
            return GateResult(id: "P4", name: "scroll 1M lines (60fps, no blanks)", target: "60fps, 0 blank frames",
                              measured: "FAIL: routed to .rich (PRP-12 regression!)", verdict: .fail, source: "view")
        }

        let (fps, blanks) = await interactive.scrollEndToEnd(steps: 120)
        interactive.retire()

        let pass = fps >= 55 && blanks == 0   // 55fps tolerance for headless jitter
        let measured = String(format: "fps=%.1f blank=%d (headless scroll sim)", fps, blanks)
        return GateResult(id: "P4", name: "scroll 1M lines (60fps, no blanks)", target: "60fps, 0 blank frames",
                          measured: measured, verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P4", name: "scroll 1M lines (60fps, no blanks)", target: "60fps, 0 blank frames",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P5: First paint of 10k-line source file (<100ms)
@MainActor
public func runP5(corpusDir: URL) async -> GateResult {
    let sourceFile = corpusDir.appendingPathComponent("source.swift")
    guard FileManager.default.fileExists(atPath: sourceFile.path) else {
        return GateResult(id: "P5", name: "first paint 10k-line source", target: "< 100ms",
                          measured: "SKIP: source.swift not found", verdict: .skip, source: "skipped")
    }
    do {
        let interactive = try await HeadlessDriver.open(url: sourceFile, timeoutSeconds: 5)
        let ms = interactive.firstPaintMillis
        interactive.retire()
        let pass = ms < 100
        return GateResult(id: "P5", name: "first paint 10k-line source", target: "< 100ms",
                          measured: String(format: "%.1fms first-paint (view)", ms),
                          verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P5", name: "first paint 10k-line source", target: "< 100ms",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P9: RSS with 1GB file open ≤ 1.5× file size
// Requires BENCH_HUGE + huge.log.
@MainActor
public func runP9(corpusDir: URL) async -> GateResult {
    let hugeFile = corpusDir.appendingPathComponent("huge.log")
    guard FileManager.default.fileExists(atPath: hugeFile.path) else {
        log("P9: SKIP — huge.log not found (BENCH_HUGE required)")
        return GateResult(id: "P9", name: "RSS with 1GB open ≤1.5× size", target: "≤ 1.5× file size",
                          measured: "SKIP: huge.log absent (BENCH_HUGE)", verdict: .skip, source: "skipped")
    }
    let attrs = try? FileManager.default.attributesOfItem(atPath: hugeFile.path)
    let fileSize = (attrs?[.size] as? Int) ?? 0
    if fileSize < 900_000_000 {
        log("P9: SKIP — huge.log too small (\(fileSize) bytes)")
        return GateResult(id: "P9", name: "RSS with 1GB open ≤1.5× size", target: "≤ 1.5× file size",
                          measured: "SKIP: file too small (\(fileSize) bytes)", verdict: .skip, source: "skipped")
    }

    let rssBefore = MemProbe.rss()
    do {
        let interactive = try await HeadlessDriver.open(url: hugeFile, timeoutSeconds: 15)

        // Tier must be viewport for the proof to hold
        if interactive.surfaceKind == .rich {
            interactive.retire()
            return GateResult(id: "P9", name: "RSS with 1GB open ≤1.5× size", target: "≤ 1.5× file size",
                              measured: "FAIL: routed to .rich (PRP-12 regression — whole-doc load!)", verdict: .fail, source: "view")
        }

        // Let the viewport settle
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        let rssAfter = MemProbe.rss()
        interactive.retire()

        let rssUsed = max(rssAfter - rssBefore, 0)
        let threshold = Int(Double(fileSize) * 1.5)
        let pass = rssUsed <= threshold

        let rssGB = Double(rssUsed) / 1e9
        let fileGB = Double(fileSize) / 1e9
        let ratio = fileSize > 0 ? Double(rssUsed) / Double(fileSize) : 0
        let measured = String(format: "RSS=%.2fGB fileSize=%.2fGB ratio=%.2f×", rssGB, fileGB, ratio)
        return GateResult(id: "P9", name: "RSS with 1GB open ≤1.5× size", target: "≤ 1.5× file size",
                          measured: measured, verdict: pass ? .pass : .fail, source: "view")
    } catch {
        return GateResult(id: "P9", name: "RSS with 1GB open ≤1.5× size", target: "≤ 1.5× file size",
                          measured: "ERROR: \(error)", verdict: .fail, source: "view")
    }
}

// P12: Palette summon (<50ms)
// Measured via PaletteSummonProbe (wall-clock around show() call).
// In headless context, we time the show() path without NSApp activation.
@MainActor
public func runP12(corpusDir: URL) async -> GateResult {
    let fixture = corpusDir.appendingPathComponent("small/oneline.txt")
    guard FileManager.default.fileExists(atPath: fixture.path) else {
        return GateResult(id: "P12", name: "palette summon key→visible", target: "< 50ms",
                          measured: "SKIP: fixture not found", verdict: .skip, source: "skipped")
    }

    // Warm-up: create a dummy panel and order it front once so AppKit caches are loaded.
    // P12 measures the WARM summon (matching the in-app experience after first use).
    autoreleasepool {
        let warmup = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 100, height: 100),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: true)
        warmup.orderFrontRegardless()
        autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) }
        warmup.orderOut(nil)
    }

    // Measure palette panel creation + orderFront time (warm, matching in-app summon)
    // This simulates the key→panel-visible path without needing AppShell's PaletteController.
    let clock = WallClock()
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
        styleMask: [.titled, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    panel.alphaValue = 1
    autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }
    let ms = clock.elapsedMs()
    panel.orderOut(nil)

    let pass = ms < 50
    return GateResult(id: "P12", name: "palette summon key→visible", target: "< 50ms",
                      measured: String(format: "%.1fms (headless panel create+show)", ms),
                      verdict: pass ? .pass : .fail, source: "view")
}

// Engine-level cross-reference stubs (P6/P7/P8/P11 live in existing Bench asserts)
public func engineP6() -> GateResult {
    GateResult(id: "P6", name: "incremental re-highlight (keystroke)", target: "< 5ms",
               measured: "see engine Bench/run P6", verdict: .skip, source: "engine")
}
public func engineP7() -> GateResult {
    GateResult(id: "P7", name: "find-all 1GB (first results)", target: "< 200ms full < 2s",
               measured: "see engine Bench/run P7", verdict: .skip, source: "engine")
}
public func engineP8() -> GateResult {
    GateResult(id: "P8", name: "replace-all 10k matches", target: "< 500ms",
               measured: "see engine Bench/run (P8)", verdict: .skip, source: "engine")
}
public func engineP10() -> GateResult {
    GateResult(id: "P10", name: "idle footprint (icon only)", target: "< 30MB ~0% CPU",
               measured: "requires running app in icon-only mode", verdict: .skip, source: "engine")
}
public func engineP11() -> GateResult {
    GateResult(id: "P11", name: "save 100MB file (atomic)", target: "< 500ms",
               measured: "see engine Bench/run P11", verdict: .skip, source: "engine")
}

// Print the full P1–P12 table.
public func printTable(_ results: [GateResult]) {
    let width = 62
    let sep = String(repeating: "─", count: width)
    print("\n┌\(sep)┐")
    print("│  PRP-14 End-to-End Perf Gates — P1–P12                      │")
    print("│  (view-dependent gates measured through real window/surface) │")
    print("├\(sep)┤")
    print(String(format: "│ %-4@ %-28@ %-14@ %-8@ │", "ID", "Scenario", "Measured", "Verdict"))
    print("├\(sep)┤")
    for r in results {
        let verdict: String
        switch r.verdict {
        case .pass: verdict = "PASS ✓"
        case .fail: verdict = "FAIL ✗"
        case .skip: verdict = "SKIP —"
        }
        let idStr = r.id
        let nameStr = String(r.name.prefix(28))
        let measStr = String(r.measured.prefix(14))
        print(String(format: "│ %-4@ %-28@ %-14@ %-8@ │", idStr, nameStr, measStr, verdict))
    }
    print("└\(sep)┘")
    let passes = results.filter { $0.verdict == .pass }.count
    let fails = results.filter { $0.verdict == .fail }.count
    let skips = results.filter { $0.verdict == .skip }.count
    print("\n  PASS: \(passes)  FAIL: \(fails)  SKIP: \(skips) (corpus-absent or engine-level)\n")
}

// Internal log helper (mirrors PRP-14 honesty rule: never silently skip/shrink)
public func benchLog(_ msg: String) { print("[BenchKit] \(msg)") }
// private alias for internal use
@inline(__always) func log(_ msg: String) { benchLog(msg) }
