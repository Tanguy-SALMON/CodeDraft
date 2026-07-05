import Foundation
import HostKit
import HighlightKit

// MARK: - PRP-3 Editor Grid (P15)
//
// Graph-paper `.background` decoration sized to font metrics.
// Faithful port of the legacy EditorTextView.drawEditorGrid(in:) implementation.
//
// Legacy behavior replicated:
//   * UserDefaults key: "showsEditorGrid" (matches legacy DefaultKey)
//   * Color: theme background blended 1/16 toward black (NSColor.blended API)
//     Falls back to NSColor.windowBackgroundColor when no theme background is set.
//   * Horizontal lines: full-width hairline rules at each line bottom.
//     CoreNG approximates with uniform vSpacing = lineHeight (no layout manager).
//   * Vertical lines: interval = lineHeight (square cells), offset by textContainerInset.
//   * Overlay: plain NSHostingView, no NSVisualEffectView wrapping, below all subviews.
//   * Update triggers: theme change updates color; mounted via overlayContainerView seam.

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class EditorGridFeature: AppFeature {

    private var gridStates: [ObjectIdentifier: GridState] = [:]
    private var themeProvider: ThemeProvider?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        themeProvider = app.theme
        app.commands.register([
            Command(
                id: "grid.toggle",
                title: "Toggle Editor Grid",
                subtitle: "Show/hide the graph-paper background grid",
                symbolName: "grid",
                run: { [weak self] in self?.toggleFrontDocument() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let state = GridState(ctx: ctx, themeProvider: themeProvider)
        let key = ObjectIdentifier(ctx.buffer)
        gridStates[key] = state

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        _ = self?.gridStates.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        guard let state = gridStates.frontValue(window: { $0.hostWindow }) else { return }
        state.toggleGrid()
    }
}

// MARK: - GridState

@MainActor
final class GridState {
    private let ctx: DocumentContext

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }
    private let themeProvider: ThemeProvider?
    private var hostingView: NSHostingView<GridOverlayView>?
    private(set) var isEnabled: Bool = false
    private var metrics: GridMetrics
    private var gridColor: NSColor

    // Legacy DefaultKey raw value: "showsEditorGrid"
    private static let udKey = "showsEditorGrid"

    private var fontChangeObserver: NSObjectProtocol?

    init(ctx: DocumentContext, themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.themeProvider = themeProvider
        self.metrics = GridState.liveMetrics(ctx: ctx)
        self.gridColor = GridState.computeGridColor(theme: themeProvider?.current)

        // Subscribe to theme changes to update grid color live
        if let tp = themeProvider {
            Task { [weak self] in
                guard let self else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.gridColor = GridState.computeGridColor(theme: theme)
                        if self.isEnabled { self.refreshOverlayColor() }
                    }
                }
            }
        }

        // Re-sync grid spacing whenever the editor font (family OR size) changes — ⌘+/⌘-,
        // the font picker, or the Settings font-family menu all post this. Without this the
        // grid keeps stale spacing from whichever font was live at document-open time.
        // Features (this target) sits BELOW AppShell in the dependency graph, so it can't
        // import AppShell to reference `Notification.Name.editorFontChanged` directly — match
        // by the same raw name instead (defined in AppShell/SettingsWindowController.swift;
        // keep both in sync if it's ever renamed).
        fontChangeObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("CodeDraft.editorFontChanged"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.metrics = GridState.liveMetrics(ctx: self.ctx)
                if self.isEnabled { self.refreshOverlayMetrics() }
            }
        }

        // Restore persisted toggle state
        if UserDefaults.standard.bool(forKey: Self.udKey) {
            Task { @MainActor [weak self] in self?.enableGrid() }
        }
    }

    deinit {
        if let obs = fontChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Real (not guessed) grid metrics from the live surfaces seam, falling back to the
    /// point-size approximation (`GridMetrics(fontSize:square:)`) when no NSTextView-backed
    /// metrics are available yet (e.g. huge-file viewport tier, or before the surface mounts).
    private static func liveMetrics(ctx: DocumentContext) -> GridMetrics {
        if let real = ctx.surfaces.currentLineMetrics?() {
            return GridMetrics(
                horizontalSpacing: real.lineHeight,
                verticalSpacing: real.lineHeight,
                topInset: real.topInset
            )
        }
        let fontSize = ctx.surfaces.currentFontSize?() ?? 13
        return GridMetrics(fontSize: fontSize, square: true)
    }

    // Subtle graph-paper lines. The legacy app blended the background *toward black*,
    // which works on a light background but muddies a dark one (dark-on-dark lines that
    // fight the text). A pure-white hairline (even at low alpha) reads as too bright/stark
    // against a near-black editor background, so on dark themes we use a muted mid-gray
    // instead of stark white — still visibly a grid, never a glowing overlay.
    private static func computeGridColor(theme: Theme?) -> NSColor {
        let base: NSColor
        if let bg = theme?.background {
            base = NSColor(red: bg.r, green: bg.g, blue: bg.b, alpha: 1)
        } else {
            base = .windowBackgroundColor
        }
        let rgb = base.usingColorSpace(.deviceRGB)
        let luminance = rgb.map {
            0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent
        } ?? 0.5
        let line: NSColor = luminance < 0.5 ? NSColor(white: 0.55, alpha: 1) : NSColor(white: 0.25, alpha: 1)
        return line.withAlphaComponent(0.06)
    }

    func toggleGrid() {
        if isEnabled { disableGrid() } else { enableGrid() }
    }

    private func enableGrid() {
        guard !isEnabled else { return }
        isEnabled = true
        UserDefaults.standard.set(true, forKey: Self.udKey)
        mountOverlay()
    }

    private func disableGrid() {
        guard isEnabled else { return }
        isEnabled = false
        UserDefaults.standard.set(false, forKey: Self.udKey)
        removeOverlay()
    }

    private func mountOverlay() {
        guard hostingView == nil else { return }
        guard let container = ctx.surfaces.overlayContainerView?() else { return }

        let overlayView = GridOverlayView(metrics: metrics, gridColor: Color(gridColor))
        let hv = NSHostingView(rootView: overlayView)
        hv.translatesAutoresizingMaskIntoConstraints = false
        hv.wantsLayer = true
        // Fully transparent background - the Canvas draws only the hairlines
        hv.layer?.backgroundColor = NSColor.clear.cgColor

        // Insert below all existing subviews so the grid sits behind the editor
        if let first = container.subviews.first {
            container.addSubview(hv, positioned: NSWindow.OrderingMode.below, relativeTo: first)
        } else {
            container.addSubview(hv)
        }
        NSLayoutConstraint.activate([
            hv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hv.topAnchor.constraint(equalTo: container.topAnchor),
            hv.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        hostingView = hv
    }

    private func removeOverlay() {
        hostingView?.removeFromSuperview()
        hostingView = nil
    }

    /// Update the root view of the existing hosting view in-place (avoids full remount).
    private func refreshOverlayColor() {
        guard let hv = hostingView else { return }
        hv.rootView = GridOverlayView(metrics: metrics, gridColor: Color(gridColor))
    }

    /// Same in-place update as `refreshOverlayColor`, invoked after `metrics` changes (font
    /// family/size change) rather than after `gridColor` changes.
    private func refreshOverlayMetrics() {
        guard let hv = hostingView else { return }
        hv.rootView = GridOverlayView(metrics: metrics, gridColor: Color(gridColor))
    }
}

// MARK: - GridOverlayView

struct GridOverlayView: View {
    let metrics: GridMetrics
    let gridColor: Color

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let hSpacing = metrics.horizontalSpacing
                let vSpacing = metrics.verticalSpacing

                guard hSpacing > 0, vSpacing > 0 else { return }

                ctx.withCGContext { cgCtx in
                    let nsColor = NSColor(gridColor)
                    cgCtx.setStrokeColor(nsColor.cgColor)
                    cgCtx.setLineWidth(0.5)

                    // Horizontal rules aligned to text line bottoms: the editor insets its
                    // text by `topInset`, so the first rule sits under line 1 at
                    // topInset + lineHeight, then repeats every lineHeight.
                    var y: CGFloat = metrics.topInset + vSpacing
                    while y <= size.height {
                        cgCtx.move(to: CGPoint(x: 0, y: y))
                        cgCtx.addLine(to: CGPoint(x: size.width, y: y))
                        y += vSpacing
                    }

                    // Vertical rules: origin offset = textContainerInset (8) + linePadding (5)
                    // + 2pt aesthetic offset = 15pt; matches legacy originX = inset.x + linePadding + 2.
                    let originX: CGFloat = 15
                    var x: CGFloat = originX + hSpacing
                    while x <= size.width {
                        cgCtx.move(to: CGPoint(x: x, y: 0))
                        cgCtx.addLine(to: CGPoint(x: x, y: size.height))
                        x += hSpacing
                    }

                    cgCtx.strokePath()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }
}

#else
@MainActor
public final class EditorGridFeature: AppFeature {
    public init() {}
}
#endif

// MARK: - GridMetrics (pure logic, platform-free, testable)

/// Computes grid line spacing from font metrics. Testable without AppKit.
///
/// Legacy: column interval = line height (square cells).
/// Line height = fontSize x lineHeightMultiple (1.30 in CodeEditorView).
public struct GridMetrics: Sendable {
    /// Column spacing (horizontal gap between vertical grid lines).
    public let horizontalSpacing: CGFloat
    /// Row spacing (vertical gap between horizontal grid lines).
    public let verticalSpacing: CGFloat
    /// Vertical text inset (matches `CodeEditorView.textContainerInset.height`) so the first
    /// horizontal rule aligns to the bottom of the first line of text.
    public let topInset: CGFloat

    public init(horizontalSpacing: CGFloat, verticalSpacing: CGFloat, topInset: CGFloat = 10) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.topInset = topInset
    }

    /// Square cells: both axes use the line height so cells are visually square.
    /// lineHeightMultiple of 1.30 matches CodeEditorView defaultParagraphStyle.
    public init(fontSize: CGFloat = 13, square: Bool = true, topInset: CGFloat = 10) {
        let lineHeight = round(fontSize * 1.30)  // ~16.9pt for 13pt, matches NSParagraphStyle
        self.topInset = topInset
        if square {
            self.horizontalSpacing = lineHeight
            self.verticalSpacing = lineHeight
        } else {
            // Non-square: char width ~0.60x font size, line height for rows
            self.horizontalSpacing = round(fontSize * 0.60)
            self.verticalSpacing = lineHeight
        }
    }

    /// Default grid metrics (13pt, square cells).
    public init() {
        self.init(fontSize: 13, square: true)
    }
}
