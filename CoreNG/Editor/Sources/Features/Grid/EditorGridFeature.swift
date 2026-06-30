import Foundation
import HostKit
import HighlightKit

// MARK: - PRP-3 Editor Grid (P15)
//
// Graph-paper `.background` decoration sized to font metrics.
// Toggled by a Command (`grid.toggle`).
//
// Fixes applied (P15):
//   • Square cells: both axes use line height (not charWidth×lineHeight mismatch)
//   • Theme-aware color: faint tint of the theme accent (not hardcoded labelColor)
//   • Font size from the surfaces.currentFontSize seam (not a 13pt literal)
//   • Toggle state persisted to UserDefaults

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
                        self?.gridStates.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        guard let state = gridStates.values.first else { return }
        state.toggleGrid()
    }
}

// MARK: - GridState

@MainActor
final class GridState {
    private let ctx: DocumentContext
    private let themeProvider: ThemeProvider?
    private var mountToken: MountToken?
    private(set) var isEnabled: Bool = false
    private var metrics: GridMetrics
    private var gridColor: Color = Color.primary.opacity(0.045)
    private static let udKey = "grid.isVisible"

    init(ctx: DocumentContext, themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.themeProvider = themeProvider
        let fontSize = ctx.surfaces.currentFontSize?() ?? 13
        self.metrics = GridMetrics(fontSize: fontSize, square: true)

        // Apply current theme color
        if let tp = themeProvider {
            updateColor(from: tp.current)
            Task { [weak self] in
                guard let self else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in self?.updateColor(from: theme) }
                }
            }
        }

        // Restore persisted state
        if UserDefaults.standard.bool(forKey: Self.udKey) {
            Task { @MainActor [weak self] in self?.enableGrid() }
        }
    }

    private func updateColor(from theme: Theme) {
        if let accent = theme.accent {
            gridColor = Color(red: accent.r, green: accent.g, blue: accent.b).opacity(0.06)
        } else {
            gridColor = Color.primary.opacity(0.045)
        }
        if isEnabled { remountOverlay() }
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
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
    }

    private func mountOverlay() {
        let view = GridOverlayView(metrics: metrics, gridColor: gridColor)
        let token = ctx.surfaces.mount(view, in: .overlay(anchor: "background"))
        mountToken = token

        if let effectView = ctx.surfaces.mountedView(for: token),
           let window = NSApp.keyWindow ?? NSApp.mainWindow,
           let contentView = window.contentView {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            if effectView.superview == nil {
                contentView.addSubview(effectView, positioned: .below, relativeTo: contentView.subviews.first)
                NSLayoutConstraint.activate([
                    effectView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    effectView.topAnchor.constraint(equalTo: contentView.topAnchor),
                    effectView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                ])
            }
        }
    }

    private func remountOverlay() {
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
        mountOverlay()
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
                    cgCtx.setStrokeColor(NSColor(gridColor).cgColor)
                    cgCtx.setLineWidth(0.5)
                    var x: CGFloat = 0
                    while x <= size.width {
                        cgCtx.move(to: CGPoint(x: x, y: 0))
                        cgCtx.addLine(to: CGPoint(x: x, y: size.height))
                        x += hSpacing
                    }
                    var y: CGFloat = 0
                    while y <= size.height {
                        cgCtx.move(to: CGPoint(x: 0, y: y))
                        cgCtx.addLine(to: CGPoint(x: size.width, y: y))
                        y += vSpacing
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
public struct GridMetrics: Sendable {
    /// Column spacing (horizontal gap between vertical grid lines).
    public let horizontalSpacing: CGFloat
    /// Row spacing (vertical gap between horizontal grid lines).
    public let verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    /// Square cells: both axes use the line height so cells are visually square.
    public init(fontSize: CGFloat = 13, square: Bool = true) {
        let lineHeight = round(fontSize * 1.30)  // ~16.9pt for 13pt
        if square {
            self.horizontalSpacing = lineHeight
            self.verticalSpacing = lineHeight
        } else {
            self.horizontalSpacing = round(fontSize * 0.60)
            self.verticalSpacing = lineHeight
        }
    }

    /// Default grid metrics (13pt, square cells).
    public init() {
        self.init(fontSize: 13, square: true)
    }
}
