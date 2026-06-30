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
            // onDismiss: called after the SwiftUI fade-out completes.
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
}

// MARK: - HUDView

/// The SwiftUI body of the runner HUD.  Matches legacy `RunnerHUDView` exactly.
private struct HUDView: View {

    let symbol: String
    let message: String
    var isError: Bool = false
    let onDismiss: () -> Void

    @State private var shown = false

    private var tint: Color {
        if isError { return .red }
        // Use the live theme accent (swizzled via NSColor.setThemeAccentColor in AppShell).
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
                // Dwell: 1.7 s normal, 2.6 s error (matches legacy exactly)
                try? await Task.sleep(for: .seconds(isError ? 2.6 : 1.7))
                withAnimation(.easeInOut(duration: 0.28)) {
                    shown = false
                }
                // Wait for the fade to complete before tearing down the view
                try? await Task.sleep(for: .seconds(0.32))
                onDismiss()
            }
        }
    }
}
#endif
