import AppKit

// Monotonic process-start marker for the launch-time metric (captured as early as possible).
let appProcessStart = ProcessInfo.processInfo.systemUptime

// Top-level executable code runs on the main thread. Assign the delegate
// SYNCHRONOUSLY before run() so applicationWill/DidFinishLaunching reach it,
// and keep a strong top-level reference — NSApplication.delegate is weak.
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
