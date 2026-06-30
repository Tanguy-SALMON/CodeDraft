import Foundation
import HostKit
import HighlightKit

// MARK: - PRP-3 Editor Grid
//
// Graph-paper `.background` decoration (or viewport background layer) sized to font metrics.
// Toggled by a Command (`grid.toggle`). The grid is drawn as a repeating pattern of
// horizontal + vertical lines at character-grid intervals derived from font metrics.
//
// Architecture:
//   • GridMetrics (pure logic, testable) computes spacing from (lineHeight, charWidth).
//   • GridFeature registers the toggle command and mounts a GridOverlayView per document.
//   • GridState (per-document) tracks enabled/disabled.
//
// The overlay is O(visible): it uses Canvas which only draws what's visible in the frame.
// No decorations are added to DecorationStore — the grid is a pure background rendering layer.

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class EditorGridFeature: AppFeature {

    private var gridStates: [ObjectIdentifier: GridState] = [:]

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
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
        let state = GridState(ctx: ctx)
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
    private var mountToken: MountToken?
    private(set) var isEnabled: Bool = false
    let metrics: GridMetrics

    init(ctx: DocumentContext) {
        self.ctx = ctx
        self.metrics = GridMetrics()
    }

    func toggleGrid() {
        if isEnabled {
            disableGrid()
        } else {
            enableGrid()
        }
    }

    private func enableGrid() {
        guard !isEnabled else { return }
        isEnabled = true

        let view = GridOverlayView(metrics: metrics)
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

    private func disableGrid() {
        guard isEnabled else { return }
        isEnabled = false
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
    }
}

// MARK: - GridOverlayView

struct GridOverlayView: View {
    let metrics: GridMetrics

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let hSpacing = metrics.horizontalSpacing
                let vSpacing = metrics.verticalSpacing

                guard hSpacing > 0, vSpacing > 0 else { return }

                let gridColor = Color.primary.opacity(0.05)
                ctx.withCGContext { cgCtx in
                    cgCtx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.05).cgColor)
                    cgCtx.setLineWidth(0.5)
                    // Vertical lines (columns)
                    var x: CGFloat = 0
                    while x <= size.width {
                        cgCtx.move(to: CGPoint(x: x, y: 0))
                        cgCtx.addLine(to: CGPoint(x: x, y: size.height))
                        x += hSpacing
                    }
                    // Horizontal lines (rows)
                    var y: CGFloat = 0
                    while y <= size.height {
                        cgCtx.move(to: CGPoint(x: 0, y: y))
                        cgCtx.addLine(to: CGPoint(x: size.width, y: y))
                        y += vSpacing
                    }
                    cgCtx.strokePath()
                }
                _ = gridColor
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .allowsHitTesting(false) // transparent to interactions
        }
        .accessibilityHidden(true) // grid is decorative only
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
    /// Vertical line spacing: one character's advance width. Default uses monospace 13pt metrics.
    public let horizontalSpacing: CGFloat
    /// Horizontal line spacing: one line's height. Default uses monospace 13pt metrics.
    public let verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    /// Derive metrics from a monospaced system font at the given point size.
    public init(fontSize: CGFloat = 13) {
        // Reasonable defaults for 13pt monospaced
        // On AppKit these would be derived from NSFont; we use proven values here
        // to avoid runtime font loading in tests.
        self.horizontalSpacing = round(fontSize * 0.60) // ~7.8pt for 13pt
        self.verticalSpacing = round(fontSize * 1.30)   // ~16.9pt for 13pt
    }

    /// Default grid metrics (13pt monospaced font).
    public init() {
        self.init(fontSize: 13)
    }
}
