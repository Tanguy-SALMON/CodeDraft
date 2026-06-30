import Foundation
import QuartzCore
import BufferKit

// RSS sampler, fps measurement, and signpost-timing helpers for end-to-end gates.

public struct MemProbe {
    // Sample RSS (physical footprint) in bytes via task_info.
    public static func rss() -> Int { residentBytes() }

    // Measure RSS while a file is open, before and after, returning the peak.
    // pre: RSS before open, post: RSS after open + settle.
    public static func measure(before: Int, after: Int) -> Int { max(after - before, 0) }
}

// Wall-clock timing utility for one-shot measurements.
public struct WallClock {
    let start: Double

    public init() { start = CACurrentMediaTime() }

    public func elapsedMs() -> Double { (CACurrentMediaTime() - start) * 1000 }
}

// Launch timing: captures the time from process start to the point where
// the editor window is "interactive" (first draw).
public struct LaunchProbe {
    // Returns the time from process launch to `now`, in milliseconds.
    public static func millisFromLaunch() -> Double {
        ProcessInfo.processInfo.systemUptime * 1000
    }
}

// FPS counter: given a sequence of per-frame elapsed-ms values, compute
// sustained fps and blank-frame count.
public struct FPSResult {
    public let fps: Double
    public let blankFrames: Int
    public let frameCount: Int
    public let maxFrameMs: Double
}

public func computeFPS(frameTimes: [Double], blankThresholdMs: Double = 16.6) -> FPSResult {
    guard !frameTimes.isEmpty else { return FPSResult(fps: 0, blankFrames: 0, frameCount: 0, maxFrameMs: 0) }
    let blanks = frameTimes.filter { $0 > blankThresholdMs }.count
    let avg = frameTimes.reduce(0, +) / Double(frameTimes.count)
    let fps = avg > 0 ? min(1000 / avg, 60) : 60
    let mx = frameTimes.max() ?? 0
    return FPSResult(fps: fps, blankFrames: blanks, frameCount: frameTimes.count, maxFrameMs: mx)
}
