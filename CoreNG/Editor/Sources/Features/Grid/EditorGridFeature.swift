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
//   * Update triggers: theme change updates color; font (family/size) change re-syncs
//     spacing via the "CodeDraft.editorFontChanged" notification; document scroll
//     translates the grid 1:1 with the text via the clip view's boundsDidChange seam.

#if canImport(AppKit)
import AppKit
import Observation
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

// MARK: - GridModel (observable render inputs)

/// Live render inputs for the SwiftUI overlay. Held by reference so `GridState` can mutate a
/// single property (color, spacing, or scroll offset) and have SwiftUI redraw just the `Canvas`
/// in place — no `NSHostingView.rootView` replacement churn on every scroll tick.
@MainActor
@Observable
final class GridModel {
    var metrics: GridMetrics
    var gridColor: Color
    /// Live clip-view origin (document coordinates). `.y` grows as the reader scrolls down; the
    /// overlay subtracts it so grid rules translate 1:1 with the text instead of floating.
    var scrollOffset: CGPoint

    init(metrics: GridMetrics, gridColor: Color, scrollOffset: CGPoint = .zero) {
        self.metrics = metrics
        self.gridColor = gridColor
        self.scrollOffset = scrollOffset
    }
}

// MARK: - GridState

@MainActor
final class GridState {
    private let ctx: DocumentContext

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }
    private let themeProvider: ThemeProvider?
    private let model: GridModel
    private var hostingView: NSHostingView<GridOverlayView>?
    private(set) var isEnabled: Bool = false

    // Legacy DefaultKey raw value: "showsEditorGrid"
    private static let udKey = "showsEditorGrid"

    private var fontChangeObserver: NSObjectProtocol?
    private var scrollObserver: NSObjectProtocol?
    private weak var scrollClipView: NSClipView?

    init(ctx: DocumentContext, themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.themeProvider = themeProvider
        self.model = GridModel(
            metrics: GridState.liveMetrics(ctx: ctx),
            gridColor: Color(GridState.computeGridColor(theme: themeProvider?.current))
        )

        // Subscribe to theme changes to update grid color live
        if let tp = themeProvider {
            Task { [weak self] in
                guard let self else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.model.gridColor = Color(GridState.computeGridColor(theme: theme))
                    }
                }
            }
        }

        // Re-sync grid spacing whenever the editor font (family OR size) changes — ⌘+/⌘-,
        // ⌘-scroll zoom, the font picker, or the Settings font-family menu all post this.
        // Without this the grid keeps stale spacing from whichever font was live at
        // document-open time. Features (this target) sits BELOW AppShell in the dependency
        // graph, so it can't import AppShell to reference `Notification.Name.editorFontChanged`
        // directly — match by the same raw name instead (defined in AppShell/
        // SettingsWindowController.swift; keep both in sync if it's ever renamed).
        fontChangeObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("CodeDraft.editorFontChanged"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.metrics = GridState.liveMetrics(ctx: self.ctx)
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
        if let obs = scrollObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Real (not guessed) grid metrics from the live surfaces seam, falling back to a
    /// font-metric-derived line height when no NSTextView-backed metrics are available yet
    /// (e.g. the huge-file viewport tier, or before the surface mounts). The fallback matches
    /// the rich tier's real formula (`NSLayoutManager.defaultLineHeight(for:) * 1.3`) using a
    /// representative monospaced font at the live point size — a genuine metric read, not the
    /// old `round(fontSize * 1.30)` guess that only coincidentally matched one font family.
    private static func liveMetrics(ctx: DocumentContext) -> GridMetrics {
        if let real = ctx.surfaces.currentLineMetrics?() {
            return GridMetrics(
                horizontalSpacing: real.lineHeight,
                verticalSpacing: real.lineHeight,
                topInset: real.topInset
            )
        }
        let fontSize = ctx.surfaces.currentFontSize?() ?? 13
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font) * 1.3
        return GridMetrics(horizontalSpacing: lineHeight, verticalSpacing: lineHeight)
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

        let overlayView = GridOverlayView(model: model)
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

        subscribeScroll(in: container)
    }

    private func removeOverlay() {
        unsubscribeScroll()
        hostingView?.removeFromSuperview()
        hostingView = nil
    }

    // MARK: Scroll tracking

    /// Attach the grid to the document's scroll: find the editor's scroll view under the overlay
    /// container, seed the model with its current clip origin, and redraw on every scroll.
    private func subscribeScroll(in container: NSView) {
        guard let sv = GridState.findEditorScrollView(in: container) else {
            // No scrollable editor surface found — leave the grid static (offset stays .zero),
            // matching the pre-scroll-tracking behavior rather than crashing.
            model.scrollOffset = .zero
            return
        }
        let clip = sv.contentView
        clip.postsBoundsChangedNotifications = true
        scrollClipView = clip
        // Seed so the very first frame is already aligned to wherever the doc is scrolled.
        model.scrollOffset = clip.bounds.origin
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let clip = self.scrollClipView else { return }
                self.model.scrollOffset = clip.bounds.origin
            }
        }
    }

    private func unsubscribeScroll() {
        if let obs = scrollObserver {
            NotificationCenter.default.removeObserver(obs)
            scrollObserver = nil
        }
        scrollClipView = nil
        // Reset so a later remount without a scroll view starts from a clean origin.
        model.scrollOffset = .zero
    }

    /// Locate the main editor scroll view in the overlay container's subtree. Prefers a
    /// text-backed scroll view (the rich tier's `NSTextView`); otherwise falls back to the
    /// largest scroll view by area (the viewport tier, and a guard against sidebar/inspector
    /// scroll views which are narrower than the editor).
    private static func findEditorScrollView(in root: NSView) -> NSScrollView? {
        var best: NSScrollView?
        var bestArea: CGFloat = -1
        var lockedToText = false
        func walk(_ v: NSView) {
            if let sv = v as? NSScrollView {
                if sv.documentView is NSTextView {
                    if !lockedToText { best = sv; lockedToText = true }
                } else if !lockedToText {
                    let area = sv.bounds.width * sv.bounds.height
                    if area > bestArea { best = sv; bestArea = area }
                }
            }
            for sub in v.subviews { walk(sub) }
        }
        walk(root)
        return best
    }
}

// MARK: - GridOverlayView

struct GridOverlayView: View {
    let model: GridModel

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let metrics = model.metrics
                let scroll = model.scrollOffset
                let hSpacing = metrics.horizontalSpacing
                let vSpacing = metrics.verticalSpacing

                guard hSpacing > 0, vSpacing > 0 else { return }

                ctx.withCGContext { cgCtx in
                    let nsColor = NSColor(model.gridColor)
                    cgCtx.setStrokeColor(nsColor.cgColor)
                    cgCtx.setLineWidth(0.5)

                    // Horizontal rules — rigidly attached to the scrolling document: a rule's
                    // screen-y is its anchor (topInset + n·vSpacing, from the bottom of each
                    // text line) minus the live vertical scroll offset, so the grid translates
                    // 1:1 with the text instead of floating. When unscrolled (scroll.y == 0)
                    // this reduces exactly to the original `topInset + vSpacing` first rule.
                    var y: CGFloat = metrics.topInset + vSpacing - scroll.y
                    if y < 0 {
                        // Jump forward whole periods (cheap for large scroll) to the first
                        // rule at or below the top edge — preserves the anchor lattice phase.
                        let steps = floor(-y / vSpacing) + 1
                        y += steps * vSpacing
                    }
                    while y <= size.height {
                        cgCtx.move(to: CGPoint(x: 0, y: y))
                        cgCtx.addLine(to: CGPoint(x: size.width, y: y))
                        y += vSpacing
                    }

                    // Vertical rules: origin offset = textContainerInset (8) + linePadding (5)
                    // + 2pt aesthetic offset = 15pt; matches legacy originX = inset.x +
                    // linePadding + 2. Same rigid attachment on the horizontal axis — tracks
                    // horizontal (⌘-scroll / long-line) scroll; stays at 0 for wrapped text.
                    let originX: CGFloat = 15
                    var x: CGFloat = originX + hSpacing - scroll.x
                    if x < 0 {
                        let steps = floor(-x / hSpacing) + 1
                        x += steps * hSpacing
                    }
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
