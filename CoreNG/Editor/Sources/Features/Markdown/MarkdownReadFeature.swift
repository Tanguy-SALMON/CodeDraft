import Foundation
import HostKit
import HighlightKit
import BufferKit

// MARK: - P33 Markdown Read Mode
//
// When the open document is Markdown, a contextual toolbar switcher (book glyph, ⇧⌘M) toggles
// a rendered, book-like "read mode" over the editor pane. The renderer is MarkdownHTML (in-tree,
// no dependencies) shown in a WKWebView with a stylesheet derived from the live editor theme.
//
// Premium details:
//   • live preview — buffer edits re-render (debounced) while reading, scroll position preserved
//   • theme-reactive — a theme switch restyles the page in place
//   • link handling — clicks open in the default browser; relative images resolve next to the file
//   • entrance — page content rises + fades in (CSS, honours Reduce Motion); overlay cross-fades
//
// Architecture mirrors HexImageFeature: AppFeature → per-document controller → overlay mounted
// through WindowSurfaces seams (editorPaneOverlay + setReadModeToggle).

#if canImport(AppKit)
import AppKit
import WebKit

// MARK: - Feature

@MainActor
public final class MarkdownReadFeature: AppFeature {

    private var controllers: [ObjectIdentifier: MarkdownReadController] = [:]
    private var themeProvider: ThemeProvider?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        themeProvider = app.theme
        app.commands.register([
            Command(
                id: "markdown.readMode.toggle",
                title: "Toggle Read Mode",
                subtitle: "Render this Markdown document as a comfy reading page",
                symbolName: "book",
                shortcut: KeyShortcut(
                    key: "m",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)
                ),
                run: { [weak self] in self?.toggleFrontDocument() }
            ),
            // Secret typography cycle — no toolbar presence, just the shortcut (and the palette).
            // Cycles mixed (serif body / sans headings) → all-serif → all-sans while reading.
            Command(
                id: "markdown.readMode.cycleFont",
                title: "Read Mode Typography",
                subtitle: "Cycle serif / sans reading fonts",
                symbolName: "textformat",
                shortcut: KeyShortcut(
                    key: "f",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)
                ),
                run: { [weak self] in self?.cycleFontFrontDocument() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = MarkdownReadController(ctx: ctx, info: info, themeProvider: themeProvider)
        let key  = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers[key]?.teardown()
                        self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        frontController()?.toggle()
    }

    private func cycleFontFrontDocument() {
        frontController()?.cycleFont()
    }

    private func frontController() -> MarkdownReadController? {
        let key = NSApp.keyWindow
        return controllers.values.first(where: { $0.window === key })
            ?? controllers.values.first
    }
}

// MARK: - Controller

@MainActor
final class MarkdownReadController: NSObject, WKNavigationDelegate {
    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo
    private let themeProvider: ThemeProvider?

    private var isMarkdown = false
    private var reading = false
    private var webView: ReadWebView?
    private var renderTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private var themeTask: Task<Void, Never>?
    private var appearanceObservation: NSKeyValueObservation?
    private var pendingScrollY: Double = 0

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mdx"]
    private static let fontSetupKey = "MarkdownReadFontSetup"
    private static let zoomKey = "MarkdownReadZoom"
    private static let zoomRange: ClosedRange<CGFloat> = 0.6...3.0
    private static let zoomStep: CGFloat = 0.1
    /// Render cap — past this a document isn't "reading material" anyway.
    private static let readCap = 8 * 1_024 * 1_024

    init(ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo,
         themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.info = info
        self.themeProvider = themeProvider
        super.init()
        probeEligibility()
    }

    var window: NSWindow? { ctx.surfaces.editorPaneOverlay?()?.window }

    // MARK: Eligibility

    private func probeEligibility() {
        let snapshot = info()
        let name = (snapshot.url?.lastPathComponent ?? snapshot.displayName ?? "").lowercased()
        let ext = (name as NSString).pathExtension
        isMarkdown = Self.markdownExtensions.contains(ext)
        guard isMarkdown else { return }

        ctx.surfaces.setReadModeToggle?(true, false)

        // Restyle in place on theme switches; live re-render on edits (only while reading).
        if let tp = themeProvider {
            themeTask = Task { [weak self] in
                for await _ in tp.changes {
                    await MainActor.run { [weak self] in
                        guard let self, self.reading else { return }
                        self.scheduleRender()
                    }
                }
            }
        }
        changeTask = Task { [weak self] in
            guard let stream = self?.ctx.changes.stream else { return }
            for await _ in stream {
                await MainActor.run { [weak self] in
                    guard let self, self.reading else { return }
                    self.scheduleRender()
                }
            }
        }
        // Follow the app-appearance toggle (circle.lefthalf.filled): dark ⇄ daylight paper page.
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.reading else { return }
                self.scheduleRender()
            }
        }
    }

    /// Daylight = the app's effective appearance is light (driven by the appearance toolbar toggle).
    private var isDaylight: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
    }

    // MARK: Toggle

    /// Persisted reading typography (shared across documents).
    private var fontSetup: MarkdownHTML.FontSetup {
        get {
            UserDefaults.standard.string(forKey: Self.fontSetupKey)
                .flatMap(MarkdownHTML.FontSetup.init(rawValue:)) ?? .mixed
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.fontSetupKey) }
    }

    /// Persisted reading zoom (⌘+scroll / pinch), shared across documents.
    private var zoom: CGFloat {
        get {
            let v = UserDefaults.standard.object(forKey: Self.zoomKey) as? Double
            return v.map { CGFloat($0) } ?? 1.0
        }
        set {
            let clamped = min(max(newValue, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            UserDefaults.standard.set(Double(clamped), forKey: Self.zoomKey)
        }
    }

    /// ⌘+scroll: nudge the reading zoom by `direction` steps and apply it live with a HUD toast.
    /// `direction` > 0 = scroll up = zoom in (bigger text), matching Safari's ⌘+/⌘−.
    private func adjustZoom(by direction: CGFloat) {
        let old = zoom
        zoom = old + direction * Self.zoomStep
        guard zoom != old else { return }   // already at a clamp bound
        webView?.pageZoom = zoom
        flashZoomHUD()
    }

    private func flashZoomHUD() {
        // The zoom % lives on the status island's timing slot; label it as a reading metric.
        ctx.surfaces.showHUD?("textformat.size", "\(Int((zoom * 100).rounded()))%")
    }

    /// Secret ⇧⌘F: cycle the reading typography, restyle in place, toast the new setup.
    func cycleFont() {
        guard isMarkdown, reading else { return }
        let next = fontSetup.next
        fontSetup = next
        scheduleRender()
        ctx.surfaces.showHUD?("textformat", next.displayName)
    }

    func toggle() {
        guard isMarkdown else { return }
        reading.toggle()
        ctx.surfaces.setReadModeToggle?(true, reading)
        if reading {
            mountOverlay()
            renderNowFresh()
        }
        setOverlayVisible(reading, animated: true)
    }

    // MARK: Render

    /// Immediate render from scratch (scroll resets to top) — used on reveal.
    private func renderNowFresh() {
        pendingScrollY = 0
        renderTask?.cancel()
        renderTask = Task { [weak self] in await self?.renderNow() }
    }

    /// Debounced re-render that keeps the reading position — used for live edits + theme swaps.
    private func scheduleRender() {
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self else { return }
            // Capture the current scroll offset so the page doesn't jump under the reader.
            if let wv = self.webView {
                let y = try? await wv.evaluateJavaScript("window.scrollY") as? Double
                self.pendingScrollY = y ?? 0
            }
            await self.renderNow()
        }
    }

    private func renderNow() async {
        let len = min(await ctx.buffer.byteLength, Self.readCap)
        let markdown = (try? await ctx.buffer.readString(byteRange: 0..<len)) ?? ""
        guard !Task.isCancelled, let wv = webView else { return }

        let theme = themeProvider?.current ?? .defaultLight
        let palette = MarkdownHTML.palette(from: theme, daylight: isDaylight)
        let title = info().displayName ?? info().url?.lastPathComponent ?? "Markdown"
        let html = MarkdownHTML.page(markdown: markdown, palette: palette, title: title,
                                     fonts: fontSetup)

        // Base URL = the file's folder so relative images/links in the document resolve.
        let base = info().url?.deletingLastPathComponent()
        wv.underPageBackgroundColor = nsColor(palette.bg)
        wv.loadHTMLString(html, baseURL: base)
    }

    // MARK: Overlay mount / visibility

    private func mountOverlay() {
        guard let pane = ctx.surfaces.editorPaneOverlay?(), webView == nil else { return }
        let config = WKWebViewConfiguration()
        let wv = ReadWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isHidden = true
        wv.alphaValue = 0
        wv.allowsMagnification = true   // pinch-zoom the page like Safari Reader
        // ⌘+scroll = change reading text size (Safari-style), consumed before the page scrolls.
        wv.onCommandScroll = { [weak self] deltaY in
            self?.adjustZoom(by: deltaY > 0 ? 1 : -1)
        }
        pane.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            wv.topAnchor.constraint(equalTo: pane.topAnchor),
            wv.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
        ])
        webView = wv
    }

    private func setOverlayVisible(_ visible: Bool, animated: Bool) {
        guard let wv = webView else { return }
        if visible { wv.isHidden = false }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = animated ? 0.16 : 0
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            c.allowsImplicitAnimation = true
            wv.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak wv] in
            if !visible { wv?.isHidden = true }
        }
    }

    func teardown() {
        renderTask?.cancel(); changeTask?.cancel(); themeTask?.cancel()
        appearanceObservation?.invalidate(); appearanceObservation = nil
        ctx.surfaces.setReadModeToggle?(false, false)
        webView?.removeFromSuperview()
        webView = nil
    }

    // MARK: WKNavigationDelegate

    /// Our own loadHTMLString passes through; link clicks open in the default browser
    /// (the preview never navigates away from the document).
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Re-apply the persisted reading zoom (loadHTMLString resets pageZoom to 1).
        webView.pageZoom = zoom
        // Restore the reading position after a live re-render.
        if pendingScrollY > 0 {
            webView.evaluateJavaScript("window.scrollTo(0, \(pendingScrollY))")
        }
    }

    // MARK: Helpers

    private func nsColor(_ hex: String) -> NSColor {
        var v: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&v)
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                       green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - Web view (⌘+scroll to zoom)

/// A WKWebView that steals ⌘+scroll to change the reading text size instead of scrolling the
/// page — Safari's ⌘+/⌘− gesture on the trackpad/mouse wheel. All other scrolls pass through.
///
/// Trackpad scrolls arrive as a stream of small precise deltas, so we accumulate them and only
/// emit a discrete zoom step once the running total crosses a threshold — otherwise one flick
/// would zoom a dozen steps. Coarse mouse-wheel notches (large deltas) cross it immediately.
final class ReadWebView: WKWebView {
    /// Called with a discrete zoom step; +1 = zoom in (scroll up), −1 = zoom out.
    var onCommandScroll: ((CGFloat) -> Void)?

    private var accumulated: CGFloat = 0
    /// Points of ⌘+scroll travel per one zoom step.
    private static let stepThreshold: CGFloat = 12

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else {
            super.scrollWheel(with: event)   // normal scrolling
            return
        }
        // Reset the accumulator at the start of each gesture so a new flick starts clean.
        if event.phase == .began { accumulated = 0 }

        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * Self.stepThreshold
        accumulated += dy
        while abs(accumulated) >= Self.stepThreshold {
            onCommandScroll?(accumulated > 0 ? 1 : -1)
            accumulated -= (accumulated > 0 ? 1 : -1) * Self.stepThreshold
        }
        // consume — don't let the page scroll while zooming
    }
}

#else

@MainActor
public final class MarkdownReadFeature: AppFeature {
    public init() {}
}

#endif
