//
//  MinimapView.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import Combine
import OSLog
import SyntaxParsers

private extension Logger {
    /// Lifecycle breadcrumbs for the minimap. `.notice` so they persist in `log show`
    /// (visible in Console / `log show`, not just live streaming).
    static let minimap = Logger(subsystem: "com.coteditor.CotEditor", category: "minimap")
}

// MARK: - MinimapView

/// A VS Code–style minimap: a scaled-down, block-rendered overview of the whole document,
/// drawn on the right edge of the editor. Mirrors `LineNumberView` construction and
/// observation patterns.
@MainActor final class MinimapView: NSView {

    // MARK: - Eligibility thresholds (private constants — easy to tune)

    private static let maxByteSize: Int = 20 * 1_024 * 1_024  // C1: 20 MB
    private static let maxLineCount: Int = 200_000              // C1: 200 000 lines
    /// C0: same cutoff as `SyntaxController.maximumHighlightLength`. Above this the document
    /// is "large": syntax highlighting is already off, so the minimap turns off too.
    private static let largeDocumentThreshold: Int = 4_000_000  // C0: 4 M characters
    private static let maxReplacementCharRatio: Double = 0.01  // C3: 1 % U+FFFD
    private static let minifiedAvgLineLength: Int = 5_000      // C4: avg line > 5 000 chars
    private static let minifiedMinLines: Int = 5               // C4: < 5 lines with large size
    private static let minifiedMinBytes: Int = 1 * 1_024 * 1_024  // C4: 1 MB threshold for tiny-line check
    private static let minEditorWidth: CGFloat = 400           // C5: remaining text width

    // MARK: - Title-label appearance

    private static let labelFontSize: CGFloat = 9
    private static let labelHeight: CGFloat = 12
    private static let labelInset: CGFloat = 3

    // MARK: - Per-line color run (used for block rendering)

    private struct ColorRun {
        var startColumn: Int   // character index within line (0-based)
        var length: Int
        var color: NSColor
    }

    private struct LineRun {
        var colorRuns: [ColorRun]
    }

    // MARK: - Public API

    /// Master on/off gate from user preference. `didSet` → `updateVisibility()`.
    var isEnabled: Bool = false {
        didSet { updateVisibility() }
    }

    /// Width of the minimap strip. `didSet` updates the width constraint and re-renders.
    var minimapWidth: CGFloat = 80 {
        didSet {
            widthConstraint?.constant = minimapWidth
            invalidateOverview()
        }
    }

    /// When `true`, render actual glyphs instead of blocks.
    /// Block mode is the default and the only fully-implemented mode.
    var rendersText: Bool = false {
        didSet { invalidateOverview() }
        // TODO: Implement character-mode rendering: apply a CGAffineTransform scale to
        // a CGContext and ask layoutManager to draw glyphs for the full document range.
        // Currently falls back to block rendering regardless of this flag.
    }

    /// Master on/off gate for the Xcode-style title overlay (symbol/section labels).
    var showsTitles: Bool = true {
        didSet {
            guard showsTitles != oldValue else { return }
            recomputeLabelLayout()
            needsDisplay = true
        }
    }

    /// Parsed document outline (function / class / heading / MARK titles). Drawn as labels over
    /// the overview, like Xcode's minimap. Fed from `SyntaxController.outlineItems`.
    var outlineItems: [OutlineItem] = [] {
        didSet {
            recomputeLabelLayout()
            needsDisplay = true
        }
    }

    // MARK: - Private Properties

    private weak var textView: EditorTextView?

    /// The NSLayoutConstraint controlling our width (activated once in init).
    private var widthConstraint: NSLayoutConstraint?

    /// Cached offscreen block-render of the whole document.
    private var overviewImage: NSImage?

    /// Backing scale factor used when the overview was last rendered.
    private var overviewBackingScale: CGFloat = 1

    /// Combine observers – mirrors `textViewObservers` in `LineNumberView`.
    private var textViewObservers: Set<AnyCancellable> = []

    /// Scroll-position observer, kept in its own slot so re-attaching (on every
    /// `viewDidMoveToWindow`) replaces rather than stacks the subscription.
    private var scrollObservers: Set<AnyCancellable> = []

    /// Cached line count, refreshed only when the overview is rebuilt, so `draw(_:)`
    /// (called on every scroll) never walks the whole document.
    private var cachedLineCount: Int = 1

    /// UTF-16 start offset of each line, refreshed with the overview. Maps an outline item's
    /// character location to a line index (binary search) without re-walking the document on draw.
    private var lineStartOffsets: [Int] = []

    /// Pre-laid-out title labels (rect + attributed string), recomputed only when the outline,
    /// geometry, or line offsets change — `draw(_:)` just blits them on every scroll.
    private var preparedLabels: [(rect: NSRect, text: NSAttributedString)] = []

    /// Debouncer for edit-triggered regeneration (~150 ms). Set up in `init` (not `lazy`)
    /// so `deinit` never triggers a first-time initialization that would try to form a
    /// weak reference to an already-deallocating view (which traps).
    private var editDebouncer: Debouncer!

    /// Debouncer for live-resize regeneration (~100 ms). See `editDebouncer`.
    private var resizeDebouncer: Debouncer!

    /// Cached document-level eligibility verdict (everything except C5).
    private var documentIsEligible: Bool = false

    // Hover tracking
    private var trackingArea: NSTrackingArea?
    private var hoveredY: CGFloat?

    // MARK: - Lifecycle

    init(textView: EditorTextView) {

        self.textView = textView

        super.init(frame: .zero)

        // Create the debouncers now (not lazily) so `deinit` can cancel them safely
        // without ever triggering a first-time init on a deallocating view.
        self.editDebouncer = Debouncer(delay: .milliseconds(150)) { [weak self] in
            self?.recomputeEligibilityAndInvalidate()
        }
        self.resizeDebouncer = Debouncer(delay: .milliseconds(100)) { [weak self] in
            self?.recomputeEligibilityAndInvalidate()
        }

        // Own width constraint so the stack view can collapse us when hidden.
        translatesAutoresizingMaskIntoConstraints = false
        let wc = widthAnchor.constraint(equalToConstant: minimapWidth)
        wc.isActive = true
        widthConstraint = wc

        observeTextView(textView)
        updateVisibility()

        Logger.minimap.notice("MinimapView init")
    }


    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }


    isolated deinit {
        Logger.minimap.notice("MinimapView deinit begin")
        editDebouncer?.cancel()
        resizeDebouncer?.cancel()
        Logger.minimap.notice("MinimapView deinit end")
    }

    // MARK: - View Lifecycle

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingArea()
        attachScrollObserver()
        recomputeEligibilityAndInvalidate()
    }


    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // Re-evaluate C5 immediately; debounce the full re-render.
        updateVisibility()
        // Labels depend on width/height — relay them now so they track live resize snappily;
        // the debounced overview rebuild refreshes line offsets afterwards.
        recomputeLabelLayout()
        resizeDebouncer.schedule()
    }


    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        resizeDebouncer.fire()
    }


    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateTrackingArea()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {

        guard let theme = textView?.theme else {
            super.draw(dirtyRect)
            return
        }

        let bounds = self.bounds

        // --- Background ---
        let bg = minimapBackground(for: theme)
        bg.setFill()
        bounds.fill()

        // --- Cached overview image ---
        if let img = overviewImage {
            img.draw(in: bounds,
                     from: .zero,
                     operation: .sourceOver,
                     fraction: 1.0,
                     respectFlipped: true,
                     hints: nil)
        }

        // --- Viewport overlay (cheap — redrawn on every scroll) ---
        drawViewportOverlay(theme: theme, in: bounds)

        // --- Title labels (Xcode-style symbol/section overlay) ---
        drawTitleLabels(theme: theme)

        // --- Hover band ---
        if let hy = hoveredY {
            let rowH = effectiveRowHeight(viewHeight: bounds.height)
            let bandRect = NSRect(x: 0, y: hy - rowH / 2, width: bounds.width, height: rowH)
            theme.effectiveAccentColor.withAlphaComponent(0.08).setFill()
            bandRect.fill()
        }
    }


    // MARK: - Public API

    /// Regenerates the cached overview image. Call on theme/font change or externally.
    func invalidateOverview() {
        overviewImage = nil
        rebuildOverviewImage()
        needsDisplay = true
    }

    // MARK: - Visibility

    /// Sets `isHidden` based on both gates (preference + eligibility).
    func updateVisibility() {
        // Only show a scroll affordance at all when the content is taller than the
        // visible editor area; if everything fits, show neither minimap nor scrollbar.
        let overflows = contentOverflows
        let visible = isEnabled && isEligible && overflows
        widthConstraint?.constant = visible ? minimapWidth : 0
        isHidden = !visible
        // The minimap doubles as the scroll indicator, so show the editor's vertical
        // scrollbar only when the content overflows AND the minimap is not displayed.
        textView?.enclosingScrollView?.hasVerticalScroller = overflows && !visible
        if visible && overviewImage == nil {
            rebuildOverviewImage()
        }
    }

    /// Whether the document content is taller than the visible editor area (i.e. scrollable).
    private var contentOverflows: Bool {
        guard let textView, let scrollView = textView.enclosingScrollView else { return false }
        // Large documents always overflow; skip the layout query (the minimap is
        // disabled for them anyway, and forcing layout would be expensive).
        if (textView.textStorage?.length ?? 0) > Self.largeDocumentThreshold { return true }
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer
        else { return false }
        layoutManager.ensureLayout(for: container)
        let textHeight = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
        return textHeight > scrollView.contentView.bounds.height + 1
    }

    // MARK: - Eligibility

    /// Full eligibility check: `true` only when both the document-level verdict
    /// and the geometry check (C5) pass.
    private var isEligible: Bool {
        documentIsEligible && geometryIsEligible
    }

    /// C5: the remaining editor pane width must be ≥ 400 pt.
    private var geometryIsEligible: Bool {
        guard let scrollView = textView?.enclosingScrollView else { return false }
        let availableWidth = scrollView.frame.width + (isHidden ? 0 : minimapWidth)
        return availableWidth - minimapWidth >= Self.minEditorWidth
    }

    /// Recomputes document-level eligibility (C1–C4, C6–C7) and triggers a visibility + re-render update.
    private func recomputeEligibilityAndInvalidate() {
        documentIsEligible = computeDocumentEligibility()
        updateVisibility()
        if !isHidden {
            rebuildOverviewImage()
            needsDisplay = true
        }
    }

    /// Computes the document-level eligibility gates C1–C4, C6–C7. Does NOT include C5 (geometry).
    private func computeDocumentEligibility() -> Bool {
        guard
            let textView,
            let textStorage = textView.textStorage,
            let layoutManager = textView.layoutManager
        else { return false }  // C7: no layout yet

        let string = textStorage.string
        let charCount = string.utf16.count

        // C0: large document — syntax highlighting is already disabled at this size, so the
        // minimap (which scans the whole document to render) turns off too to save memory/CPU.
        guard charCount <= Self.largeDocumentThreshold else {
            Logger.minimap.notice("minimap disabled: large document (\(charCount, privacy: .public) chars > \(Self.largeDocumentThreshold, privacy: .public))")
            return false
        }

        // C6: empty / whitespace-only
        guard !string.allSatisfy(\.isWhitespace) else { return false }

        // Approximate byte size via UTF-8 encoding length
        let byteSize = string.utf8.count

        // C1: file too large by bytes
        guard byteSize <= Self.maxByteSize else { return false }

        // C1: file too large by line count
        let lineCount = string.components(separatedBy: .newlines).count
        guard lineCount <= Self.maxLineCount else { return false }

        // C2: NUL bytes
        guard !string.contains("\0") else { return false }

        // C3: > 1% replacement characters
        if charCount > 0 {
            let replacementCount = string.unicodeScalars.filter { $0.value == 0xFFFD }.count
            let ratio = Double(replacementCount) / Double(charCount)
            guard ratio <= Self.maxReplacementCharRatio else { return false }
        }

        // C4: minified — avg line length > 5000, or < 5 lines + > 1 MB
        if lineCount > 0 {
            let avgLineLen = charCount / max(lineCount, 1)
            if avgLineLen > Self.minifiedAvgLineLength { return false }
        }
        if lineCount < Self.minifiedMinLines && byteSize > Self.minifiedMinBytes { return false }

        // C7: treat "layoutManager has no laid-out glyphs for a non-empty doc" as ineligible
        // (avoids flashing a blank map on first open of large files)
        if charCount > 0 && layoutManager.numberOfGlyphs == 0 { return false }

        return true
    }

    // MARK: - Overview Image Rendering

    /// Builds and caches the offscreen block-render of the whole document.
    /// All TextKit reads happen on the main thread. Rendering into NSImage also
    /// stays on main — keeping this simple and Swift 6–safe.
    private func rebuildOverviewImage() {

        guard
            !isHidden,
            let textView,
            let textStorage = textView.textStorage,
            let theme = textView.theme
        else { return }

        let viewBounds = bounds
        guard viewBounds.width > 0, viewBounds.height > 0 else { return }

        let string = textStorage.string
        guard !string.isEmpty else {
            overviewImage = nil
            return
        }

        // Backing scale for Retina crispness.
        let scale = window?.backingScaleFactor ?? 1.0
        overviewBackingScale = scale

        let imageWidth = viewBounds.width
        let imageHeight = viewBounds.height

        // --- Snapshot per-line color runs on main ---
        let lineRuns = extractLineRuns(string: string, textStorage: textStorage, theme: theme)
        let lineCount = lineRuns.count
        self.cachedLineCount = max(1, lineCount)

        guard lineCount > 0 else {
            overviewImage = nil
            return
        }

        // rowHeight: clamp to [1.0, 4.0]
        let rawRowHeight = imageHeight / CGFloat(lineCount)
        let rowHeight = max(1.0, min(4.0, rawRowHeight))

        // Fixed char-cell width: minimapWidth / 120 columns
        let charCellWidth = imageWidth / 120.0

        // Cap work on very large files: above 50 000 lines, note density capping.
        // NOTE(density-cap): lines above 50 000 render at rowHeight=1; runs are sampled
        // every Nth line to keep the single pass bounded.
        let densityCap = 50_000
        let step = lineCount > densityCap ? max(1, lineCount / densityCap) : 1

        // Use lockFocus/unlockFocus (NOT NSImage(size:flipped:drawingHandler:) —
        // that closure is non-Sendable and would cause Swift 6 concurrency errors).
        let pixelSize = NSSize(width: imageWidth * scale, height: imageHeight * scale)
        let image = NSImage(size: pixelSize)
        image.lockFocus()

        guard let ctx = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return
        }

        // Scale up to pixel coords.
        ctx.scaleBy(x: scale, y: scale)

        // NSImage has a flipped coordinate system by default when using lockFocus on macOS:
        // origin is bottom-left. We want top-down (line 0 at y=0 visually top),
        // so we flip the CTM.
        ctx.translateBy(x: 0, y: imageHeight)
        ctx.scaleBy(x: 1, y: -1)

        // Draw background (transparent — the view's draw(_:) fills the bg).
        ctx.clear(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))

        for (i, lineRun) in lineRuns.enumerated() {
            // Apply density step: only render every `step`th line on huge docs.
            guard i % step == 0 else { continue }

            let y = CGFloat(i) * rowHeight

            for run in lineRun.colorRuns {
                let x = CGFloat(run.startColumn) * charCellWidth
                let w = max(1.0, CGFloat(run.length) * charCellWidth)
                let rect = CGRect(x: x, y: y, width: min(w, imageWidth - x), height: max(rowHeight - 0.5, 0.5))

                ctx.setFillColor(run.color.withAlphaComponent(0.85).cgColor)
                ctx.fill(rect)
            }
        }

        image.unlockFocus()

        overviewImage = image

        // line offsets & geometry are now current — re-lay the title labels against them
        recomputeLabelLayout()
    }

    /// Extracts per-line color runs from textStorage. Called on main thread only.
    private func extractLineRuns(string: String, textStorage: NSTextStorage, theme: Theme) -> [LineRun] {

        var result: [LineRun] = []
        var starts: [Int] = []

        let nsString = string as NSString
        let fullRange = NSRange(location: 0, length: nsString.length)

        var lineStart = 0

        while lineStart <= nsString.length {
            starts.append(lineStart)
            var lineEnd = 0
            var contentsEnd = 0
            nsString.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))

            let lineRange = NSRange(location: lineStart, length: contentsEnd - lineStart)
            var runs: [ColorRun] = []

            if lineRange.length > 0 {
                // Walk attribute runs in the line range to extract foreground color + whitespace gaps.
                let clampedRange = NSIntersectionRange(lineRange, fullRange)
                if clampedRange.length > 0 {
                    textStorage.enumerateAttribute(.foregroundColor, in: clampedRange, options: []) { value, attrRange, _ in
                        let color = (value as? NSColor) ?? theme.text.color

                        // Compute column offset relative to line start.
                        let lineString = nsString.substring(with: lineRange)
                        let localStart = attrRange.location - lineRange.location
                        let localEnd = min(localStart + attrRange.length, lineRange.length)
                        guard localEnd > localStart else { return }

                        // Split the run into a leading-whitespace gap + non-whitespace block.
                        let runSubstring = (lineString as NSString).substring(with: NSRange(location: localStart, length: localEnd - localStart))
                        var wsCount = 0
                        for ch in runSubstring {
                            if ch.isWhitespace { wsCount += 1 } else { break }
                        }
                        let nonWsStart = localStart + wsCount
                        let nonWsLength = (localEnd - localStart) - wsCount
                        guard nonWsLength > 0 else { return }

                        runs.append(ColorRun(startColumn: nonWsStart, length: nonWsLength, color: color))
                    }
                }
            }

            result.append(LineRun(colorRuns: runs))

            if lineEnd == lineStart { break }  // guard against zero-length terminal newline loop
            lineStart = lineEnd
        }

        self.lineStartOffsets = starts

        return result
    }

    // MARK: - Viewport Overlay

    private func drawViewportOverlay(theme: Theme, in bounds: CGRect) {

        guard
            let textView,
            let scrollView = textView.enclosingScrollView
        else { return }

        let clipView = scrollView.contentView
        let contentBounds = clipView.bounds
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        let viewHeight = bounds.height
        let contentHeight = minimapContentHeight

        guard documentHeight > 0, contentHeight > 0 else { return }

        // Map the scroll position into the region the blocks actually occupy (`contentHeight`),
        // not the full strip — otherwise on short documents the indicator roams blank space.
        let ratio = contentHeight / documentHeight
        let indicatorH = max(contentBounds.height * ratio, 2)
        // The view is non-flipped (origin bottom-left) but the overview is drawn line-0-at-top.
        // Map the scrolled offset (measured from the document top) to a top-anchored rect.
        let indicatorYFromTop = contentBounds.origin.y * ratio
        let indicatorRect = NSRect(x: 0, y: viewHeight - indicatorYFromTop - indicatorH, width: bounds.width, height: indicatorH)

        // Translucent fill
        theme.effectiveAccentColor.withAlphaComponent(0.12).setFill()
        indicatorRect.fill()

        // 1px border
        theme.effectiveAccentColor.withAlphaComponent(0.20).setStroke()
        NSBezierPath(rect: indicatorRect).stroke()
    }

    // MARK: - Helpers

    /// Returns the effective row height given the current view height and the cached line count.
    /// Reads `cachedLineCount` (refreshed on overview rebuild) so this stays O(1) on every scroll/draw.
    private func effectiveRowHeight(viewHeight: CGFloat) -> CGFloat {
        max(1.0, min(4.0, viewHeight / CGFloat(max(1, cachedLineCount))))
    }

    /// The pixel height actually occupied by the rendered overview, top-anchored.
    ///
    /// Rows are clamped to `[1, 4]`px, so a short document fills only the top of the strip and
    /// leaves blank space below. The viewport overlay and click mapping map against *this* height
    /// (not the full strip) so the indicator and click targets stay aligned with the drawn blocks.
    private var minimapContentHeight: CGFloat {
        let rowH = effectiveRowHeight(viewHeight: bounds.height)
        return min(bounds.height, CGFloat(max(1, cachedLineCount)) * rowH)
    }

    /// Returns the minimap background: theme bg blended ~6% toward opposite luminance.
    private func minimapBackground(for theme: Theme) -> NSColor {
        let bg = theme.background.color
        let blend: NSColor = theme.isDarkTheme ? .white : .black
        return bg.blended(withFraction: 0.06, of: blend) ?? bg
    }

    // MARK: - Title Labels

    /// Maps a UTF-16 character location to its 0-based line index via binary search over
    /// `lineStartOffsets` (the largest line start that is ≤ `location`).
    private func lineIndex(for location: Int) -> Int {
        let offsets = self.lineStartOffsets
        guard let first = offsets.first, location > first else { return 0 }

        var low = 0
        var high = offsets.count - 1
        var result = 0
        while low <= high {
            let mid = (low + high) / 2
            if offsets[mid] <= location {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    /// Lays out the outline titles into drawable labels (rect + attributed string), de-overlapping
    /// vertically so dense files stay readable. Recomputed only when the outline, geometry, or line
    /// offsets change; `draw(_:)` then just blits the cached result on every scroll.
    private func recomputeLabelLayout() {

        self.preparedLabels = []

        guard
            self.showsTitles,
            self.isEnabled,
            !self.isHidden,
            !self.outlineItems.isEmpty,
            !self.lineStartOffsets.isEmpty,
            let theme = self.textView?.theme
        else { return }

        let viewBounds = self.bounds
        let maxWidth = viewBounds.width - Self.labelInset * 2
        guard maxWidth > 8, viewBounds.height > 0 else { return }

        let rowHeight = self.effectiveRowHeight(viewHeight: viewBounds.height)
        let minSpacing = Self.labelHeight + 1

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        let textColor = theme.text.color.withAlphaComponent(0.92)

        var lastCenterFromTop = -CGFloat.greatestFiniteMagnitude

        for item in self.outlineItems.sorted(by: { $0.range.location < $1.range.location }) {
            guard !item.isSeparator else { continue }
            let title = item.title.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }

            let line = self.lineIndex(for: item.range.location)
            let centerFromTop = (CGFloat(line) + 0.5) * rowHeight
            guard centerFromTop - lastCenterFromTop >= minSpacing else { continue }  // de-overlap
            lastCenterFromTop = centerFromTop

            let weight: NSFont.Weight = item.style.contains(.bold) ? .semibold : .regular
            let attributed = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: Self.labelFontSize, weight: weight),
                .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ])

            // The view is non-flipped (y grows upward); the overview is line-0-at-top. Convert the
            // line's center distance-from-top into a bottom-anchored rect.
            let viewYCenter = viewBounds.height - centerFromTop
            let rect = NSRect(x: Self.labelInset,
                              y: viewYCenter - Self.labelHeight / 2,
                              width: maxWidth,
                              height: Self.labelHeight)
            self.preparedLabels.append((rect: rect, text: attributed))
        }
    }

    /// Draws the cached title labels: a translucent pill for legibility, then the (truncated) text.
    private func drawTitleLabels(theme: Theme) {

        guard self.showsTitles, !self.preparedLabels.isEmpty else { return }

        let pill = self.minimapBackground(for: theme).withAlphaComponent(0.78)
        for label in self.preparedLabels {
            pill.setFill()
            NSBezierPath(roundedRect: label.rect.insetBy(dx: -2, dy: -0.5), xRadius: 2.5, yRadius: 2.5).fill()
            label.text.draw(in: label.rect)
        }
    }

    // MARK: - Scroll Conversion

    /// Converts a minimap Y coordinate to a document Y coordinate.
    private func documentY(for minimapY: CGFloat) -> CGFloat {
        guard let textView,
              let scrollView = textView.enclosingScrollView else { return 0 }
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        let contentHeight = minimapContentHeight
        guard contentHeight > 0 else { return 0 }
        // Non-flipped view (y=0 at bottom) → invert so the strip top maps to the document top.
        // Map within the occupied block region; clicks in the blank area below clamp to the end.
        let yFromTop = max(0, min(bounds.height - minimapY, contentHeight))
        return yFromTop / contentHeight * documentHeight
    }

    /// Scrolls the text view so that `docY` is vertically centered in the visible area.
    /// `animated` is used for discrete clicks; dragging/scrubbing scrolls immediately for a 1:1 feel.
    private func scrollEditor(toCenterDocY docY: CGFloat, animated: Bool) {
        guard let textView,
              let scrollView = textView.enclosingScrollView else { return }
        let visibleHeight = scrollView.contentView.bounds.height
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        let targetY = max(0, min(docY - visibleHeight / 2, documentHeight - visibleHeight))
        let origin = NSPoint(x: 0, y: targetY)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.allowsImplicitAnimation = true
                scrollView.contentView.animator().setBoundsOrigin(origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        } else {
            scrollView.contentView.setBoundsOrigin(origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    // MARK: - Observers

    /// Called once from `init`. Registers text/attribute observers that don't require
    /// `enclosingScrollView` to be attached yet. Scroll-position observation is wired
    /// separately in `attachScrollObserver()`, called from `viewDidMoveToWindow`.
    private func observeTextView(_ textView: EditorTextView) {

        textViewObservers = [

            // Text edited → debounce → recompute eligibility + regenerate.
            NotificationCenter.default.publisher(for: NSText.didChangeNotification,
                                                  object: textView)
                .sink { [weak self] _ in self?.editDebouncer.schedule() },

            // Frame change (e.g. font change reflows layout) → re-render.
            NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification,
                                                  object: textView)
                .sink { [weak self] _ in self?.editDebouncer.schedule() },

            // textStorage processed edits (covers syntax-highlight color changes).
            NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification,
                                                  object: textView.textStorage)
                .map { $0.object as! NSTextStorage }
                .filter { $0.editedMask.contains(.editedAttributes) }
                .sink { [weak self] _ in self?.editDebouncer.schedule() },
        ]
    }

    /// Wires the scroll-position observer once the view is in the window hierarchy
    /// (so `enclosingScrollView` is available). Idempotent — safe to call multiple times.
    private func attachScrollObserver() {
        guard let scrollView = textView?.enclosingScrollView else { return }

        // Enable scroll + resize notifications.
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.postsFrameChangedNotifications = true

        // Reassign the whole set so a re-attach cancels and replaces the previous
        // subscriptions instead of accumulating duplicates.
        scrollObservers = [
            // Scroll position changed → redraw the viewport overlay.
            NotificationCenter.default
                .publisher(for: NSView.boundsDidChangeNotification, object: scrollView.contentView)
                .sink { [weak self] _ in self?.needsDisplay = true },

            // Editor pane resized (window / split resize) → the visible height changed, so the
            // content may have crossed the overflow boundary; re-evaluate minimap + scrollbar.
            NotificationCenter.default
                .publisher(for: NSView.frameDidChangeNotification, object: scrollView)
                .sink { [weak self] _ in self?.updateVisibility() },
        ]
    }
}

// MARK: - Mouse Handling

extension MinimapView {

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        scrollEditor(toCenterDocY: documentY(for: y), animated: true)
    }

    override func mouseDragged(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        scrollEditor(toCenterDocY: documentY(for: y), animated: false)
    }

    override func mouseMoved(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        hoveredY = y
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoveredY = nil
        needsDisplay = true
    }

    /// Forward scroll wheel events to the editor scroll view so the document scrolls,
    /// not the minimap independently.
    override func scrollWheel(with event: NSEvent) {
        textView?.enclosingScrollView?.scrollWheel(with: event)
    }

    // MARK: - Tracking Area

    private func updateTrackingArea() {
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }
}
