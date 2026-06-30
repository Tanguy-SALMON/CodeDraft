#if canImport(AppKit)
import AppKit
import SwiftUI

/// A transient frosted toast shown over the editor to report what the play button did,
/// or that a paste-to-draft capture occurred.
///
/// Faithful port of the legacy `RunnerHUD` (CodeDraft/Sources/Document Window/RunnerHUD.swift).
/// Visual spec:
/// - Material:      `.ultraThinMaterial` capsule fill
/// - Border:        accent-tinted 0.5 pt stroke at 35 % opacity
/// - Shadow:        radius 10, y +4, black 22 %
/// - Symbol:        SF Symbol, 13 pt semibold, tinted to `NSColor.controlAccentColor`
/// - Text:          12 pt medium, `.primary`
/// - Padding:       14 H / 9 V
/// - Spring in:     response 0.32, dampingFraction 0.72, scale 0.92 → 1
/// - Dwell:         1.7 s (normal) / 2.6 s (error)
/// - Fade out:      easeInOut 0.28 s
/// - Cleanup delay: 0.32 s after fade starts (matches fade duration)
/// - Anchor:        `centerX`, 44 pt from bottom of the host view
enum RunnerHUD {

    /// Presents a transient HUD inside `host`, anchored bottom-centre.
    /// Self-dismisses after dwell + fade; removes its hosting view on completion (no leaks).
    ///
    /// - Parameters:
    ///   - host:    The view to overlay — typically the window's `contentView`.
    ///   - symbol:  An SF Symbol name for the leading glyph.
    ///   - message: One-line status string.
    ///   - isError: When `true` the HUD is red-tinted and dwells 2.6 s instead of 1.7 s.
    @MainActor
    static func show(in host: NSView, symbol: String, message: String, isError: Bool = false) {

        weak var weakHosting: NSHostingView<HUDView>?

        let content = HUDView(symbol: symbol, message: message, isError: isError) {
            guard let hosting = weakHosting else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.01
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
    /// completes (success or failure). Designed for external tool runs that may take
    /// a second or more (e.g. formatters, extractors).
    ///
    /// Reduce-Motion: the spinner respects `NSAccessibility.isReduceMotionEnabled`
    /// automatically (via NSProgressIndicator) — no explicit check needed.
    ///
    /// - Parameters:
    ///   - host:    The view to overlay — typically the window's `contentView`.
    ///   - message: One-line status message, e.g. "Formatting…".
    /// - Returns: A `FormatProgressToken` the caller must `dismiss()` when done.
    @MainActor
    @discardableResult
    static func showProgress(in host: NSView, message: String) -> FormatProgressToken {

        let controller = ProgressHUDController()

        let content = ProgressHUDView(message: message, controller: controller)
        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -44),
        ])

        let dismiss: @MainActor () -> Void = { [weak hosting] in
            controller.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                hosting?.removeFromSuperview()
            }
        }

        return FormatProgressToken(dismiss: dismiss)
    }
}


// MARK: - Progress Controller

/// Observable controller that signals when the progress HUD should dismiss.
@Observable
@MainActor
final class ProgressHUDController {

    var isDismissed: Bool = false

    fileprivate init() {}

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

private struct HUDView: View {

    let symbol: String
    let message: String
    var isError: Bool = false
    let onDismiss: () -> Void

    @State private var shown = false

    private var tint: Color {
        if isError { return .red }
        return Color(nsColor: .controlAccentColor)
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: shown)

            Text(message)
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
            Capsule(style: .continuous).stroke(tint.opacity(0.35), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .scaleEffect(shown ? 1 : 0.92)
        .opacity(shown ? 1 : 0)
        .fixedSize()
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                shown = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(isError ? 2.6 : 1.7))
                withAnimation(.easeInOut(duration: 0.28)) {
                    shown = false
                }
                try? await Task.sleep(for: .seconds(0.32))
                onDismiss()
            }
        }
    }
}


// MARK: - Progress HUD View

/// Persistent progress HUD shown while an external tool is running.
private struct ProgressHUDView: View {

    let message: String
    let controller: ProgressHUDController

    @State private var isShown = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { Color(nsColor: .controlAccentColor) }

    var body: some View {

        HStack(spacing: 9) {
            if reduceMotion {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accent.opacity(0.75))
            } else {
                ProgressIndicatorView()
                    .frame(width: 12, height: 12)
            }

            Text(message)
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
            Capsule(style: .continuous).stroke(accent.opacity(0.28), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .scaleEffect(isShown ? 1 : 0.92)
        .opacity(isShown ? 1 : 0)
        .fixedSize()
        .onAppear {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.74)) {
                isShown = true
            }
        }
        .onChange(of: controller.isDismissed) { _, isDismissed in
            if isDismissed {
                withAnimation(.easeInOut(duration: 0.22)) {
                    isShown = false
                }
            }
        }
    }
}


// MARK: - Spinner (AppKit NSProgressIndicator bridged to SwiftUI)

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
#endif
