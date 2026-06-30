import AppKit
import Foundation
import QuartzCore
import BufferKit
import FileKit
import RenderKit
import ProfileKit
import HighlightKit

// HeadlessDriver: opens a fixture in a real NSWindow + DocumentRenderView and waits
// until the first draw fires. Returns an Interactive handle exposing the resolved
// SurfaceKind, RSS sampler, scripted keystrokes, and scroll.
//
// Architecture note: AppShell is an executableTarget and cannot be imported from BenchKit.
// HeadlessDriver replicates the relevant open + routing path using the same library
// primitives (FileKit, ProfileKit, RenderKit) without going through EditorWindowController.
// This gives us the real render stack through the view with zero AppShell dependency.

// Global parking lot: NSWindow/Interactive objects waiting for controlled deallocation.
// AppKit requires that NSWindow KVO teardown happens on a proper run loop cycle,
// not during Swift concurrency task autorelease pool drain (which causes UAF crashes).
// Call HeadlessDriver.flushParkedWindows() at the end of each test batch.
@MainActor
private var _parkedInteractives: [Interactive] = []

@MainActor
public func flushParkedWindows() {
    guard !_parkedInteractives.isEmpty else { return }
    // Release Interactive objects (and their NSWindows) inside a local autoreleasepool.
    // DO NOT call window.close() before release — close() + run-loop pumping causes a
    // double-free of NSWindow (the run loop drains an extra autoreleased reference that
    // NSWindow.close() creates, reducing refcount to 0 before Interactive.deinit runs).
    // Instead, let Interactive.deinit() release NSWindow naturally via ARC. The window
    // will be closed when all strong references are released.
    autoreleasepool {
        _parkedInteractives.removeAll()
    }
    // Drain any dealloc-triggered autoreleases.
    for _ in 0..<5 {
        autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.016)) }
    }
}

@MainActor
public final class Interactive {
    public let surfaceKind: SurfaceKind
    public let buffer: DocumentBuffer
    public let renderView: DocumentRenderView
    public let window: NSWindow

    // firstPaintMillis: wall-clock from open() call to first draw
    public let firstPaintMillis: Double

    init(surfaceKind: SurfaceKind, buffer: DocumentBuffer, renderView: DocumentRenderView,
         window: NSWindow, firstPaintMillis: Double) {
        self.surfaceKind = surfaceKind
        self.buffer = buffer
        self.renderView = renderView
        self.window = window
        self.firstPaintMillis = firstPaintMillis
    }

    // Cancel background tasks on the DocumentView to prevent UAF during pool drain.
    // Must be called before retire() to quiesce all pending async work.
    public func cancelTasks() {
        if let dv = renderView.scrollView.documentView as? DocumentView {
            dv.cancelPendingTasks()
        }
    }

    // Retire this session: cancel tasks and park the Interactive in the global holding array
    // so its NSWindow is NOT released during the current Swift concurrency task's autorelease
    // pool drain (which would cause KVO UAF crashes).
    // Do NOT call window.close() here — defer it to flushParkedWindows() which runs during
    // a controlled run loop cycle where AppKit KVO teardown is safe.
    // Call HeadlessDriver.flushParkedWindows() between gate functions or at the end of the
    // test batch to safely close and release the parked objects.
    public func retire() {
        cancelTasks()
        // Park self without closing the window — deferred to flushParkedWindows()
        _parkedInteractives.append(self)
    }

    // Send N printable ASCII keystrokes into the document view, measuring median input latency.
    // Returns (median ms, p99 ms). Run loop iterations are wrapped in autoreleasepool to
    // prevent AppKit objects from accumulating in the Swift task's outer autorelease pool.
    public func sendKeystrokes(_ n: Int) async -> (median: Double, p99: Double) {
        guard let dv = renderView.scrollView.documentView as? DocumentView else {
            return (0, 0)
        }
        renderView.focusEditor()
        var times: [Double] = []
        times.reserveCapacity(n)
        let chars = "abcdefghijklmnopqrstuvwxyz"
        for i in 0..<n {
            let ch = String(chars[chars.index(chars.startIndex, offsetBy: i % chars.count)])
            let t0 = CACurrentMediaTime()
            dv.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0))
            autoreleasepool {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            }
            let elapsed = (CACurrentMediaTime() - t0) * 1000
            times.append(elapsed)
        }
        times.sort()
        let median = times[times.count / 2]
        let p99 = times[min(Int(Double(times.count) * 0.99), times.count - 1)]
        return (median, p99)
    }

    // Scripted scroll: programmatically scroll from top to bottom in steps,
    // measuring sustained fps and blank-frame (>16.6ms) count.
    // Returns (fps, blankFrameCount).
    public func scrollEndToEnd(steps: Int = 60) async -> (fps: Double, blankFrames: Int) {
        guard let sv = renderView.scrollView as NSScrollView?,
              let dv = sv.documentView else {
            return (60, 0)
        }
        let totalHeight = dv.frame.height
        let viewHeight = sv.contentView.bounds.height
        guard totalHeight > viewHeight else { return (60, 0) }

        var blankFrames = 0
        var frameTimes: [Double] = []
        let scrollStep = totalHeight / CGFloat(steps)
        var y: CGFloat = 0

        for _ in 0..<steps {
            let t0 = CACurrentMediaTime()
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
            autoreleasepool {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            }
            let elapsed = (CACurrentMediaTime() - t0) * 1000
            frameTimes.append(elapsed)
            if elapsed > 16.6 { blankFrames += 1 }
            y = min(y + scrollStep, totalHeight - viewHeight)
        }
        let avgMs = frameTimes.reduce(0, +) / Double(frameTimes.count)
        let fps = avgMs > 0 ? min(1000 / avgMs, 60) : 60
        return (fps, blankFrames)
    }
}

public enum HeadlessDriver {
    // Open a fixture URL in a real NSWindow backed by DocumentRenderView.
    // The async version just calls svc.open() then bridges to the synchronous AppKit phase.
    // Keeping AppKit work in a NON-async function prevents Swift concurrency task-level
    // autorelease pool drain from crashing when releasing NSWindow KVO observer objects.
    @MainActor
    public static func open(url: URL, timeoutSeconds: Double = 10.0) async throws -> Interactive {
        ensureAppKit()
        let startT = CACurrentMediaTime()
        let svc = FileService()
        let result = try await svc.open(url)
        return openSync(result: result, url: url, startT: startT, timeoutSeconds: timeoutSeconds)
    }

    // Synchronous AppKit phase: create the window, install the render view, pump the run
    // loop until first paint, return Interactive.
    // NOT async — all AppKit/ObjC autorelease activity is scoped inside an explicit
    // autoreleasepool {} block, keeping it OUT of the enclosing Swift concurrency task's
    // implicit autorelease pool. This fixes the NSKVONotifying_NSWindow UAF crash seen on
    // macOS 26 + Swift 6.3 where task-pool drain releases NSWindow KVO objects.
    @MainActor
    public static func openSync(result: OpenResult, url: URL, startT: CFTimeInterval, timeoutSeconds: Double = 10.0) -> Interactive {
        // Resolve tier via ProfileKit (pure Swift, no autorelease concerns)
        let headBytes = Array(result.originalData.prefix(65536))
        let shape = DocumentProfile.lineShape(headSample: headBytes)
        let ext = url.pathExtension.lowercased()
        let kind = DocumentProfile.sniff(extension: ext, headSample: headBytes, isBinary: result.metadata.isBinary)
        let profile = DocumentProfile(
            byteCount: result.metadata.byteCount,
            ext: ext, kind: kind,
            avgLineLength: shape.avg, maxLineLength: shape.max,
            hasNewlineInHead: shape.hasNewline,
            isWritable: !result.metadata.isReadOnly,
            isBinary: result.metadata.isBinary,
            encoding: result.metadata.encoding,
            lineEnding: result.metadata.lineEnding,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        let policy = resolvePolicy(for: profile)
        let surfaceKind: SurfaceKind = (policy.tier == .rich) ? .rich : .viewport

        var firstPaintMs: Double = 0
        var w: NSWindow!
        var renderView: DocumentRenderView!

        autoreleasepool {
            // Create window with deferred display
            w = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 900, height: 650),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: true
            )
            w.title = url.lastPathComponent

            let theme: Theme = .defaultLight
            renderView = DocumentRenderView(buffer: result.buffer, theme: theme)

            // Plain NSView container (no NSViewController) to minimize AppKit KVO setup
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 650))
            renderView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(renderView)
            NSLayoutConstraint.activate([
                renderView.topAnchor.constraint(equalTo: container.topAnchor),
                renderView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                renderView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                renderView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
            w.contentView = container
            w.orderFrontRegardless()

            // Poll until first paint or timeout
            let deadline = CACurrentMediaTime() + timeoutSeconds
            var painted = false
            while !painted && CACurrentMediaTime() < deadline {
                autoreleasepool {
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.016))
                }
                if let dv = renderView.scrollView.documentView as? DocumentView, dv.firstPaintFired {
                    painted = true
                }
            }
            firstPaintMs = (CACurrentMediaTime() - startT) * 1000
        }

        return Interactive(
            surfaceKind: surfaceKind,
            buffer: result.buffer,
            renderView: renderView,
            window: w,
            firstPaintMillis: firstPaintMs
        )
    }

    // RSS sample after a file is open and settled.
    public static func currentRSS() -> Int { residentBytes() }

    @MainActor
    private static func ensureAppKit() {
        let app = NSApplication.shared
        if app.delegate == nil {
            let d = BenchAppDelegate()
            app.delegate = d
        }
    }
}

// Minimal AppKit delegate for the headless Bench process.
// Does NOT call NSApp.run() — the driver pumps the run loop manually.
@MainActor
private final class BenchAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {}
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
}

// SurfaceKind re-export for callers that only import BenchKit
public enum SurfaceKind: Sendable, Equatable { case rich, viewport }
