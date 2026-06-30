import Foundation
import HostKit
import BufferKit
import HighlightKit

// MARK: - PRP-16 Minimap (P14)
//
// A read-only, scaled-down overview of the document mounted as `.overlay(anchor:"right")`.
// Click/drag on the minimap scrolls the main editor via the scroll seam on WindowSurfaces.
//
// Fixes applied (P14):
//   • Thumb tracks scrolling via surfaces.onScrollChange
//   • Drag-scroll calls surfaces.scrollToFraction (real editor scroll)
//   • Proportional line widths from per-line length data
//   • Eligibility gate: hidden for >20 MB or >200k lines
//   • Toggle state persisted to UserDefaults

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class MinimapFeature: AppFeature {

    private var controllers: [ObjectIdentifier: MinimapController] = [:]
    private var themeProvider: ThemeProvider?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        themeProvider = app.theme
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
        let ctrl = MinimapController(ctx: ctx, themeProvider: themeProvider)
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
    private let themeProvider: ThemeProvider?
    let model: MinimapModel
    private var mountToken: MountToken?
    private static let udKey = "minimap.isVisible"

    init(ctx: DocumentContext, themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.themeProvider = themeProvider
        self.model = MinimapModel()

        // Wire scroll-request callback: drag on minimap → scroll editor
        self.model.onScrollRequest = { [weak self] fraction in
            self?.ctx.surfaces.scrollToFraction?(fraction)
        }

        // Subscribe to scroll changes from viewport → update thumb
        ctx.surfaces.onScrollChange = { [weak self] fraction in
            self?.updateThumbFromScrollFraction(fraction)
        }

        // Observe text changes to update line count and line lengths
        Task { [weak self] in
            guard let self else { return }
            for await _ in ctx.changes.stream {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    Task { await self.reloadLineData() }
                }
            }
        }

        // Observe theme changes for accent color
        if let tp = themeProvider {
            updateAccentColor(tp.current)
            Task { [weak self] in
                guard let self else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in self?.updateAccentColor(theme) }
                }
            }
        }

        // Restore persisted state
        if UserDefaults.standard.bool(forKey: Self.udKey) {
            Task { @MainActor [weak self] in self?.show() }
        }

        Task { await self.reloadLineData() }
    }

    func toggle() {
        if mountToken == nil { show() } else { hide() }
    }

    func show() {
        guard mountToken == nil, model.isEligible else { return }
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

        UserDefaults.standard.set(true, forKey: Self.udKey)
    }

    func hide() {
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
        UserDefaults.standard.set(false, forKey: Self.udKey)
    }

    private func updateThumbFromScrollFraction(_ fraction: CGFloat) {
        guard model.totalLines > 0 else { return }
        // Estimate visible line count as ~5% of total (rough heuristic without line height)
        let visibleLines = max(10, model.totalLines / 20)
        let startLine = Int(fraction * CGFloat(max(0, model.totalLines - visibleLines)))
        model.visibleStartLine = max(0, startLine)
        model.visibleEndLine = min(model.totalLines, startLine + visibleLines)
        model.scrollFraction = fraction
    }

    private func updateAccentColor(_ theme: Theme) {
        if let accent = theme.accent {
            model.accentColor = Color(red: accent.r, green: accent.g, blue: accent.b).opacity(0.7)
        } else {
            model.accentColor = .secondary
        }
    }

    private func reloadLineData() async {
        let lineCount = await ctx.buffer.lineCount
        let byteLen = await ctx.buffer.byteLength

        let maxBytes = 20 * 1024 * 1024  // 20 MB
        let maxLines = 200_000
        let eligible = byteLen <= maxBytes && lineCount <= maxLines

        await MainActor.run { [weak self] in
            guard let self else { return }
            self.model.totalLines = lineCount
            self.model.isEligible = eligible
            if !eligible && self.mountToken != nil {
                self.hide()
            }
        }

        guard eligible, byteLen > 0 else { return }

        if let text = try? await ctx.buffer.readString(byteRange: 0..<byteLen) {
            let lines = text.components(separatedBy: "\n")
            let maxLen = CGFloat(lines.map(\.count).max() ?? 1)
            let normalized = lines.map { CGFloat($0.count) / max(1, maxLen) }
            await MainActor.run { [weak self] in
                self?.model.lineLengths = normalized
            }
        }
    }
}

// MARK: - MinimapModel

@MainActor
final class MinimapModel: ObservableObject {
    static let width: CGFloat = 80
    static let scaleFactor: CGFloat = 0.12

    @Published var totalLines: Int = 0
    @Published var visibleStartLine: Int = 0
    @Published var visibleEndLine: Int = 0
    @Published var scrollFraction: CGFloat = 0.0
    @Published var lineLengths: [CGFloat] = []
    @Published var accentColor: Color = .secondary
    @Published var isEligible: Bool = true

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
                MinimapLinesBackground(
                    totalLines: model.totalLines,
                    height: geo.size.height,
                    lineLengths: model.lineLengths,
                    accentColor: model.accentColor
                )

                let thumb = model.thumbRect(in: geo.size.height)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(model.accentColor.opacity(0.2))
                    .stroke(model.accentColor.opacity(0.4), lineWidth: 0.5)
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

/// O(visible) line representation — renders proportional-width ticks per line.
private struct MinimapLinesBackground: View {
    let totalLines: Int
    let height: CGFloat
    let lineLengths: [CGFloat]
    let accentColor: Color

    var body: some View {
        Canvas { ctx, size in
            guard totalLines > 0 else { return }
            let lineH = size.height / CGFloat(totalLines)
            let tickH = max(0.5, min(1.5, lineH))
            let count = min(totalLines, Int(size.height / max(tickH, 0.5)))

            for i in 0..<count {
                let y = CGFloat(i) * (size.height / CGFloat(count))
                let widthFraction: CGFloat = i < lineLengths.count ? lineLengths[i] : 0.6
                let lineW = max(2, (size.width - 8) * widthFraction)
                let path = Path(CGRect(x: 4, y: y, width: lineW, height: tickH))
                ctx.fill(path, with: .color(accentColor.opacity(0.5)))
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
