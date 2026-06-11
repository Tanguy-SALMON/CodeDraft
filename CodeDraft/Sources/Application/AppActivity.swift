//
//  AppActivity.swift
//
//  CodeDraft
//
//  Tracks long-running, app-wide work so the UI can show a busy indicator and
//  the status-bar drop target can refuse new work while something is in flight.
//

import Observation

/// App-wide "busy" signal, driven by long operations such as binary/Office file extraction.
///
/// Long operations bracket their work with `begin()`/`end()` (ref-counted, so nested or
/// concurrent operations compose). Observers read `isBusy` to drive a loading indicator,
/// and the status-bar drop target refuses new drops while it is `true`.
@MainActor @Observable final class AppActivity {

    static let shared = AppActivity()

    /// The number of long operations currently in flight.
    private(set) var activeCount = 0

    /// Whether any long operation is currently running.
    var isBusy: Bool { self.activeCount > 0 }


    private init() { }


    /// Marks the start of a long operation. Balance every call with `end()`.
    func begin() {

        self.activeCount += 1
        if self.activeCount == 1 { BusyOverlay.shared.setBusy(true) }
    }


    /// Marks the end of a long operation.
    func end() {

        self.activeCount = max(0, self.activeCount - 1)
        if self.activeCount == 0 { BusyOverlay.shared.setBusy(false) }
    }
}
