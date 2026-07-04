import Foundation
import HostKit
import BufferKit
import HighlightKit

// MARK: - PRP-16 Minimap (P14)
//
// Full faithful port of MinimapView.swift from the legacy app.
//
// Architecture:
//   - MinimapFeature    -- AppFeature, registers commands, wires per-document controllers
//   - MinimapController -- owns the model, wires scroll seam, rebuilds line data on text change
//   - MinimapModel      -- @MainActor ObservableObject driving the AppKit/SwiftUI view
//   - MinimapNSView     -- NSView subclass: block rendering, viewport overlay, click/drag, hover
//   - MinimapHostView   -- thin SwiftUI wrapper mounting MinimapNSView via NSViewRepresentable
//
// Key behaviours (matching legacy MinimapView.swift):
//   - Proportional line blocks: indent offset + non-WS width, normalised against widest line
//   - rowHeight = clamp(1..4 pt, mapHeight / lineCount)
//   - Eligibility gate: >20 MB or >200 k lines -> hidden
//   - Viewport indicator: scrollFraction-based Y + visibleFraction-based H
//     Fill: accent at 12%; border: accent at 20%; 1 pt stroke
//   - Click/drag on minimap -> scrollToFraction (immediate)
//   - Hover band: accent at 8% opacity over the hovered row
//   - Background: theme background blended ~6% toward opposite luminance
//   - Live updates: on every text change (debounced 150 ms) + every scroll tick
//   - Overlay mount: NSHostingView pinned to trailing edge of content view, 80 pt wide

#if canImport(AppKit)
import AppKit
import SwiftUI
import Combine

// MARK: - MinimapFeature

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
        let ctrl = MinimapController(ctx: ctx, info: info, themeProvider: themeProvider)
        let key  = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        _ = self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        // Toggle the minimap for the *key* window's document, falling back to any controller
        // (e.g. when the command fires with no key window). Matches the legacy per-window toggle.
        let key = NSApp.keyWindow
        let ctrl = controllers.values.first(where: { $0.window === key }) ?? controllers.values.first
        ctrl?.toggle()
    }
}

// MARK: - MinimapController

@MainActor
final class MinimapController {
    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo
    private let themeProvider: ThemeProvider?
    let model: MinimapModel
    private var isVisible: Bool = false

    private var hostingView: NSHostingView<MinimapHostView>?

    private static let udKey = "minimap.isVisible"

    private var rebuildTask: Task<Void, Never>?
    private var markerTask: Task<Void, Never>?

    /// Above this many matches the minimap draws no markers (they'd tile the whole strip).
    private static let markerCap = 500

    init(ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo, themeProvider: ThemeProvider?) {
        self.ctx           = ctx
        self.info          = info
        self.themeProvider = themeProvider
        self.model         = MinimapModel()

        self.model.onScrollRequest = { [weak self] fraction in
            self?.ctx.surfaces.scrollToFraction?(fraction)
        }

        // Live scroll: track both thumb position and thumb height (visible fraction of the doc).
        ctx.surfaces.onScrollChange = { [weak self] scroll, visible in
            self?.model.scrollFraction = scroll
            self?.model.visibleFraction = visible
        }

        // Find-match markers (P11): the find bar publishes byte ranges; convert to 0-based line
        // indices (buffer actor hop) and draw them as strips. Skip beyond the cap — a 200k-match
        // search would drown both the conversion and the map itself.
        ctx.surfaces.setSearchMarkers = { [weak self] ranges, current in
            self?.updateSearchMarkers(ranges, current: current)
        }
        ctx.surfaces.clearSearchMarkers = { [weak self] in
            self?.markerTask?.cancel()
            self?.model.searchMarkerLines = []
            self?.model.currentMarkerLine = nil
        }

        Task { [weak self] in
            guard let self else { return }
            for await _ in ctx.changes.stream {
                await MainActor.run { [weak self] in self?.scheduleRebuild() }
            }
        }

        if let tp = themeProvider {
            applyTheme(tp.current)
            Task { [weak self] in
                guard let self else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in self?.applyTheme(theme) }
                }
            }
        }

        // isVisible tracks the *user preference*; actual mounting is gated on eligibility by
        // applyVisibility(). The first reloadLineData() decides eligibility and mounts if the
        // document is text (non-binary) — so a binary/hex file never shows a dead strip.
        isVisible = UserDefaults.standard.bool(forKey: Self.udKey)

        scheduleRebuild()
    }

    /// The document window this controller belongs to (via its per-window trailing slot).
    var window: NSWindow? { ctx.surfaces.editorTrailingContainer?()?.window }

    func toggle() { if isVisible { hide() } else { show() } }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        UserDefaults.standard.set(true, forKey: Self.udKey)
        applyVisibility()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        UserDefaults.standard.set(false, forKey: Self.udKey)
        applyVisibility()
    }

    /// Mount iff the user wants the minimap AND the document is eligible (text, non-binary, within
    /// size limits). Eligibility changes route through here so they never clobber the persisted
    /// preference — opening a binary file hides the strip without turning the feature off globally.
    ///
    /// Legacy parity: while the minimap is shown it *is* the scroll indicator, so the editor's own
    /// scrollbar hides (`MinimapView.updateVisibility()`); hiding the minimap restores it.
    private func applyVisibility() {
        let showing = isVisible && model.isEligible
        if showing {
            mountOverlay()
            pullViewportMetrics()
        } else {
            unmountOverlay()
        }
        ctx.surfaces.setScrollerVisible?(!showing)
    }

    // MARK: - Mount / Unmount

    /// Dock the minimap into the editor's trailing slot so it sits *beside* the text (narrowing
    /// it) rather than floating over the rightmost columns. The slot collapses to zero width when
    /// the hosting view is removed, so the editor reclaims the space on hide.
    private func mountOverlay() {
        guard let slot = ctx.surfaces.editorTrailingContainer?() else { return }
        guard hostingView == nil else { return }

        let hv = NSHostingView(rootView: MinimapHostView(model: model))
        hv.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(hv)
        NSLayoutConstraint.activate([
            hv.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            hv.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            hv.topAnchor.constraint(equalTo: slot.topAnchor),
            hv.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            hv.widthAnchor.constraint(equalToConstant: MinimapModel.width),
        ])
        hostingView = hv
    }

    private func unmountOverlay() {
        hostingView?.removeFromSuperview()
        hostingView = nil
    }

    /// Size the thumb correctly at mount time, before the user has scrolled once.
    private func pullViewportMetrics() {
        guard let m = ctx.surfaces.editorViewportMetrics?() else { return }
        model.scrollFraction  = m.scroll
        model.visibleFraction = m.visible
    }

    // MARK: - Find-Match Markers (P11)

    /// Convert match byte offsets → 0-based line indices on the buffer actor, then publish.
    /// `current` is the index into `ranges` of the emphasised match (nil = none).
    private func updateSearchMarkers(_ ranges: [Range<Int>], current: Int?) {
        markerTask?.cancel()
        guard !ranges.isEmpty, ranges.count <= Self.markerCap else {
            model.searchMarkerLines = []
            model.currentMarkerLine = nil
            return
        }
        markerTask = Task { [weak self] in
            guard let self else { return }
            var lines: [Int] = []
            lines.reserveCapacity(ranges.count)
            for r in ranges {
                if Task.isCancelled { return }
                let lc = await ctx.buffer.lineColumn(atByteOffset: r.lowerBound)
                lines.append(lc.line - 1)   // LineColumn.line is 1-based
            }
            let currentLine: Int? = current.flatMap { $0 < lines.count ? lines[$0] : nil }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.model.searchMarkerLines = lines
                self.model.currentMarkerLine = currentLine
            }
        }
    }

    // MARK: - Debounced Rebuild

    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            await self?.reloadLineData()
        }
    }

    // MARK: - Line Data

    private func reloadLineData() async {
        let lineCount = await ctx.buffer.lineCount
        let byteLen   = await ctx.buffer.byteLength

        let maxBytes: Int = 20 * 1_024 * 1_024
        let maxLines: Int = 200_000

        // Binary / empty gate (legacy MinimapView gates C2/C3/C6): a file shown as hex is not a
        // meaningful text overview, so hide the minimap for binary or whitespace-only content.
        let headLen = min(byteLen, 65_536)
        let head = (try? await ctx.buffer.read(byteRange: 0..<headLen)) ?? []
        let binaryOrEmpty = Self.looksBinaryOrEmpty(head)

        let eligible = byteLen > 0 && byteLen <= maxBytes && lineCount <= maxLines && !binaryOrEmpty

        await MainActor.run { [weak self] in
            guard let self else { return }
            self.model.totalLines = lineCount
            self.model.isEligible = eligible
            // Mount/unmount to match eligibility without touching the persisted preference.
            self.applyVisibility()
        }

        guard eligible, byteLen > 0 else {
            await MainActor.run { [weak self] in
                self?.model.lineLengths  = []
                self?.model.indentRatios = []
                self?.model.outlineItems = []
            }
            return
        }

        guard let text = try? await ctx.buffer.readString(byteRange: 0..<byteLen) else { return }

        let lines = text.components(separatedBy: .newlines)

        // Outline labels (headings / MARK comments / function+class declarations) — language
        // resolved from the document's URL, same lookup the editor uses for syntax highlighting.
        let docURL = info().url
        let languageName = docURL.flatMap { Language.forFileName($0.lastPathComponent)?.name }
        let outline = MinimapOutlineDetector.items(in: lines, languageName: languageName)

        let maxNonWs = CGFloat(lines.map { line in
            line.filter { !$0.isWhitespace }.count
        }.max() ?? 1)

        var lengths = [CGFloat]()
        var indents = [CGFloat]()
        lengths.reserveCapacity(lines.count)
        indents.reserveCapacity(lines.count)

        for line in lines {
            let nonWsCount = CGFloat(line.filter { !$0.isWhitespace }.count)
            var wsPrefix   = 0
            for ch in line { if ch.isWhitespace { wsPrefix += 1 } else { break } }

            let widthRatio: CGFloat = maxNonWs > 0 ? nonWsCount / maxNonWs : 0
            let indentRatio = maxNonWs > 0 ? CGFloat(wsPrefix) / (maxNonWs + 1) : 0

            lengths.append(widthRatio)
            indents.append(indentRatio)
        }

        await MainActor.run { [weak self] in
            guard let self else { return }
            self.model.lineLengths   = lengths
            self.model.indentRatios  = indents
            self.model.outlineItems  = outline
            // Re-size the thumb now that document height reflects the new content.
            if self.isVisible { self.pullViewportMetrics() }
        }
    }

    /// True for binary or whitespace-only content — mirrors `EncodingDetector.binaryScore`
    /// (NUL / >5 % control bytes) plus the legacy empty-document gate. Such files open in hex /
    /// scan view where a text overview is meaningless, so the minimap stays hidden (legacy parity).
    private static func looksBinaryOrEmpty(_ bytes: [UInt8]) -> Bool {
        guard !bytes.isEmpty else { return true }
        var control = 0
        var nonWhitespace = 0
        for b in bytes {
            if b == 0x00 || b < 0x09 || (b > 0x0D && b < 0x20 && b != 0x1B) { control += 1 }
            if b != 0x20 && b != 0x09 && b != 0x0A && b != 0x0D { nonWhitespace += 1 }
        }
        if Double(control) / Double(bytes.count) > 0.05 { return true }  // binary
        return nonWhitespace == 0                                        // whitespace-only
    }

    // MARK: - Theme

    private func applyTheme(_ theme: Theme) {
        if let accent = theme.accent {
            model.accentR = accent.r; model.accentG = accent.g; model.accentB = accent.b
        } else {
            model.accentR = 0.4; model.accentG = 0.7; model.accentB = 1.0
        }
        if let bg = theme.background {
            let isDark = (bg.r + bg.g + bg.b) / 3 < 0.5
            let target: Double = isDark ? 1.0 : 0.0
            let f = 0.06
            model.bgR = bg.r + (target - bg.r) * f
            model.bgG = bg.g + (target - bg.g) * f
            model.bgB = bg.b + (target - bg.b) * f
        } else {
            // `Theme.defaultLight`/`.defaultDark` (used for the plain System/Light/Dark
            // appearance modes, as opposed to the 12 curated always-dark ThemeStore variants)
            // don't set an explicit `background` — same as `EditorWindowController
            // .applyThemeBackground`'s fallback, resolve the real system color instead of a
            // hardcoded dark gray, or the minimap stayed dark even in Light appearance.
            //
            // `.usingColorSpace(_:)` on a dynamic system color resolves against whatever
            // "current drawing appearance" happens to be active — with no view/window drawing
            // in progress here (this runs from a theme-change callback, not a draw pass), that
            // context is ambiguous and resolved to the wrong appearance (confirmed live
            // 2026-07-04: fixed Light, broke Dark). Force it against the app's actual current
            // appearance instead of leaving it to chance.
            var sys: NSColor?
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                sys = NSColor.textBackgroundColor.usingColorSpace(.deviceRGB)
            }
            model.bgR = Double(sys?.redComponent ?? 0.12)
            model.bgG = Double(sys?.greenComponent ?? 0.12)
            model.bgB = Double(sys?.blueComponent ?? 0.14)
        }
    }
}

// MARK: - MinimapModel

@MainActor
final class MinimapModel: ObservableObject {
    static let width: CGFloat = 80

    @Published var totalLines: Int = 0
    @Published var scrollFraction: CGFloat = 0.0
    @Published var visibleFraction: CGFloat = 0.2
    @Published var lineLengths: [CGFloat] = []
    @Published var indentRatios: [CGFloat] = []
    @Published var outlineItems: [MinimapOutlineItem] = []
    // Find-match marker strips (0-based line indices) + the emphasised current-match line.
    @Published var searchMarkerLines: [Int] = []
    @Published var currentMarkerLine: Int?

    @Published var accentR: Double = 0.4
    @Published var accentG: Double = 0.7
    @Published var accentB: Double = 1.0
    @Published var bgR: Double = 0.12
    @Published var bgG: Double = 0.12
    @Published var bgB: Double = 0.14

    @Published var isEligible: Bool = true

    var onScrollRequest: ((CGFloat) -> Void)?

    var accentNSColor: NSColor {
        NSColor(red: accentR, green: accentG, blue: accentB, alpha: 1)
    }
    var bgNSColor: NSColor {
        NSColor(red: bgR, green: bgG, blue: bgB, alpha: 1)
    }
}

// MARK: - MinimapHostView

struct MinimapHostView: View {
    @ObservedObject var model: MinimapModel

    var body: some View {
        MinimapRepresentable(model: model)
            .frame(width: MinimapModel.width)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Minimap")
            .accessibilityHint("Drag to scroll the document")
    }
}

// MARK: - MinimapRepresentable

struct MinimapRepresentable: NSViewRepresentable {
    @ObservedObject var model: MinimapModel

    func makeNSView(context: Context) -> MinimapNSView {
        MinimapNSView(model: model)
    }

    func updateNSView(_ nsView: MinimapNSView, context: Context) {
        nsView.setNeedsDisplay(nsView.bounds)
    }
}

// MARK: - MinimapNSView

@MainActor
final class MinimapNSView: NSView {
    private let model: MinimapModel
    private var cancellable: AnyCancellable?
    private var trackingArea: NSTrackingArea?
    private var hoveredY: CGFloat?

    init(model: MinimapModel) {
        self.model = model
        super.init(frame: .zero)
        cancellable = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.needsDisplay = true }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingArea()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateTrackingArea()
    }

    private func updateTrackingArea() {
        if let old = trackingArea { removeTrackingArea(old) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cgCtx = NSGraphicsContext.current?.cgContext else { return }

        let vb   = self.bounds
        let mapW = vb.width
        let mapH = vb.height
        guard mapW > 0, mapH > 0 else { return }

        cgCtx.setFillColor(model.bgNSColor.cgColor)
        cgCtx.fill(vb)

        let lineCount = model.totalLines
        guard lineCount > 0, !model.lineLengths.isEmpty else { return }

        // Fractional row height when the document overflows the strip: the WHOLE document always
        // maps into mapH (VS Code "fit" mode). The old `max(1.0, …)` clamp silently dropped every
        // line past the strip's pixel height — blocks/markers landed in "1 px per line" space
        // while clicks scroll by document *fraction*, so on any file taller than the map the two
        // never agreed (ticks in the wrong place, clicks landing on nothing).
        let rowH     = min(4.0, mapH / CGFloat(lineCount))
        let contentH = min(mapH, CGFloat(lineCount) * rowH)

        let accent  = model.accentNSColor
        let leftPad: CGFloat = 4.0
        let usableW = mapW - leftPad

        for i in 0..<min(lineCount, model.lineLengths.count) {
            let widthRatio = model.lineLengths[i]
            guard widthRatio > 0 else { continue }

            let indentRatio = i < model.indentRatios.count ? model.indentRatios[i] : 0
            let indentX  = leftPad + indentRatio * usableW
            let blockW   = max(1.0, widthRatio * max(0, usableW - (indentX - leftPad)))
            let clampedW = min(blockW, mapW - indentX)
            guard clampedW > 0 else { continue }

            let y      = CGFloat(i) * rowH
            let blockH = max(rowH - 0.5, 0.6)   // keep sub-pixel rows visible (overdraw is fine)
            cgCtx.setFillColor(accent.withAlphaComponent(0.40).cgColor)
            cgCtx.fill(CGRect(x: indentX, y: y, width: clampedW, height: blockH))
        }

        drawSearchMarkers(cgCtx: cgCtx, accent: accent, mapW: mapW, rowH: rowH, mapH: mapH)

        drawViewportIndicator(cgCtx: cgCtx, accent: accent, mapW: mapW, contentH: contentH)

        if let hy = hoveredY {
            let bandH = max(rowH, 2.0)          // fractional rows: keep the hover band visible
            let bandRect = NSRect(x: 0, y: hy - bandH / 2, width: mapW, height: bandH)
            cgCtx.setFillColor(accent.withAlphaComponent(0.08).cgColor)
            cgCtx.fill(bandRect)
        }

        // Outline labels drawn last so they stay legible over the viewport tint / hover band.
        drawOutlineLabels(mapW: mapW, mapH: mapH, rowH: rowH, accent: accent)
    }

    /// Xcode-style pill labels for headings / MARK comments / function+class declarations —
    /// port of legacy MinimapView's title overlay (`recomputeLabelLayout` + `drawTitleLabels`),
    /// recomputed fresh each draw since outline-item counts are small (cheap vs. a caching layer).
    private func drawOutlineLabels(mapW: CGFloat, mapH: CGFloat, rowH: CGFloat, accent: NSColor) {
        guard !model.outlineItems.isEmpty else { return }

        let labelHeight: CGFloat = 12
        let inset: CGFloat = 4
        let bg = model.bgNSColor.withAlphaComponent(0.78)
        let entryBright = accent.blended(withFraction: 0.5, of: .white) ?? accent
        let maxTextWidth = max(10, mapW - inset * 2)

        var lastBottom: CGFloat = -.greatestFiniteMagnitude

        for item in model.outlineItems {
            let y = CGFloat(item.line) * rowH
            guard y >= 0, y < mapH else { continue }
            guard y >= lastBottom else { continue }   // de-overlap: enforce minimum vertical spacing

            // Entry points (main / __main__ / @main) get an accent-tinted pill + bright text so
            // "where does this run from?" jumps out; everything else is a subtle frosted pill.
            let isEntry = item.kind == .entry
            let font = NSFont.systemFont(ofSize: 9, weight: item.isBold ? .semibold : .regular)
            let textColor: NSColor = isEntry ? entryBright : .labelColor
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let title = Self.truncatedTitle(item.title, attrs: attrs, maxWidth: maxTextWidth)
            let attrStr = NSAttributedString(string: title, attributes: attrs)
            let textSize = attrStr.size()
            let labelW = min(mapW, textSize.width + inset * 2)
            let rect = NSRect(x: 0, y: y, width: labelW, height: labelHeight)

            (isEntry ? accent.withAlphaComponent(0.28) : bg).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            attrStr.draw(at: NSPoint(x: inset, y: y + (labelHeight - textSize.height) / 2))

            lastBottom = y + labelHeight
        }
    }

    /// Shortens `title` with a trailing "…" until it fits `maxWidth` at the given attributes.
    private static func truncatedTitle(_ title: String, attrs: [NSAttributedString.Key: Any],
                                       maxWidth: CGFloat) -> String {
        guard NSAttributedString(string: title, attributes: attrs).size().width > maxWidth else { return title }
        var s = title
        while s.count > 1 {
            s.removeLast()
            let candidate = s + "…"
            if NSAttributedString(string: candidate, attributes: attrs).size().width <= maxWidth {
                return candidate
            }
        }
        return String(title.prefix(1))
    }

    /// Find-match strips (VS Code style): a bright full-width tick per matching line, drawn in
    /// the accent lifted toward white so it stands out against the accent-tinted line blocks.
    /// The current match gets a taller, fully opaque tick.
    private func drawSearchMarkers(cgCtx: CGContext, accent: NSColor,
                                   mapW: CGFloat, rowH: CGFloat, mapH: CGFloat) {
        guard !model.searchMarkerLines.isEmpty else { return }
        let bright = accent.blended(withFraction: 0.55, of: .white) ?? accent
        let tickH = max(rowH, 2.0)

        cgCtx.setFillColor(bright.withAlphaComponent(0.55).cgColor)
        for line in model.searchMarkerLines where line != model.currentMarkerLine {
            let y = CGFloat(line) * rowH
            guard y < mapH else { continue }
            cgCtx.fill(CGRect(x: 0, y: y, width: mapW, height: tickH))
        }
        if let cur = model.currentMarkerLine {
            let y = CGFloat(cur) * rowH
            if y < mapH {
                cgCtx.setFillColor(bright.withAlphaComponent(1.0).cgColor)
                cgCtx.fill(CGRect(x: 0, y: y - 0.5, width: mapW, height: tickH + 1))
            }
        }
    }

    private func drawViewportIndicator(cgCtx: CGContext, accent: NSColor,
                                       mapW: CGFloat, contentH: CGFloat) {
        guard contentH > 0 else { return }

        let vFrac      = max(0.05, min(1.0, model.visibleFraction))
        let indicatorH = max(12.0, vFrac * contentH)
        let maxY       = max(0, contentH - indicatorH)
        let indicatorY = min(maxY, model.scrollFraction * maxY)
        let rect       = CGRect(x: 0, y: indicatorY, width: mapW, height: indicatorH)

        cgCtx.setFillColor(accent.withAlphaComponent(0.12).cgColor)
        cgCtx.fill(rect)

        cgCtx.setStrokeColor(accent.withAlphaComponent(0.20).cgColor)
        cgCtx.setLineWidth(1.0)
        cgCtx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        model.onScrollRequest?(scrollFraction(for: event))
    }

    override func mouseDragged(with event: NSEvent) {
        model.onScrollRequest?(scrollFraction(for: event))
    }

    override func mouseMoved(with event: NSEvent) {
        hoveredY = convert(event.locationInWindow, from: nil).y
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoveredY = nil
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    private func scrollFraction(for event: NSEvent) -> CGFloat {
        let y = convert(event.locationInWindow, from: nil).y
        // Normalise against the CONTENT height (same rowH formula as draw), not the raw bounds:
        // on short documents the blocks stop at contentH < mapH, and dividing by bounds height
        // made a click on a block scroll to an earlier fraction than the block represents.
        let mapH = bounds.height
        let lineCount = max(1, model.totalLines)
        let rowH = min(4.0, mapH / CGFloat(lineCount))
        let contentH = min(mapH, CGFloat(lineCount) * rowH)
        return max(0, min(1, y / max(1, contentH)))
    }
}

#else

@MainActor
public final class MinimapFeature: AppFeature {
    public init() {}
}

#endif

// MARK: - MinimapMetrics (pure logic, platform-free)

public struct MinimapMetrics: Sendable {
    public let totalLines: Int
    public let minimapHeight: CGFloat

    public init(totalLines: Int, minimapHeight: CGFloat) {
        self.totalLines    = totalLines
        self.minimapHeight = minimapHeight
    }

    public func thumbRect(visibleStart: Int, visibleEnd: Int) -> CGRect {
        guard totalLines > 0, minimapHeight > 0 else { return .zero }
        let lineH  = minimapHeight / CGFloat(totalLines)
        let thumbY = CGFloat(visibleStart) * lineH
        let thumbH = max(1, CGFloat(visibleEnd - visibleStart) * lineH)
        return CGRect(x: 0, y: thumbY, width: 80, height: min(thumbH, minimapHeight - thumbY))
    }

    public func scrollFraction(forClickY y: CGFloat) -> CGFloat {
        guard minimapHeight > 0 else { return 0 }
        return max(0, min(1, y / minimapHeight))
    }

    public func startLine(forScrollFraction fraction: CGFloat) -> Int {
        guard totalLines > 0 else { return 0 }
        return Int(fraction * CGFloat(totalLines))
    }
}
