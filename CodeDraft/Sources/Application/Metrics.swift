//
//  Metrics.swift
//  CodeDraft
//
//  Lightweight runtime performance metrics: cold-launch time, file-open time, memory footprint.
//  Read live:   log stream --predicate 'subsystem == "com.codedraft.metrics"'
//  Read after:  log show --last 5m --predicate 'subsystem == "com.codedraft.metrics"'
//

import Foundation
import OSLog

enum Metrics {

    static let log = Logger(subsystem: "com.codedraft.metrics", category: "perf")

    /// The cold-launch time in milliseconds, captured once at `logLaunch()`. Surfaced in the status bar.
    /// Written exactly once on the main thread at launch, before any reader exists.
    nonisolated(unsafe) static private(set) var coldLaunchMS: Double?

    /// Resident memory footprint of this process, in MB (0 if unavailable).
    static var memoryFootprintMB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Milliseconds since this process was forked — the true cold-launch time when read at didFinishLaunching.
    static var processUptimeMS: Double {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &kp, &size, nil, 0) == 0 else { return 0 }
        let s = kp.kp_proc.p_starttime
        let started = Double(s.tv_sec) + Double(s.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - started) * 1000
    }

    /// Time `body`, logging elapsed milliseconds and current footprint under `label`. Returns its result.
    @discardableResult
    static func measure<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
        let start = ContinuousClock.now
        let result = try body()
        log.notice("\(label, privacy: .public): \(elapsedMS(since: start), privacy: .public) ms, mem \(memoryFootprintMB, privacy: .public) MB")
        return result
    }

    /// Log the cold-launch time and idle footprint. Call once at didFinishLaunching.
    static func logLaunch() {
        let ms = processUptimeMS
        self.coldLaunchMS = ms
        log.notice("launch: \(ms, privacy: .public) ms, mem \(memoryFootprintMB, privacy: .public) MB")
    }

    static func elapsedMS(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: ContinuousClock.now)
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }
}
