import AppKit
import CoreText
import BufferKit
import HighlightKit

@MainActor
public final class DocumentView: NSView {
    public let buffer: DocumentBuffer
    var metrics: ViewportMetrics
    public var scrollScale: CGFloat = 1
    public var cachedLineCount: Int = 0
    var lineCache: [Int: RenderLine] = [:]
    var lineStartOffsets: [Int: Int] = [:]
    var currentVisible: Range<Int> = 0..<0
    var fetchTask: Task<Void, Never>?

    public var selection: SelectionModel = .zero
    var caretLineCol: LineColumn = LineColumn(line: 0, column: 0)

    public weak var editingDelegate: DocumentViewDelegate?
    public var leadingInset: CGFloat = 0

    public var theme: Theme
    var highlightSpans: [HighlightSpan] = []

    public var config: PresentationConfig = PresentationConfig()

    var editorFont: NSFont
    var textAttrs: [NSAttributedString.Key: Any]

    /// ⌘-scroll delta forwarded to the surface for live font zoom (nil = no handler).
    public var onCommandScroll: ((CGFloat) -> Void)?

    var _decorationSource: ViewportDecorationSource?

    var marked: MarkedText?

    // Invoked whenever the laid-out visible line range changes (scroll/resize/edit).
    // PRP-12 / HighlightKit hook this to recolor the visible region only.
    public var onVisibleRangeChanged: ((Range<Int>) -> Void)?

    var caretVisible: Bool = true
    var blinkTimer: Timer?
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var showCurrentLineBand: Bool = true
    let invisiblesRenderer = InvisiblesRenderer()

    public var isEditingEnabled: Bool { editingDelegate != nil }

    public init(buffer: DocumentBuffer, metrics: ViewportMetrics, theme: Theme) {
        self.buffer = buffer
        self.metrics = metrics
        self.theme = theme
        // Prefer SF Mono; fall back to system monospaced.
        let f = NSFont(name: "SFMono-Regular", size: 13)
            ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        self.editorFont = f
        // Provisional high-contrast text (corrected on first applyTheme, once in a window).
        let bgLum = theme.background.map { Self.luminance($0.r, $0.g, $0.b) } ?? 0.1
        self.textAttrs = [.font: f, .foregroundColor: Self.highContrastText(luminance: bgLum)]
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        startBlink()
    }

    required public init?(coder: NSCoder) { fatalError() }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            Task { await self.updateFrameSize() }
        }
    }

    func updateFrameSize() async {
        let lc = await buffer.lineCount
        cachedLineCount = lc
        let (h, scale) = metrics.frameHeight(lineCount: lc)
        scrollScale = scale
        let w = enclosingScrollView?.contentView.bounds.width ?? 800
        let contentW = max(w, 400)
        if frame.size.width != contentW || frame.size.height != h {
            frame.size = CGSize(width: contentW, height: h)
        }
        ensureVisibleLinesLoaded()
    }

    func ensureVisibleLinesLoaded() {
        guard enclosingScrollView?.contentView != nil else { return }
        let range = visibleLines(overdraw: 4)
        guard !range.isEmpty else { return }
        guard range != currentVisible || lineCache.isEmpty else { return }
        currentVisible = range
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            guard let self else { return }
            guard !range.isEmpty else { return }
            let text: String
            do {
                text = try await self.buffer.readStringForLines(range)
            } catch { return }
            if Task.isCancelled { return }
            var lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }

            let startIdx = range.lowerBound
            var result: [Int: RenderLine] = [:]
            for (i, lineText) in lines.enumerated() {
                let lineIdx = startIdx + i
                if lineIdx >= range.upperBound { break }
                result[lineIdx] = RenderLine(index: lineIdx, text: lineText)
            }

            var offsets: [Int: Int] = [:]
            for lineIdx in range {
                let off = await self.buffer.byteOffset(of: LineColumn(line: lineIdx, column: 0))
                offsets[lineIdx] = off
            }

            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                for (k, v) in result { self.lineCache[k] = v }
                for (k, v) in offsets { self.lineStartOffsets[k] = v }
                let evictHi = range.upperBound + 50
                let evictLo = max(0, range.lowerBound - 50)
                for k in self.lineCache.keys where k >= evictHi || k < evictLo {
                    self.lineCache.removeValue(forKey: k)
                    self.lineStartOffsets.removeValue(forKey: k)
                }
                self.setNeedsDisplay(self.rect(forLines: range))
                if let cb = self.onVisibleRangeChanged {
                    let lo = self.cachedByteOffset(forLine: range.lowerBound)
                    let hi = self.cachedByteOffset(forLine: range.upperBound)
                    if lo < hi { cb(lo..<hi) }
                }
            }
        }
    }

    func rect(forLines range: Range<Int>) -> CGRect {
        let y = localY(forLine: range.lowerBound)
        let h = CGFloat(range.count) * metrics.lineHeight
        return CGRect(x: 0, y: y, width: frame.width, height: h)
    }

    // MARK: - Viewport geometry (pure mapping — no stored anchor)
    //
    // A multi-GB file's natural height (lineCount × lineHeight ≈ 265M points for a 13.9M-line
    // file) exceeds what a CALayer-backed view can address, so the document frame is capped at
    // ~10M points (`ViewportMetrics.frameHeight`) and the scrollbar operates in that compressed
    // space — while lines must still DRAW a full `lineHeight` apart. The mapping between the two
    // spaces used to be anchored on `currentVisible`, state that only updated after the async
    // line fetch: during every scroll tick the clip origin was already new while the anchor was
    // still old, and different passes (text vs gutter vs selection vs decorations) could disagree
    // — the torn / misaligned frames seen on huge files. This mapping instead derives everything
    // from the clip origin AT CALL TIME, so any single frame is self-consistent by construction:
    //
    //   topLineF = clipMinY / (totalH − clipH) × (lineCount − visibleRows)    // compressed
    //   topLineF = clipMinY / lineHeight                                       // fits/uncompressed
    //   localY(line) = clipMinY + (line − topLineF) × lineHeight
    //
    // Properties: with no compression this reduces *exactly* to `line × lineHeight` (identical to
    // a plain text view — zero behavior change for small files, natural rubber-band because the
    // ratio is left unclamped); scrolled fully to the bottom (ratio = 1) the file's TRUE last
    // line lands exactly at the clip's bottom edge — no special case; and `currentVisible` keeps
    // a purely bookkeeping role (which lines to fetch/cache), with no geometric meaning at all.

    /// The clip viewport this view is scrolled within. Falls back to the view's own bounds when
    /// not inside a scroll view (headless tests) — the document then "fits", giving natural Ys.
    private func clipInfo() -> (minY: CGFloat, height: CGFloat) {
        guard let clip = enclosingScrollView?.contentView else {
            return (0, max(bounds.height, 1))
        }
        return (clip.bounds.minY, max(clip.bounds.height, 1))
    }

    /// Fractional line index at the viewport's top edge for a given clip origin — the single
    /// source of truth mapping scroll position → lines. Pure function of its inputs.
    func topLineF(clipMinY: CGFloat, clipHeight: CGFloat) -> CGFloat {
        let lc = CGFloat(max(cachedLineCount, 1))
        let (totalH, _) = metrics.frameHeight(lineCount: max(cachedLineCount, 1))
        let visRows = clipHeight / metrics.lineHeight
        let scrollable = totalH - clipHeight
        guard scrollable > 0, lc > visRows else {
            return clipMinY / metrics.lineHeight
        }
        return clipMinY / scrollable * (lc - visRows)
    }

    /// Inverse of `topLineF` — the clip origin that puts fractional line `top` at the viewport's
    /// top edge. Used to scroll *precisely* to a line under compression, where aiming
    /// `scrollToVisible` at a rect whose position itself depends on the scroll would feed back.
    func clipOriginY(forTopLine top: CGFloat) -> CGFloat {
        let lc = CGFloat(max(cachedLineCount, 1))
        let (totalH, _) = metrics.frameHeight(lineCount: max(cachedLineCount, 1))
        let (_, clipH) = clipInfo()
        let visRows = clipH / metrics.lineHeight
        let scrollable = totalH - clipH
        guard scrollable > 0, lc > visRows else { return top * metrics.lineHeight }
        return top / (lc - visRows) * scrollable
    }

    /// On-screen Y for `line` — full `lineHeight` spacing, anchored to the live clip origin.
    func localY(forLine line: Int) -> CGFloat {
        let (minY, h) = clipInfo()
        let top = topLineF(clipMinY: minY, clipHeight: h)
        return minY + (CGFloat(line) - top) * metrics.lineHeight
    }

    /// Inverse of `localY` — the line under a click/drag point, point-accurate regardless of
    /// compression. Same mapping, so the two can never drift apart.
    func line(atLocalY y: CGFloat) -> Int {
        let (minY, h) = clipInfo()
        let top = topLineF(clipMinY: minY, clipHeight: h)
        let l = Int(floor(top + (y - minY) / metrics.lineHeight))
        return min(max(0, l), max(0, cachedLineCount - 1))
    }

    /// Lines intersecting `rect` (view coordinates) under the live mapping, clamped to the
    /// document, padded by `overdraw` rows on each side.
    func lines(in rect: CGRect, overdraw: Int = 0) -> Range<Int> {
        guard cachedLineCount > 0, rect.height > 0 else { return 0..<0 }
        let (minY, h) = clipInfo()
        let top = topLineF(clipMinY: minY, clipHeight: h)
        let lo = Int(floor(top + (rect.minY - minY) / metrics.lineHeight)) - overdraw
        let hi = Int(ceil(top + (rect.maxY - minY) / metrics.lineHeight)) + overdraw
        let clampedLo = max(0, lo)
        let clampedHi = min(cachedLineCount, hi)
        guard clampedLo < clampedHi else { return 0..<0 }
        return clampedLo..<clampedHi
    }

    /// The viewport's currently-visible lines (what should be fetched and drawn right now).
    func visibleLines(overdraw: Int = 0) -> Range<Int> {
        guard let clip = enclosingScrollView?.contentView else {
            return lines(in: bounds, overdraw: overdraw)
        }
        return lines(in: clip.bounds, overdraw: overdraw)
    }

    /// Scrolls so the caret's line is inside the viewport. Uncompressed documents use the exact
    /// rect (which also reveals horizontally); compressed ones compute the clip origin directly
    /// from the inverse mapping — `scrollToVisible` against a caret rect is unusable there, since
    /// the rect's Y moves with every scroll (feedback) and can sit far outside the capped frame.
    func revealCaret() {
        if scrollScale <= 1 {
            if let r = caretRect() { scrollToVisible(r) }
            return
        }
        guard let clip = enclosingScrollView?.contentView else { return }
        let line = CGFloat(caretLineCol.line)
        let (minY, h) = clipInfo()
        let top = topLineF(clipMinY: minY, clipHeight: h)
        let visRows = h / metrics.lineHeight
        if line >= top, line + 1 <= top + visRows { return }   // already fully visible
        let targetTop = line < top ? line : line + 1 - visRows
        let y = max(0, clipOriginY(forTopLine: max(0, targetTop)))
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        enclosingScrollView?.reflectScrolledClipView(clip)
        ensureVisibleLinesLoaded()
        needsDisplay = true
    }

    // This view's draw position is deliberately NOT stable in document coordinates: `localY`
    // maps a line to a Y derived from the LIVE clip origin (so a multi-GB file fits the ~10M-pt
    // frame cap). AppKit's responsive scrolling pre-renders overdraw tiles on the assumption that
    // a document point keeps a fixed position, then blits them into place on scroll — but a tile
    // rendered at one clip origin is wrong at any other, so it gets stitched next to a freshly
    // drawn band at a different offset: lines cut mid-glyph, gutter numbers off by a row. Opt out
    // entirely; every scroll does a full visible-rect repaint (cheap — only ~40 lines are drawn),
    // which is always self-consistent because all passes read the same live-origin mapping.
    override public class var isCompatibleWithResponsiveScrolling: Bool { false }

    // Never let AppKit extend the prepared area beyond what's visible: overdrawn rows would be
    // rendered for the current origin and then shown at a different scroll position (see above).
    override public var preparedContentRect: NSRect {
        get { visibleRect }
        set { /* ignore — overdraw is invalid under clip-relative geometry */ }
    }

    // Background color from the active theme when it defines one (so the huge-file tier matches
    // the small-file editor + window), else the system editor background for the appearance.
    public var themeBackground: NSColor {
        if let bg = theme.background {
            return NSColor(calibratedRed: bg.r, green: bg.g, blue: bg.b, alpha: bg.a)
        }
        return .textBackgroundColor
    }

    // The viewport is monochrome (no syntax colours), so its text must be a HIGH-CONTRAST
    // colour against the background — not the theme's stylised `.other` (e.g. a muted gray-green),
    // which reads as washed-out on a plain dump.
    //
    // When the theme defines an explicit background (the 12 immersive themes: #121212) we derive
    // contrast from *its* luminance. When it does NOT (the built-in `.defaultDark`/`.defaultLight`
    // leave `background == nil`, and a window can briefly build on that default before a themed
    // one is applied), we must NOT resolve the dynamic `NSColor.textBackgroundColor` via
    // `usingColorSpace` — that runs here in `apply`/`setPresentation`, OUTSIDE any draw context,
    // so the dynamic colour resolves in the process-default *light* appearance and wrongly reports
    // a light background → dark text painted onto the actually-dark view (the "dark-on-dark" bug).
    // Instead, read the view's real `effectiveAppearance` so contrast always matches what's drawn.
    var themeTextColor: NSColor {
        if let bg = theme.background {
            return Self.highContrastText(luminance: Self.luminance(bg.r, bg.g, bg.b))
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return Self.highContrastText(luminance: isDark ? 0.1 : 0.9)
    }

    // Selection / current-line-band highlight colour, sourced from the theme's own accent (falling
    // back through its caret/keyword colour, same as `Theme.caretColor`) instead of the raw system
    // `NSColor.selectedTextBackgroundColor`. The system accent is whatever the user picked in macOS
    // System Settings and isn't guaranteed to read against a theme's dark background — a muted
    // accent blended at low alpha over a near-black bg can end up nearly indistinguishable from it.
    // Each theme's accent is chosen to be vivid against its own background, so anchoring the
    // highlight to it keeps selection visible no matter the system accent color.
    var themeAccentColor: NSColor {
        let c = theme.caretColor
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }

    // Opaque base fill for the selection / current-line band. Derived from the accent, but a bright
    // accent (the immersive themes use vivid cyan/green/yellow, luminance > 0.5) makes a highlight
    // band that the light body text can't be read over; those are darkened so the (unchanged,
    // high-contrast) text stays legible on top. Dark accents are used as-is. Callers apply alpha.
    var selectionColor: NSColor {
        let a = themeAccentColor.usingColorSpace(.deviceRGB) ?? themeAccentColor
        let lum = Self.luminance(a.redComponent, a.greenComponent, a.blueComponent)
        guard lum > 0.5 else { return a }
        return NSColor(deviceRed: a.redComponent * 0.45,
                       green: a.greenComponent * 0.45,
                       blue: a.blueComponent * 0.45, alpha: 1)
    }

    /// Perceptual (Rec. 601) luminance of an sRGB colour, each channel 0...1.
    private static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        0.299 * r + 0.587 * g + 0.114 * b
    }

    /// Near-white on a dark background, near-black on a light one.
    private static func highContrastText(luminance: Double) -> NSColor {
        luminance < 0.5
            ? NSColor(calibratedWhite: 0.93, alpha: 1)
            : NSColor(calibratedWhite: 0.12, alpha: 1)
    }

    // Build attributed string for a render line that applies highlight spans.
    func attributedString(for rl: RenderLine, lineByteOffset: Int) -> NSAttributedString {
        let s = rl.text
        if s.isEmpty { return NSAttributedString(string: s, attributes: textAttrs) }
        let len = s.utf8.count
        let lineEnd = lineByteOffset + len

        // Collect spans that overlap this line.
        let relevant = highlightSpans.filter { $0.range.lowerBound < lineEnd && $0.range.upperBound > lineByteOffset }
        if relevant.isEmpty { return NSAttributedString(string: s, attributes: textAttrs) }

        let ms = NSMutableAttributedString(string: s, attributes: textAttrs)
        for span in relevant {
            let spanLo = max(span.range.lowerBound, lineByteOffset) - lineByteOffset
            let spanHi = min(span.range.upperBound, lineEnd) - lineByteOffset
            guard spanLo < spanHi else { continue }
            // Convert byte offsets to String character range.
            let utf8 = s.utf8
            guard spanLo <= utf8.count && spanHi <= utf8.count else { continue }
            let startByteIdx = utf8.index(utf8.startIndex, offsetBy: spanLo)
            let endByteIdx   = utf8.index(utf8.startIndex, offsetBy: spanHi)
            guard let startStrIdx = startByteIdx.samePosition(in: s),
                  let endStrIdx   = endByteIdx.samePosition(in: s) else { continue }
            let charLo = s.distance(from: s.startIndex, to: startStrIdx)
            let charHi = s.distance(from: s.startIndex, to: endStrIdx)
            guard charLo < charHi else { continue }
            let nsRange = NSRange(location: charLo, length: charHi - charLo)
            let tc = theme.color(for: span.token)
            ms.addAttribute(.foregroundColor,
                            value: NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: tc.a),
                            range: nsRange)
        }
        return ms
    }

    // firstPaintFired: set to true on the first draw call — used by HeadlessDriver to
    // detect when the viewport is interactive.
    public var firstPaintFired: Bool = false

    // Cancel any in-flight background fetch tasks. Called by HeadlessDriver.Interactive.closeAndDrain()
    // before closing the window to prevent UAF crashes during Swift concurrency autorelease pool drain.
    public func cancelPendingTasks() {
        fetchTask?.cancel()
        fetchTask = nil
    }

    override public func draw(_ dirtyRect: NSRect) {
        if !firstPaintFired {
            firstPaintFired = true
            RKSignpost.event("first-paint")
        }
        RKSignpost.interval("draw") { drawBody(dirtyRect) }
        RKSignpost.event("frame")
    }

    private func drawBody(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Theme-driven background
        let bg = themeBackground
        bg.setFill()
        dirtyRect.fill()

        let fr = window?.firstResponder == self

        // Lines under the dirty rect via the pure clip-origin mapping — the same mapping every
        // other pass (gutter, selection, caret, decorations) uses, so one frame is always
        // internally consistent. Empty doc still gets line 0 so the caret shows.
        var range = lines(in: dirtyRect)
        if range.isEmpty && cachedLineCount <= 1 { range = 0..<1 }

        if showCurrentLineBand && fr {
            let caretLine = caretLineCol.line
            if range.contains(caretLine) {
                let bandY = localY(forLine: caretLine)
                let bandRect = CGRect(x: 0, y: bandY, width: frame.width, height: metrics.lineHeight)
                selectionColor.withAlphaComponent(0.12).setFill()
                bandRect.fill()
            }
        }

        drawSelection(in: range, isFocused: fr, ctx: ctx)

        ctx.saveGState()
        ctx.textMatrix = .identity
        // Match AppKit text legibility: antialiasing + font smoothing (macOS stem-darkening,
        // which is what keeps light-on-dark text from looking thin/washed out) + subpixel
        // positioning so monospaced columns stay evenly spaced.
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)
        ctx.setShouldSubpixelPositionFonts(true)

        // Centers the glyph box within the (line-spaced) line height so the extra leading is
        // split above and below the text rather than dumped under it. Depends only on the font
        // and line height, not the line index — computed once per frame, not per visible line.
        let extraLeading = max(0, metrics.lineHeight - (editorFont.ascender - editorFont.descender))

        for i in range {
            let originY = localY(forLine: i)
            // Natural spacing means Y is monotonically increasing, so once we've passed the
            // dirty rect there's nothing left to draw or cache-miss on.
            if originY > dirtyRect.maxY { break }
            guard let rl = lineCache[i] else { continue }
            let origin = CGPoint(x: leadingInset, y: originY)

            // Build attributed string with syntax coloring applied.
            let lineByteOff = lineStartOffsets[i] ?? cachedByteOffset(forLine: i)
            let attrStr = attributedString(for: rl, lineByteOffset: lineByteOff)

            ctx.saveGState()
            ctx.translateBy(x: 0, y: originY + metrics.lineHeight)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = CGPoint(x: leadingInset, y: editorFont.ascender + extraLeading / 2)
            let line = CTLineCreateWithAttributedString(attrStr)
            CTLineDraw(line, ctx)
            ctx.restoreGState()

            if config.showInvisibles {
                invisiblesRenderer.draw(line: rl, origin: origin, lineHeight: metrics.lineHeight, font: editorFont, in: ctx)
            }
        }

        ctx.restoreGState()

        if marked != nil {
            drawMarkedText(in: range, ctx: ctx)
        }

        if _decorationSource != nil {
            let vbr = visibleByteRangeApprox()
            if !vbr.isEmpty {
                let cmds = resolveDecorationCmds(visibleByteRange: vbr, lineRange: range, gutterWidth: leadingInset)
                drawDecorationCmds(cmds)
            }
        }

        if caretVisible && fr {
            drawCaret(ctx: ctx)
        }
    }

    func drawSelection(in range: Range<Int>, isFocused: Bool, ctx: CGContext) {
        guard !selection.isCaret else { return }
        let selRange = selection.range
        let alpha: CGFloat = isFocused ? 0.45 : 0.22
        selectionColor.withAlphaComponent(alpha).setFill()

        for i in range {
            guard let rl = lineCache[i] else { continue }
            let lineStart = cachedByteOffset(forLine: i)
            let lineEnd = cachedByteOffset(forLine: i + 1)
            guard selRange.lowerBound < lineEnd && selRange.upperBound > lineStart else { continue }

            let clampedLo = max(selRange.lowerBound, lineStart)
            let clampedHi = min(selRange.upperBound, lineEnd)
            guard clampedLo < clampedHi else { continue }

            let originY = localY(forLine: i)
            let attrs = textAttrs
            let colLo = clampedLo - lineStart
            let colHi = clampedHi - lineStart
            let x0 = leadingInset + rl.xOffset(forByteColumn: colLo, attrs: attrs)
            let x1: CGFloat
            if clampedHi >= lineEnd {
                x1 = frame.width
            } else {
                x1 = leadingInset + rl.xOffset(forByteColumn: colHi, attrs: attrs)
            }
            let selRect = CGRect(x: x0, y: originY, width: max(x1 - x0, 2), height: metrics.lineHeight)
            selRect.fill()
        }
    }

    func cachedByteOffset(forLine lineIdx: Int) -> Int {
        if lineIdx == 0 { return 0 }
        if lineIdx >= cachedLineCount { return Int.max / 2 }
        return lineStartOffsets[lineIdx] ?? 0
    }

    func drawCaret(ctx: CGContext) {
        guard let rect = caretRect() else { return }
        themeTextColor.setFill()
        rect.fill()
    }

    func caretRect() -> CGRect? {
        let lineIdx = caretLineCol.line
        let col = caretLineCol.column
        let originY = localY(forLine: lineIdx)
        let x: CGFloat
        if let rl = lineCache[lineIdx] {
            x = leadingInset + rl.xOffset(forByteColumn: col, attrs: textAttrs)
        } else {
            x = leadingInset
        }
        return CaretGeometry.caretRect(lineY: originY, x: x, lineHeight: metrics.lineHeight,
                                       backingScale: window?.backingScaleFactor ?? 1)
    }

    func updateCaretLineCol() async {
        caretLineCol = await buffer.lineColumn(atByteOffset: selection.caret)
    }

    func startBlink() {
        blinkTimer?.invalidate()
        if reduceMotion {
            caretVisible = true
            return
        }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.53, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.caretVisible.toggle()
                if let r = self.caretRect() { self.setNeedsDisplay(r) }
            }
        }
    }

    func stopBlink() { blinkTimer?.invalidate(); blinkTimer = nil }

    func resetBlink() {
        caretVisible = true
        blinkTimer?.invalidate()
        startBlink()
        if let r = caretRect() { setNeedsDisplay(r) }
    }

    override public func becomeFirstResponder() -> Bool {
        let r = super.becomeFirstResponder()
        if r { startBlink(); needsDisplay = true }
        return r
    }

    override public func resignFirstResponder() -> Bool {
        let r = super.resignFirstResponder()
        if r { stopBlink(); needsDisplay = true }
        return r
    }

    override public func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let clickCount = event.clickCount
        Task { @MainActor [weak self] in
            guard let self else { return }
            let off = await self.byteOffset(forPoint: p)
            let oldSel = self.selection
            switch clickCount {
            case 2: await self.selectWord(at: off)
            case 3: await self.selectLine(at: off)
            default: self.selection.collapse(to: off)
            }
            await self.updateCaretLineCol()
            self.resetBlink()
            await self.invalidateSelectionChange(old: oldSel)
            self.editingDelegate?.documentView(self, selectionDidChange: self.selection)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let off = await self.byteOffset(forPoint: p)
            let old = self.selection
            self.selection.extend(to: off)
            await self.updateCaretLineCol()
            await self.invalidateSelectionChange(old: old)
            self.editingDelegate?.documentView(self, selectionDidChange: self.selection)
        }
    }

    func byteOffset(forPoint p: CGPoint) async -> Int {
        let lineIdx = line(atLocalY: p.y)
        if lineCache[lineIdx] == nil {
            if let text = try? await buffer.readStringForLines(lineIdx..<(lineIdx + 1)) {
                let lines = text.components(separatedBy: "\n")
                if let lineText = lines.first {
                    lineCache[lineIdx] = RenderLine(index: lineIdx, text: lineText)
                }
            }
        }
        let rl = lineCache[lineIdx]
        let x = p.x - leadingInset
        let col: Int
        if let rl = rl {
            col = rl.byteColumn(forX: x, attrs: textAttrs)
        } else {
            col = 0
        }
        let lineStart = await buffer.byteOffset(of: LineColumn(line: lineIdx, column: 0))
        let totalLen = await buffer.byteLength
        return min(lineStart + col, totalLen)
    }

    func selectWord(at off: Int) async {
        let lc2 = await buffer.lineColumn(atByteOffset: off)
        guard let rl = lineCache[lc2.line] else { return }
        let s = rl.text
        let lineStart = await buffer.byteOffset(of: LineColumn(line: lc2.line, column: 0))
        let col = off - lineStart
        let utf8 = s.utf8
        guard col >= 0 && col <= utf8.count else { return }
        let clampedCol = min(col, utf8.count)
        let byteIdx = utf8.index(utf8.startIndex, offsetBy: clampedCol)
        guard let strIdx = byteIdx.samePosition(in: s) else { return }

        var lo = strIdx
        var hi = strIdx
        var cur = lo
        while cur > s.startIndex {
            let prev = s.index(before: cur)
            if s[prev].isLetter || s[prev].isNumber || s[prev] == "_" { lo = prev; cur = prev } else { break }
        }
        while hi < s.endIndex {
            if s[hi].isLetter || s[hi].isNumber || s[hi] == "_" { hi = s.index(after: hi) } else { break }
        }

        let loCol = s.utf8.distance(from: s.utf8.startIndex, to: lo.samePosition(in: s.utf8) ?? s.utf8.startIndex)
        let hiCol = s.utf8.distance(from: s.utf8.startIndex, to: hi.samePosition(in: s.utf8) ?? s.utf8.startIndex)
        selection = SelectionModel(anchor: lineStart + loCol, head: lineStart + hiCol)
    }

    func selectLine(at off: Int) async {
        let lc2 = await buffer.lineColumn(atByteOffset: off)
        let lineIdx = lc2.line
        let lineStart = await buffer.byteOffset(of: LineColumn(line: lineIdx, column: 0))
        let lineEnd: Int
        if lineIdx + 1 < cachedLineCount {
            lineEnd = await buffer.byteOffset(of: LineColumn(line: lineIdx + 1, column: 0))
        } else {
            lineEnd = lineStart + (lineCache[lineIdx]?.text.utf8.count ?? 0)
        }
        selection = SelectionModel(anchor: lineStart, head: lineEnd)
    }

    func invalidateSelectionChange(old: SelectionModel) async {
        let newRange = selection.range
        let oldRange = old.range
        let lo = min(newRange.lowerBound, oldRange.lowerBound)
        let hi = max(newRange.upperBound, oldRange.upperBound)
        if lo < hi {
            let loLC = await buffer.lineColumn(atByteOffset: lo)
            let hiLC = await buffer.lineColumn(atByteOffset: hi)
            let y0 = localY(forLine: loLC.line)
            let y1 = localY(forLine: hiLC.line)
            setNeedsDisplay(CaretGeometry.invalidationRect(fromLineY: y0, toLineY: y1, lineHeight: metrics.lineHeight, width: frame.width))
        }
        if let r = caretRect() { setNeedsDisplay(r) }
    }

    override public func keyDown(with event: NSEvent) {
        RKSignpost.event("keyDown")
        interpretKeyEvents([event])
    }

    override public func doCommand(by selector: Selector) {
        if responds(to: selector) {
            super.doCommand(by: selector)
        }
        // Unhandled selectors are intentionally swallowed (no NSBeep on, e.g.,
        // noop: from a dead-key) — never fatalError on input.
    }

    @objc public func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return }
        editingDelegate?.documentView(self, insertText: s, replacing: selection.range)
    }

    @objc public func copy(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let r = self.selection.range
            guard !r.isEmpty else { return }
            guard let s = try? await self.buffer.readString(byteRange: r) else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(s, forType: .string)
        }
    }

    @objc public func cut(_ sender: Any?) {
        let r = selection.range
        guard !r.isEmpty else { return }
        copy(sender)
        editingDelegate?.documentViewDeleteBackward(self)
    }

    public override func insertNewline(_ sender: Any?) { handleNewline() }
    public override func insertTab(_ sender: Any?) { handleTab() }

    override public func moveLeft(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            if !self.selection.isCaret {
                self.selection.collapse(to: self.selection.range.lowerBound)
            } else {
                let newOff = await self.buffer.graphemeStep(fromByteOffset: self.selection.caret, by: -1)
                self.selection.collapse(to: newOff)
            }
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveRight(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            if !self.selection.isCaret {
                self.selection.collapse(to: self.selection.range.upperBound)
            } else {
                let newOff = await self.buffer.graphemeStep(fromByteOffset: self.selection.caret, by: 1)
                self.selection.collapse(to: newOff)
            }
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveUp(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let lc2 = await self.buffer.lineColumn(atByteOffset: self.selection.caret)
            if lc2.line > 0 {
                let newLine = lc2.line - 1
                let newLineStart = await self.buffer.byteOffset(of: LineColumn(line: newLine, column: 0))
                let newLineText = self.lineCache[newLine]?.text ?? ""
                let newCol = min(lc2.column, newLineText.utf8.count)
                self.selection.collapse(to: newLineStart + newCol)
            }
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveDown(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let lc2 = await self.buffer.lineColumn(atByteOffset: self.selection.caret)
            let nextLine = lc2.line + 1
            if nextLine < self.cachedLineCount {
                let newLineStart = await self.buffer.byteOffset(of: LineColumn(line: nextLine, column: 0))
                let newLineText = self.lineCache[nextLine]?.text ?? ""
                let newCol = min(lc2.column, newLineText.utf8.count)
                self.selection.collapse(to: newLineStart + newCol)
            }
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveToBeginningOfLine(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let lc2 = await self.buffer.lineColumn(atByteOffset: self.selection.caret)
            let lineStart = await self.buffer.byteOffset(of: LineColumn(line: lc2.line, column: 0))
            let old = self.selection
            self.selection.collapse(to: lineStart)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveToEndOfLine(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let lc2 = await self.buffer.lineColumn(atByteOffset: self.selection.caret)
            let lineIdx = lc2.line
            let lineText = self.lineCache[lineIdx]?.text ?? ""
            let lineStart = await self.buffer.byteOffset(of: LineColumn(line: lineIdx, column: 0))
            let old = self.selection
            self.selection.collapse(to: lineStart + lineText.utf8.count)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveToBeginningOfDocument(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            self.selection.collapse(to: 0)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveToEndOfDocument(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let len = await self.buffer.byteLength
            self.selection.collapse(to: len)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveWordLeft(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let newOff = await self.buffer.graphemeStep(fromByteOffset: self.selection.caret, by: -1)
            self.selection.collapse(to: newOff)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveWordRight(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let newOff = await self.buffer.graphemeStep(fromByteOffset: self.selection.caret, by: 1)
            self.selection.collapse(to: newOff)
            await self.updateCaretLineCol()
            await self.afterMove(old: old)
        }
    }

    override public func moveLeftAndModifySelection(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let newHead = await self.buffer.graphemeStep(fromByteOffset: self.selection.head, by: -1)
            self.selection.extend(to: newHead)
            await self.updateCaretLineCol()
            await self.invalidateSelectionChange(old: old)
            self.editingDelegate?.documentView(self, selectionDidChange: self.selection)
            self.resetBlink()
        }
    }

    override public func moveRightAndModifySelection(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let newHead = await self.buffer.graphemeStep(fromByteOffset: self.selection.head, by: 1)
            self.selection.extend(to: newHead)
            await self.updateCaretLineCol()
            await self.invalidateSelectionChange(old: old)
            self.editingDelegate?.documentView(self, selectionDidChange: self.selection)
            self.resetBlink()
        }
    }

    override public func selectAll(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let old = self.selection
            let len = await self.buffer.byteLength
            self.selection = SelectionModel(anchor: 0, head: len)
            await self.updateCaretLineCol()
            await self.invalidateSelectionChange(old: old)
            self.editingDelegate?.documentView(self, selectionDidChange: self.selection)
        }
    }

    func afterMove(old: SelectionModel) async {
        await invalidateSelectionChange(old: old)
        resetBlink()
        revealCaret()
        editingDelegate?.documentView(self, selectionDidChange: selection)
    }

    func handleNewline() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let lc2 = await self.buffer.lineColumn(atByteOffset: self.selection.caret)
            let lineText = self.lineCache[lc2.line]?.text ?? ""
            let indenter = Indenter(settings: self.config.indent)
            let insertStr = indenter.autoIndentString(forLine: lineText)
            self.editingDelegate?.documentView(self, insertText: insertStr, replacing: self.selection.range)
        }
    }

    func handleTab() {
        editingDelegate?.documentView(self, insertText: config.indent.unit, replacing: selection.range)
    }

    override public func deleteBackward(_ sender: Any?) {
        editingDelegate?.documentViewDeleteBackward(self)
    }

    override public func deleteForward(_ sender: Any?) {
        editingDelegate?.documentViewDeleteForward(self)
    }

    @objc public func undo(_ sender: Any?) {
        editingDelegate?.documentViewRequestUndo(self)
    }

    @objc public func redo(_ sender: Any?) {
        editingDelegate?.documentViewRequestRedo(self)
    }

    // Switch theme without re-lexing (called when user picks a new appearance).
    public func applyTheme(_ newTheme: Theme) {
        apply(spans: highlightSpans, theme: newTheme)
    }

    /// Live font-size / line-spacing change. Rebuilds the font, metrics, and text attributes,
    /// drops cached CTLines, and re-lays-out. Gutter metrics are synced by the caller.
    public func setPresentation(font: NSFont, lineSpacing: CGFloat) {
        editorFont = font
        metrics = ViewportMetrics(font: font, lineSpacing: lineSpacing)
        textAttrs = [.font: font, .foregroundColor: themeTextColor]
        for rl in lineCache.values { rl.invalidateCTLine() }
        Task { @MainActor [weak self] in await self?.updateFrameSize() }
        setNeedsDisplay(bounds)
    }

    override public func scrollWheel(with event: NSEvent) {
        // ⌘-scroll zooms the font (matches the small-file editor); plain scroll passes through.
        if event.modifierFlags.contains(.command), let zoom = onCommandScroll {
            let dy = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
            if dy != 0 { zoom(dy) }
            return
        }
        super.scrollWheel(with: event)
    }

    // Updates selection, recomputes caret line/col, and redraws caret region.
    public func setCaret(toByteOffset offset: Int) {
        selection.collapse(to: offset)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.updateCaretLineCol()
            self.resetBlink()
            self.revealCaret()
            self.setNeedsDisplay(self.bounds)
        }
    }

    public func handleMutation(byteRange: Range<Int>) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let loLC = await self.buffer.lineColumn(atByteOffset: byteRange.lowerBound)
            for k in self.lineCache.keys where k >= loLC.line { self.lineCache.removeValue(forKey: k) }
            for k in self.lineStartOffsets.keys where k >= loLC.line { self.lineStartOffsets.removeValue(forKey: k) }
            await self.updateFrameSize()
            self.setNeedsDisplay(self.bounds)
            self.ensureVisibleLinesLoaded()
        }
    }
}

extension DocumentView: HighlightSink {
    public func apply(spans: [HighlightSpan], theme: Theme) {
        self.highlightSpans = spans
        self.theme = theme
        // Refresh base text color from the new theme (high-contrast) and invalidate CTLine caches.
        textAttrs = [.font: editorFont, .foregroundColor: themeTextColor]
        for rl in lineCache.values { rl.invalidateCTLine() }
        setNeedsDisplay(bounds)
    }
}
