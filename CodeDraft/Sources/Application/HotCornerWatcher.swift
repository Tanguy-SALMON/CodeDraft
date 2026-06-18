//
//  HotCornerWatcher.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit

// MARK: - ScreenCorner

/// The four screen corners the user can choose from.
enum ScreenCorner: Int, CaseIterable, Identifiable {

    case topLeft     = 0
    case topRight    = 1
    case bottomLeft  = 2
    case bottomRight = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .topLeft:     "Top Left"
        case .topRight:    "Top Right"
        case .bottomLeft:  "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

// MARK: - HotCornerWatcher

/// Watches global mouse-moved events and fires an action when the pointer
/// dwells (~300 ms) in the configured screen corner.
///
/// - Requires Accessibility permission (`AXIsProcessTrusted()`).  The watcher
///   silently no-ops if permission is absent; the Settings UI surfaces a one-time
///   prompt to guide the user.
/// - Debounced so rapid pointer movement through the corner doesn't spam the action.
/// - Tear down is clean: calling `stop()` removes the global event monitor.
@MainActor
final class HotCornerWatcher {

    // MARK: Shared instance

    static let shared = HotCornerWatcher()

    // MARK: Private

    private var monitor: Any?
    private var dwellTask: Task<Void, Never>?
    private var lastFiredCorner: ScreenCorner?

    /// Threshold (in pixels) from the edge of the screen for a corner hit.
    private let threshold: CGFloat = 6

    /// How long the pointer must stay in the corner before the action fires.
    private let dwellDuration: Duration = .milliseconds(300)

    private init() { }

    // MARK: - Public API

    /// Starts watching for hot-corner dwell events.
    ///
    /// - Parameters:
    ///   - corner: Which screen corner triggers the action.
    ///   - action: Closure to call when the dwell completes.
    func start(corner: ScreenCorner, action: @escaping () -> Void) {

        stop()

        guard AXIsProcessTrusted() else { return }

        monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            guard let self else { return }
            Task { @MainActor in
                self.handleMouseMoved(location: NSEvent.mouseLocation,
                                      corner: corner,
                                      action: action)
            }
        }
    }

    /// Stops the watcher and cancels any pending dwell timer.
    func stop() {

        dwellTask?.cancel()
        dwellTask = nil

        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        lastFiredCorner = nil
    }

    // MARK: - Private

    private func handleMouseMoved(location: CGPoint,
                                   corner: ScreenCorner,
                                   action: @escaping () -> Void) {

        guard let screen = NSScreen.main else { return }
        let frame = screen.frame

        let inCorner = isInCorner(location, corner: corner, frame: frame)

        if inCorner {
            // Already have a pending dwell — let it run.
            guard dwellTask == nil else { return }

            dwellTask = Task { [weak self] in
                try? await Task.sleep(for: dwellDuration)
                guard !Task.isCancelled else { return }

                // Only fire once per continuous dwell; require the pointer to leave
                // and re-enter the corner before firing again.
                if self?.lastFiredCorner != corner {
                    self?.lastFiredCorner = corner
                    action()
                }
                self?.dwellTask = nil
            }
        } else {
            // Pointer left the corner — cancel any pending dwell and reset.
            if lastFiredCorner == corner {
                lastFiredCorner = nil
            }
            dwellTask?.cancel()
            dwellTask = nil
        }
    }

    private func isInCorner(_ point: CGPoint, corner: ScreenCorner, frame: CGRect) -> Bool {

        let t = threshold
        switch corner {
        case .topLeft:
            return point.x <= frame.minX + t && point.y >= frame.maxY - t
        case .topRight:
            return point.x >= frame.maxX - t && point.y >= frame.maxY - t
        case .bottomLeft:
            return point.x <= frame.minX + t && point.y <= frame.minY + t
        case .bottomRight:
            return point.x >= frame.maxX - t && point.y <= frame.minY + t
        }
    }
}

// MARK: - Accessibility permission helpers

extension HotCornerWatcher {

    /// Returns `true` if the process has Accessibility permission.
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Prompts the user to grant Accessibility permission via System Settings.
    static func requestAccessibilityPermission() {

        let options: [CFString: Bool] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
