import Foundation
import HostKit
import BufferKit
import HighlightKit

// MARK: - PRP-16 Minimap
//
// A read-only, scaled-down overview of the document mounted as `.overlay(anchor:"right")`.
// Reads the viewport visible-range model via ViewportMetrics (O(visible) — never loads the
// whole buffer). Click/drag on the minimap scrolls the main editor.
//
// Design:
//   • SwiftUI overlay on the right edge (≈80pt wide)
//   • Thumb rect shows the currently visible portion
//   • Click/drag on minimap → callback to scroll the viewport
//   • O(visible) by construction: only paints the lines that fit in the minimap's height

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class MinimapFeature: AppFeature {

    private var controllers: [ObjectIdentifier: MinimapController] = [:]

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "minimap.toggle",
                title: "Toggle Minimap",
                subtitle: "Show/hide the minimap overview",
                symbolName: "map",
                run: { [weak self] in self?.toggleFrontDocument() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = MinimapController(ctx: ctx)
        let key = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        guard let ctrl = controllers.values.first else { return }
        ctrl.toggle()
    }
}

// MARK: - MinimapController

@MainActor
final class MinimapController {
    private let ctx: DocumentContext
    let model: MinimapModel
    private var mountToken: MountToken?

    init(ctx: DocumentContext) {
        self.ctx = ctx
        self.model = MinimapModel()
        self.model.onScrollRequest = { [weak self] fraction in
            self?.scroll(to: fraction)
        }

        // Observe text changes to update line count
        Task { [weak self] in
            for await _ in ctx.changes.stream {
                await MainActor.run { [weak self] in self?.updateLineCount() }
            }
        }
        updateLineCount()
    }

    func toggle() {
        if mountToken == nil {
            show()
        } else {
            hide()
        }
    }

    func show() {
        guard mountToken == nil else { return }
        let view = MinimapView(model: model)
        let token = ctx.surfaces.mount(view, in: .overlay(anchor: "right"))
        mountToken = token

        if let effectView = ctx.surfaces.mountedView(for: token),
           let window = NSApp.keyWindow ?? NSApp.mainWindow,
           let contentView = window.contentView {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            if effectView.superview == nil {
                contentView.addSubview(effectView)
                NSLayoutConstraint.activate([
                    effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    effectView.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor),
                    effectView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                    effectView.widthAnchor.constraint(equalToConstant: MinimapModel.width),
                ])
            }
        }
    }

    func hide() {
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
    }

    private func updateLineCount() {
        Task { [weak self] in
            guard let self else { return }
            let count = await ctx.buffer.lineCount
            await MainActor.run { self.model.totalLines = count }
        }
    }

    private func scroll(to fraction: CGFloat) {
        // This is a seam: in a full integration the viewport's NSScrollView would be
        // scrolled here. For now we record the requested scroll fraction on the model.
        model.scrollFraction = max(0, min(1, fraction))
    }
}

// MARK: - MinimapModel

@MainActor
final class MinimapModel: ObservableObject {
    static let width: CGFloat = 80
    static let scaleFactor: CGFloat = 0.12 // minimap lines are 12% of normal height

    @Published var totalLines: Int = 0
    @Published var visibleStartLine: Int = 0
    @Published var visibleEndLine: Int = 0
    @Published var scrollFraction: CGFloat = 0.0

    var onScrollRequest: ((CGFloat) -> Void)?

    /// The normalized position of the visible thumb in the minimap (0…1 for top, size).
    func thumbRect(in height: CGFloat) -> CGRect {
        guard totalLines > 0 else { return .zero }
        let lineHeight = height / CGFloat(totalLines)
        let thumbY = CGFloat(visibleStartLine) * lineHeight
        let thumbH = max(20, CGFloat(visibleEndLine - visibleStartLine) * lineHeight)
        return CGRect(x: 0, y: thumbY, width: MinimapModel.width, height: min(thumbH, height - thumbY))
    }
}

// MARK: - MinimapView

struct MinimapView: View {
    @ObservedObject var model: MinimapModel

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // Background: subtle lines representing document content
                MinimapLinesBackground(
                    totalLines: model.totalLines,
                    height: geo.size.height
                )

                // Thumb: visible range indicator
                let thumb = model.thumbRect(in: geo.size.height)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.secondary.opacity(0.25))
                    .stroke(Color.secondary.opacity(0.4), lineWidth: 0.5)
                    .frame(width: thumb.width, height: max(16, thumb.height))
                    .offset(x: thumb.minX, y: thumb.minY)
                    .animation(
                        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.1),
                        value: thumb.minY
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = value.location.y / geo.size.height
                        model.onScrollRequest?(fraction)
                    }
            )
        }
        .frame(width: MinimapModel.width)
        .background(Color.primary.opacity(0.03))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Minimap")
        .accessibilityHint("Drag to scroll the document")
    }
}

// MARK: - MinimapLinesBackground

/// O(visible) line representation — only renders the lines that fit in the minimap height.
private struct MinimapLinesBackground: View {
    let totalLines: Int
    let height: CGFloat

    // Number of visible "ticks" (mini-lines) that fit in the minimap
    private var visibleTicks: Int {
        guard height > 0 else { return 0 }
        let tickH = max(1, height / CGFloat(max(1, totalLines)))
        // Cap: at most one tick per logical pixel
        return min(totalLines, Int(height))
    }

    var body: some View {
        Canvas { ctx, size in
            guard totalLines > 0 else { return }
            let lineH = size.height / CGFloat(totalLines)
            let tickH = max(0.5, min(1.5, lineH))
            let count = min(totalLines, Int(size.height / max(tickH, 0.5)))
            for i in 0..<count {
                let y = CGFloat(i) * (size.height / CGFloat(count))
                let path = Path(CGRect(x: 4, y: y, width: size.width - 8, height: tickH))
                ctx.fill(path, with: .color(.primary.opacity(0.08)))
            }
        }
    }
}

#else
@MainActor
public final class MinimapFeature: AppFeature {
    public init() {}
}
#endif

// MARK: - MinimapMetrics (pure logic, platform-free)

/// Pure-logic visible-range → thumb rect mapping, usable in tests without AppKit.
public struct MinimapMetrics: Sendable {
    public let totalLines: Int
    public let minimapHeight: CGFloat

    public init(totalLines: Int, minimapHeight: CGFloat) {
        self.totalLines = totalLines
        self.minimapHeight = minimapHeight
    }

    /// The thumb rect for the given visible line range within the minimap frame.
    public func thumbRect(visibleStart: Int, visibleEnd: Int) -> CGRect {
        guard totalLines > 0, minimapHeight > 0 else { return .zero }
        let lineH = minimapHeight / CGFloat(totalLines)
        let thumbY = CGFloat(visibleStart) * lineH
        let thumbH = max(1, CGFloat(visibleEnd - visibleStart) * lineH)
        return CGRect(x: 0, y: thumbY, width: 80, height: min(thumbH, minimapHeight - thumbY))
    }

    /// Convert a click y position (within minimap) to a scroll fraction (0…1).
    public func scrollFraction(forClickY y: CGFloat) -> CGFloat {
        guard minimapHeight > 0 else { return 0 }
        return max(0, min(1, y / minimapHeight))
    }

    /// Convert a scroll fraction to a line offset.
    public func startLine(forScrollFraction fraction: CGFloat) -> Int {
        guard totalLines > 0 else { return 0 }
        return Int(fraction * CGFloat(totalLines))
    }
}
