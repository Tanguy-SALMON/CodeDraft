//
//  LargeTextView.swift
//  RenderKit — huge-file read-only viewer (clean-room)
//
//  A windowed, read-only text viewer for very large documents. Only the
//  visible line range (plus a small overdraw margin) is ever fetched from
//  the DocumentBuffer and kept in an evicting per-line cache. Selectable
//  and copyable; no editing, no syntax highlighting.
//

import AppKit
import BufferKit

// MARK: - Position

/// A 0-based (line, column) text position, ordered document-wise.
private struct TextPos: Comparable, Equatable {
    var line: Int
    var col: Int
    static func < (a: TextPos, b: TextPos) -> Bool {
        a.line != b.line ? a.line < b.line : a.col < b.col
    }
}

// MARK: - LargeTextView

public final class LargeTextView: NSView {

    // MARK: Public API

    public var onSelectionChange: ((Int, Int) -> Void)?

    public init(buffer: DocumentBuffer, font: NSFont, dark: Bool) {
        self.buffer = buffer
        self.font = font
        self.backgroundColor = dark ? NSColor(white: 0.08, alpha: 1) : .white
        self.foregroundColor = dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.1, alpha: 1)
        self.caretColor = .systemBlue
        self.selectionColor = NSColor.systemBlue.withAlphaComponent(0.4)
        super.init(frame: .zero)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func applyColors(background: NSColor, foreground: NSColor, caret: NSColor, selection: NSColor) {
        backgroundColor = background
        foregroundColor = foreground
        caretColor = caret
        selectionColor = selection
        scrollView.backgroundColor = background
        canvas.needsDisplay = true
    }

    public func applyFont(_ font: NSFont) {
        self.font = font
        widthCache.removeAll()
        measuredWidth = 0
        rebuildGeometry()
        fetchGeneration &+= 1
        pendingLines.removeAll()
        fetchVisibleLines()
        canvas.needsDisplay = true
    }

    public func setCaretColor(_ c: NSColor) {
        caretColor = c
        canvas.needsDisplay = true
    }

    /// 1-based (line, column) of the caret.
    public var selection: (line: Int, column: Int) {
        (caretPos.line + 1, caretPos.col + 1)
    }

    public func focusView() {
        window?.makeFirstResponder(canvas)
    }

    /// Drop the cache for the visible window and re-fetch (e.g. after the
    /// buffer finished indexing and lineCount changed).
    public func reload() {
        fetchGeneration &+= 1
        pendingLines.removeAll()
        lineCache.removeAll()
        widthCache.removeAll()
        refreshLineCount()
        canvas.needsDisplay = true
    }

    /// DocumentBuffer is an actor: hop over for the line count, then rebuild
    /// geometry and fetch on the main actor.
    private func refreshLineCount() {
        Task { [weak self] in
            guard let self else { return }
            let count = await self.buffer.lineCount
            if count != self.knownLineCount {
                self.knownLineCount = count
                self.rebuildGeometry()
            }
            self.fetchVisibleLines()
        }
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        updateCanvasFrame()
        fetchVisibleLines()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startCaretBlink()
            fetchVisibleLines()
        } else {
            blinkTimer?.invalidate()
            blinkTimer = nil
        }
    }

    // MARK: Internals shared with the canvas

    fileprivate let buffer: DocumentBuffer
    fileprivate var font: NSFont
    fileprivate var backgroundColor: NSColor
    fileprivate var foregroundColor: NSColor
    fileprivate var caretColor: NSColor
    fileprivate var selectionColor: NSColor

    fileprivate let leadingInset: CGFloat = 6
    fileprivate let overdraw = 8

    fileprivate var geometry = LargeLineGeometry(lineCount: 0, lineHeight: 14)
    fileprivate var lineCache: [Int: String] = [:]
    fileprivate var widthCache: [Int: CGFloat] = [:]

    fileprivate var anchorPos = TextPos(line: 0, col: 0)
    fileprivate var caretPos = TextPos(line: 0, col: 0)
    fileprivate var caretVisible = true

    private let scrollView = NSScrollView()
    private let canvas = LargeTextCanvas()
    private var pendingLines = Set<Int>()
    private var knownLineCount = 0
    private var fetchGeneration: UInt64 = 0
    private var measuredWidth: CGFloat = 0
    private var blinkTimer: Timer?

    fileprivate var lineHeight: CGFloat {
        ceil(font.ascender - font.descender + font.leading) + 2
    }

    fileprivate var clipBounds: NSRect { scrollView.contentView.bounds }

    // MARK: Setup

    private func setUp() {
        canvas.owner = self
        canvas.wantsLayer = true

        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = backgroundColor
        scrollView.contentView.postsBoundsChangedNotifications = true
        addSubview(scrollView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipBoundsChanged(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView)

        rebuildGeometry()
        refreshLineCount()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        blinkTimer?.invalidate()
    }

    @objc private func clipBoundsChanged(_ note: Notification) {
        fetchVisibleLines()
        canvas.needsDisplay = true
    }

    private func rebuildGeometry() {
        geometry = LargeLineGeometry(lineCount: knownLineCount, lineHeight: lineHeight)
        updateCanvasFrame()
    }

    private func updateCanvasFrame() {
        let width = max(measuredWidth, clipBounds.width)
        let newSize = NSSize(width: width, height: geometry.frameHeight)
        if canvas.frame.size != newSize {
            canvas.frame = NSRect(origin: .zero, size: newSize)
        }
    }

    // MARK: Windowed fetch

    fileprivate func fetchVisibleLines() {
        guard knownLineCount > 0 else { return }
        if geometry.lineCount != knownLineCount { rebuildGeometry() }

        let clip = clipBounds
        let (range, _) = geometry.layout(clipOriginY: clip.origin.y,
                                         clipHeight: clip.height,
                                         overdraw: overdraw)
        let missing = range.filter { lineCache[$0] == nil && !pendingLines.contains($0) }
        guard let lo = missing.min(), let hi = missing.max() else {
            evictDistantLines(around: range)
            return
        }

        let fetchRange = lo..<(hi + 1)
        pendingLines.formUnion(fetchRange)
        let generation = fetchGeneration

        Task { [weak self] in
            guard let self else { return }
            let latestCount = await self.buffer.lineCount
            let text = try? await self.buffer.readStringForLines(fetchRange)

            guard generation == self.fetchGeneration else { return }
            self.pendingLines.subtract(fetchRange)
            if latestCount != self.knownLineCount {
                self.knownLineCount = latestCount
                self.rebuildGeometry()
            }
            guard let text else { return }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (offset, line) in lines.enumerated() where offset < fetchRange.count {
                self.lineCache[fetchRange.lowerBound + offset] = String(line)
            }
            self.evictDistantLines(around: fetchRange)
            self.canvas.needsDisplay = true
        }
    }

    private func evictDistantLines(around window: Range<Int>) {
        let keepLo = window.lowerBound - 200
        let keepHi = window.upperBound + 200
        guard lineCache.count > (keepHi - keepLo) else { return }
        for key in lineCache.keys where key < keepLo || key > keepHi {
            lineCache.removeValue(forKey: key)
            widthCache.removeValue(forKey: key)
        }
    }

    // MARK: Drawing (called by the canvas)

    fileprivate func drawCanvas(in dirtyRect: NSRect) {
        backgroundColor.setFill()
        dirtyRect.fill()

        guard geometry.lineCount > 0 else { return }

        let clip = clipBounds
        let (range, firstLineY) = geometry.layout(clipOriginY: clip.origin.y,
                                                  clipHeight: clip.height,
                                                  overdraw: overdraw)
        guard !range.isEmpty else { return }

        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foregroundColor,
        ]
        let selectedTextColor = contrastColor(againstSelectionOver: backgroundColor)
        let selectedAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: selectedTextColor,
        ]
        let (selStart, selEnd) = orderedSelection()
        let hasSelection = selStart != selEnd
        var widestSeen = measuredWidth

        for line in range {
            let y = lineY(for: line, in: range, firstLineY: firstLineY)
            let text = lineCache[line] ?? ""
            guard !text.isEmpty || hasSelection else { continue }

            // Selection band + inverted substring.
            if hasSelection, line >= selStart.line, line <= selEnd.line {
                let charCount = text.count
                let startCol = line == selStart.line ? min(selStart.col, charCount) : 0
                let endCol = line == selEnd.line ? min(selEnd.col, charCount) : charCount
                if startCol < endCol || line < selEnd.line {
                    let x0 = leadingInset + width(ofPrefix: startCol, in: text)
                    var x1 = leadingInset + width(ofPrefix: endCol, in: text)
                    if line < selEnd.line { x1 += width(of: " ") }  // show the newline
                    let band = NSRect(x: x0, y: y, width: max(2, x1 - x0), height: lineHeight)
                    selectionColor.setFill()
                    band.fill()

                    // Full line in normal color, then the selected slice inverted.
                    NSAttributedString(string: text, attributes: textAttributes)
                        .draw(at: NSPoint(x: leadingInset, y: y))
                    if startCol < endCol {
                        let slice = String(text.dropFirst(startCol).prefix(endCol - startCol))
                        NSAttributedString(string: slice, attributes: selectedAttributes)
                            .draw(at: NSPoint(x: x0, y: y))
                    }
                } else {
                    NSAttributedString(string: text, attributes: textAttributes)
                        .draw(at: NSPoint(x: leadingInset, y: y))
                }
            } else if !text.isEmpty {
                NSAttributedString(string: text, attributes: textAttributes)
                    .draw(at: NSPoint(x: leadingInset, y: y))
            }

            let lineWidth = cachedWidth(of: line, text: text) + leadingInset * 2
            if lineWidth > widestSeen { widestSeen = lineWidth }
        }

        // Caret (hidden while a selection exists).
        if !hasSelection, caretVisible, range.contains(caretPos.line) {
            let y = lineY(for: caretPos.line, in: range, firstLineY: firstLineY)
            let text = lineCache[caretPos.line] ?? ""
            let x = leadingInset + width(ofPrefix: min(caretPos.col, text.count), in: text)
            caretColor.setFill()
            NSRect(x: x, y: y, width: 2, height: lineHeight).fill()
        }

        if widestSeen > measuredWidth {
            measuredWidth = widestSeen
            DispatchQueue.main.async { [weak self] in self?.updateCanvasFrame() }
        }
    }

    private func lineY(for line: Int, in range: Range<Int>, firstLineY: CGFloat) -> CGFloat {
        geometry.isCompressed
            ? firstLineY + CGFloat(line - range.lowerBound) * lineHeight
            : geometry.absoluteY(forLine: line)
    }

    /// Text color for the selected slice: black or white, whichever contrasts
    /// most against the selection band composited over the background.
    private func contrastColor(againstSelectionOver background: NSColor) -> NSColor {
        let sel = selectionColor.usingColorSpace(.sRGB) ?? selectionColor
        let bg = background.usingColorSpace(.sRGB) ?? background
        let a = sel.alphaComponent
        let r = sel.redComponent * a + bg.redComponent * (1 - a)
        let g = sel.greenComponent * a + bg.greenComponent * (1 - a)
        let b = sel.blueComponent * a + bg.blueComponent * (1 - a)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.5 ? .black : .white
    }

    // MARK: Measurement

    private func width(of string: String) -> CGFloat {
        guard !string.isEmpty else { return 0 }
        return NSAttributedString(string: string, attributes: [.font: font]).size().width
    }

    fileprivate func width(ofPrefix count: Int, in text: String) -> CGFloat {
        guard count > 0 else { return 0 }
        return width(of: String(text.prefix(count)))
    }

    private func cachedWidth(of line: Int, text: String) -> CGFloat {
        if let w = widthCache[line] { return w }
        let w = width(of: text)
        widthCache[line] = w
        return w
    }

    // MARK: Hit testing & selection (called by the canvas)

    fileprivate func position(forCanvasPoint p: NSPoint) -> TextPos {
        guard geometry.lineCount > 0 else { return TextPos(line: 0, col: 0) }

        let clip = clipBounds
        let (range, firstLineY) = geometry.layout(clipOriginY: clip.origin.y,
                                                  clipHeight: clip.height,
                                                  overdraw: overdraw)
        let line: Int
        if geometry.isCompressed {
            let offset = Int(floor((p.y - firstLineY) / lineHeight))
            line = min(max(0, range.lowerBound + offset), geometry.lineCount - 1)
        } else {
            line = min(max(0, Int(floor((p.y - geometry.topInset) / lineHeight))),
                       geometry.lineCount - 1)
        }

        let text = lineCache[line] ?? ""
        let col = column(forX: p.x - leadingInset, in: text)
        return TextPos(line: line, col: col)
    }

    /// Nearest column for an x offset, via binary search over prefix widths
    /// (monotonic for any font).
    private func column(forX x: CGFloat, in text: String) -> Int {
        let count = text.count
        guard count > 0, x > 0 else { return 0 }
        guard x < width(ofPrefix: count, in: text) else { return count }

        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if width(ofPrefix: mid, in: text) < x { lo = mid + 1 } else { hi = mid }
        }
        // `lo` is the first prefix whose width >= x; snap to the closer edge.
        if lo > 0 {
            let before = width(ofPrefix: lo - 1, in: text)
            let after = width(ofPrefix: lo, in: text)
            if x - before < after - x { return lo - 1 }
        }
        return lo
    }

    fileprivate func beginSelection(at pos: TextPos, extending: Bool) {
        if !extending { anchorPos = pos }
        caretPos = pos
        caretVisible = true
        canvas.needsDisplay = true
        onSelectionChange?(caretPos.line + 1, caretPos.col + 1)
    }

    fileprivate func extendSelection(to pos: TextPos) {
        guard pos != caretPos else { return }
        caretPos = pos
        canvas.needsDisplay = true
        onSelectionChange?(caretPos.line + 1, caretPos.col + 1)
    }

    private func orderedSelection() -> (TextPos, TextPos) {
        anchorPos <= caretPos ? (anchorPos, caretPos) : (caretPos, anchorPos)
    }

    // MARK: Caret blink

    private func startCaretBlink() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.caretVisible.toggle()
            self.canvas.needsDisplay = true
        }
    }

    // MARK: Copy

    fileprivate func copySelection() {
        let (start, end) = orderedSelection()
        guard start != end else { return }

        let lineRange = start.line..<(end.line + 1)
        let cached = lineRange.allSatisfy { lineCache[$0] != nil }
        if cached {
            let lines = lineRange.map { lineCache[$0] ?? "" }
            putOnPasteboard(trim(lines: lines, from: start, to: end))
        } else {
            Task { [weak self] in
                guard let self else { return }
                guard let text = try? await self.buffer.readStringForLines(lineRange) else { return }
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                self.putOnPasteboard(self.trim(lines: lines, from: start, to: end))
            }
        }
    }

    private func trim(lines: [String], from start: TextPos, to end: TextPos) -> String {
        guard !lines.isEmpty else { return "" }
        var lines = lines
        // Trim the last line first so single-line offsets stay valid.
        let lastIdx = lines.count - 1
        let endCol = min(end.col, lines[lastIdx].count)
        lines[lastIdx] = String(lines[lastIdx].prefix(endCol))
        let startCol = min(start.col, lines[0].count)
        lines[0] = String(lines[0].dropFirst(startCol))
        return lines.joined(separator: "\n")
    }

    private func putOnPasteboard(_ text: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

// MARK: - Canvas

/// The flipped drawing surface inside the scroll view. All state lives on
/// the owning LargeTextView; this class only forwards drawing and input.
private final class LargeTextCanvas: NSView, NSMenuItemValidation {

    weak var owner: LargeTextView?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        owner?.drawCanvas(in: dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let extending = event.modifierFlags.contains(.shift)
        owner.beginSelection(at: owner.position(forCanvasPoint: p), extending: extending)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let owner else { return }
        let p = convert(event.locationInWindow, from: nil)
        owner.extendSelection(to: owner.position(forCanvasPoint: p))
        autoscroll(with: event)
    }

    @objc func copy(_ sender: Any?) {
        owner?.copySelection()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(copy(_:))
    }
}
