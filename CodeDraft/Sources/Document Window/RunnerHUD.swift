//
//  RunnerHUD.swift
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

import SwiftUI
import AppKit
import Defaults

/// A transient frosted toast shown over the editor to report what the play button did.
///
/// Premium feel: springs in (scale + fade), the symbol gives a subtle bounce, it
/// dwells briefly, then eases out and removes its own hosting view. Tinted to the
/// active theme accent so it matches the find-bar aesthetic.
enum RunnerHUD {

    /// Presents a HUD inside `host`, anchored bottom-center, that self-dismisses.
    ///
    /// - Parameters:
    ///   - host: The view to overlay (typically the window's content view).
    ///   - symbol: An SF Symbol name for the leading glyph.
    ///   - message: The one-line status message.
    ///   - isError: When `true`, the HUD reads red and dwells a little longer.
    @MainActor
    static func show(in host: NSView, symbol: String, message: String, isError: Bool = false) {

        weak var weakHosting: NSHostingView<RunnerHUDView>?

        let content = RunnerHUDView(symbol: symbol, message: message, isError: isError) {
            guard let hosting = weakHosting else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.01
                hosting.removeFromSuperview()
            }
        }

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        weakHosting = hosting

        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -44),
        ])
    }


    /// Presents a persistent progress HUD inside `host`, anchored bottom-center.
    ///
    /// Unlike `show(in:symbol:message:)`, this HUD does NOT auto-dismiss — the caller
    /// is responsible for calling `dismiss()` on the returned token when the operation
    /// completes (success or failure). This is designed for external tool runs that may
    /// take a second or more.
    ///
    /// Reduce-Motion: the spinner respects `NSAccessibility.isReduceMotionEnabled`
    /// automatically (via NSProgressIndicator) — no explicit check needed.
    ///
    /// - Parameters:
    ///   - host: The view to overlay (typically the window's content view).
    ///   - message: The one-line status message, e.g. "Formatting…".
    /// - Returns: A `FormatProgressToken` the caller must `dismiss()` when done.
    @MainActor
    @discardableResult
    static func showProgress(in host: NSView, message: String) -> FormatProgressToken {

        // A reference-type controller lets the dismiss closure animate the SwiftUI state.
        let controller = ProgressHUDController()

        let content = RunnerProgressHUDView(message: message, controller: controller)
        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -44),
        ])

        let dismiss: @MainActor () -> Void = { [weak hosting] in
            controller.dismiss()
            // Remove the hosting view after the fade animation completes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                hosting?.removeFromSuperview()
            }
        }

        return FormatProgressToken(dismiss: dismiss)
    }
}


// MARK: - Progress Controller

/// Observable controller that signals when the progress HUD should dismiss.
/// The SwiftUI view observes `isDismissed` and triggers its own fade-out.
@Observable
@MainActor
final class ProgressHUDController {

    /// Flips to `true` when the caller wants the HUD to fade out.
    var isDismissed: Bool = false

    fileprivate init() {}

    /// Signals the SwiftUI view to begin its fade-out animation.
    fileprivate func dismiss() {
        self.isDismissed = true
    }
}


// MARK: - Progress Token

/// Opaque handle returned by `RunnerHUD.showProgress(in:message:)`.
/// Call `dismiss()` when the operation finishes to fade out and remove the HUD.
@MainActor
final class FormatProgressToken {

    private let _dismiss: @MainActor () -> Void
    private var dismissed = false

    fileprivate init(dismiss: @escaping @MainActor () -> Void) {
        self._dismiss = dismiss
    }

    /// Fades the progress HUD out and removes it. Safe to call multiple times.
    func dismiss() {
        guard !dismissed else { return }
        dismissed = true
        _dismiss()
    }
}


// MARK: - Result HUD View

/// The SwiftUI body of the runner HUD.
struct RunnerHUDView: View {

    let symbol: String
    let message: String
    var isError: Bool = false
    let onDismiss: () -> Void

    @State private var shown = false
    @AppStorage(.theme) private var themeName: String


    private var accent: Color {
        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()
        return Color(nsColor: theme.effectiveAccentColor)
    }

    private var tint: Color { self.isError ? .red : self.accent }


    var body: some View {

        HStack(spacing: 9) {
            Image(systemName: self.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(self.tint)
                .symbolEffect(.bounce, value: self.shown)

            Text(self.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial)
        }
        .overlay {
            Capsule(style: .continuous).stroke(self.tint.opacity(0.35), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .scaleEffect(self.shown ? 1 : 0.92)
        .opacity(self.shown ? 1 : 0)
        .fixedSize()
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                self.shown = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(self.isError ? 2.6 : 1.7))
                withAnimation(.easeInOut(duration: 0.28)) {
                    self.shown = false
                }
                try? await Task.sleep(for: .seconds(0.32))
                self.onDismiss()
            }
        }
    }
}


// MARK: - Progress HUD View

/// Persistent progress HUD shown while an external formatter is running.
///
/// Displays a subtle spinning indicator alongside the status message.
/// Fade-in is triggered from `onAppear`; fade-out is driven by the `controller`.
struct RunnerProgressHUDView: View {

    let message: String
    let controller: ProgressHUDController

    @State private var isShown = false
    @AppStorage(.theme) private var themeName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    private var accent: Color {
        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()
        return Color(nsColor: theme.effectiveAccentColor)
    }


    var body: some View {

        HStack(spacing: 9) {
            // Reduce-Motion: swap the animated spinner for a static ellipsis symbol.
            if reduceMotion {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(self.accent.opacity(0.75))
            } else {
                ProgressIndicatorView()
                    .frame(width: 12, height: 12)
            }

            Text(self.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            Capsule(style: .continuous).fill(.ultraThinMaterial)
        }
        .overlay {
            Capsule(style: .continuous).stroke(self.accent.opacity(0.28), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        // isShown drives both the in-animation (onAppear) and out-animation (controller.dismiss).
        .scaleEffect(self.isShown ? 1 : 0.92)
        .opacity(self.isShown ? 1 : 0)
        .fixedSize()
        .onAppear {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.74)) {
                self.isShown = true
            }
        }
        .onChange(of: self.controller.isDismissed) { _, isDismissed in
            if isDismissed {
                withAnimation(.easeInOut(duration: 0.22)) {
                    self.isShown = false
                }
            }
        }
    }
}


// MARK: - Spinner (AppKit NSProgressIndicator bridged to SwiftUI)

/// A lightweight NSProgressIndicator (spinning style) bridged to SwiftUI.
/// This avoids reimplementing the OS-native spinner and respects system Reduce-Motion
/// at the AppKit level automatically.
private struct ProgressIndicatorView: NSViewRepresentable {

    func makeNSView(context: Context) -> NSProgressIndicator {

        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        return indicator
    }

    func updateNSView(_ nsView: NSProgressIndicator, context: Context) {}
}
