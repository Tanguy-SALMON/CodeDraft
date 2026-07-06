import AppKit
import HighlightKit
import HostKit

/// Shared bracket-pair tables — used by both double-click select-enclosing
/// (`DropOpenTextView.enclosingPairRange`) and the matching-bracket flash
/// (`CodeEditorView.flashMatchingBracket`). One source of truth so the two
/// never drift if a pair is ever added.
///
/// Keyed by raw UTF-16 code units (`unichar`): brackets are ASCII, and comparing
/// code units directly means a lone surrogate half (emoji, astral CJK) simply
/// matches nothing — the old `Character(UnicodeScalar(unit)!)` path force-unwrap
/// CRASHED on any non-BMP character near the caret.
private enum BracketPairs {
    static let openToClose: [unichar: unichar] = [0x28: 0x29, 0x7B: 0x7D, 0x5B: 0x5D]  // ( { [
    static let closeToOpen: [unichar: unichar] = [0x29: 0x28, 0x7D: 0x7B, 0x5D: 0x5B]  // ) } ]

    /// How far a bracket scan may walk from its start point before giving up.
    /// Matching a bracket 100k+ code units away has no visual value, and an
    /// unbounded walk made every caret move O(document) on huge files.
    static let scanLimit = 100_000
}

// MARK: — LineNumberRulerView

@MainActor
final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?
    private let rulerFont = NSFont(name: "SFMono-Regular", size: 11) ?? .monospacedSystemFont(ofSize: 11, weight: .regular)

    /// Total document line count, cached and refreshed only on real text edits
    /// (`invalidateLineCount()`, called from `textDidChange`) — NOT on every scroll/redraw.
    /// The gutter's width must be a function of the whole document, not of whichever lines
    /// happen to be scrolled into view: a large scroll jump (e.g. a minimap click) can land on
    /// a visible-line range with a very different digit count than where the user was, which
    /// previously changed `ruleThickness` — and therefore the text container's width/origin —
    /// on every such jump, visibly shifting the whole editor pane horizontally.
    private var documentLineCount: Int?

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
    }
    required init(coder: NSCoder) { fatalError() }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView,
              let lm = tv.layoutManager,
              let tc = tv.textContainer else { return }

        // transparent gutter — the window's glass backdrop shows through

        let visibleRect = tv.visibleRect
        let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let text = tv.string as NSString
        let totalLen = text.length

        // Find selection location for current-line emphasis
        let selLoc = tv.selectedRange().location

        var lineNumber = 1
        // Count lines before glyphRange start
        var scanIdx = 0
        while scanIdx < charRange.location && scanIdx < totalLen {
            let r = text.lineRange(for: NSRange(location: scanIdx, length: 0))
            if r.length == 0 { break }
            lineNumber += 1
            scanIdx = r.upperBound
        }

        // Enumerate line fragments in visible range
        let attrs: [NSAttributedString.Key: Any] = [
            .font: rulerFont,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let currentAttrs: [NSAttributedString.Key: Any] = [
            .font: rulerFont,
            .foregroundColor: NSColor.labelColor,
        ]

        // Find line number of caret
        var caretLine = 1
        var ci = 0
        while ci < selLoc && ci < totalLen {
            let r = text.lineRange(for: NSRange(location: ci, length: 0))
            if r.length == 0 { break }
            caretLine += 1
            ci = r.upperBound
        }

        // Determine line number at charRange.location
        var lineAtStart = 1
        ci = 0
        while ci < charRange.location && ci < totalLen {
            let r = text.lineRange(for: NSRange(location: ci, length: 0))
            if r.length == 0 { break }
            lineAtStart += 1
            ci = r.upperBound
        }
        lineNumber = lineAtStart

        lm.enumerateLineFragments(forGlyphRange: glyphRange) { [weak self] _, usedRect, _, glyphRange2, _ in
            guard let self else { return }
            let charIdx = lm.characterIndexForGlyph(at: glyphRange2.location)
            // Only draw for first fragment of each line (para start)
            let lineRange = text.lineRange(for: NSRange(location: charIdx, length: 0))
            if charIdx == lineRange.location || glyphRange2.location == glyphRange.location {
                let label = "\(lineNumber)" as NSString
                let textAttrs = lineNumber == caretLine ? currentAttrs : attrs
                let sz = label.size(withAttributes: textAttrs)
                let yInText = usedRect.minY + tv.textContainerInset.height
                let convertedY = self.convert(NSPoint(x: 0, y: yInText), from: tv).y
                let drawRect = NSRect(
                    x: self.ruleThickness - sz.width - 6,
                    y: convertedY + (usedRect.height - sz.height) / 2,
                    width: sz.width,
                    height: sz.height
                )
                label.draw(in: drawRect, withAttributes: textAttrs)
                lineNumber += 1
            }
        }

        // Update width based on the DOCUMENT'S total line count (cached, see
        // `documentLineCount`) — not `lineNumber`, which is only the last line-fragment drawn
        // in this pass (i.e. whichever lines the scroll position happens to show). Using the
        // visible range here previously changed `ruleThickness` on every scroll to a
        // differently-sized line-number range (most visibly on a minimap click's large scroll
        // jump), shifting the whole text container's width/origin along with it.
        //
        // Deferred to the next run-loop turn: setting `ruleThickness` triggers an NSScrollView
        // relayout, which can cascade (via a bounds-change notification) into SwiftUI/theme
        // updates elsewhere — mutating layout while AppKit is still inside *this* display cycle
        // crashes on macOS 26 (`_postWindowNeedsUpdateConstraints`).
        let totalLines = cachedDocumentLineCount(text: text, totalLen: totalLen)
        let digits = max(1, String(totalLines).count)
        let needed = CGFloat(digits) * 8.5 + 14
        if abs(ruleThickness - needed) > 2 {
            DispatchQueue.main.async { [weak self] in
                guard let self, abs(self.ruleThickness - needed) > 2 else { return }
                self.ruleThickness = needed
            }
        }
    }

    private func cachedDocumentLineCount(text: NSString, totalLen: Int) -> Int {
        if let cached = documentLineCount { return cached }
        var count = 1
        text.enumerateSubstrings(in: NSRange(location: 0, length: totalLen), options: .byLines) { _, _, _, _ in
            count += 1
        }
        documentLineCount = count
        return count
    }

    func invalidate() {
        needsDisplay = true
    }

    /// Call on real text edits (`textDidChange`), NOT on every selection change/scroll —
    /// see `documentLineCount`'s doc comment for why the two must stay decoupled.
    func invalidateLineCount() {
        documentLineCount = nil
        // Apply the corrected width NOW, synchronously — not just on the next draw pass (which
        // additionally used to defer one run-loop turn to dodge a macOS 26 crash, see
        // `drawHashMarksAndLabels`'s comment). Without this, opening a file or finishing an
        // edit always rendered once at the STALE width first (e.g. the `44` default, or the
        // previous document's width), then visibly resized a moment later — the number column
        // was never "already sized for the maximal number" from the first frame. Safe to mutate
        // here: this runs from a setter/delegate callback, never from inside AppKit's own
        // draw/layout pass the way `drawHashMarksAndLabels` does.
        if let tv = textView {
            let text = tv.string as NSString
            let totalLines = cachedDocumentLineCount(text: text, totalLen: text.length)
            let digits = max(1, String(totalLines).count)
            ruleThickness = CGFloat(digits) * 8.5 + 14
        }
        needsDisplay = true
    }
}

// MARK: — CodeEditorView

@MainActor
/// An editor text view that OPENS dropped files instead of inserting their path.
/// Faithful port of CodeDraft v1: override `readSelection(from:type:)`, and when the
/// pasteboard is a file drag, hand the URLs to the open handler and return `true`.
final class DropOpenTextView: NSTextView {
    var onDropFiles: (([URL]) -> Void)?

    /// The theme's caret colour. Stored so we can re-assert it on focus: AppKit resets
    /// `insertionPointColor` back to the system accent whenever the text view becomes first
    /// responder, which is exactly what made the caret revert to blue.
    var desiredCaretColor: NSColor? {
        didSet {
            if let c = desiredCaretColor { insertionPointColor = c; needsDisplay = true }
            secondaryCaretIndicators.forEach { $0.color = desiredCaretColor }
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if let c = desiredCaretColor { insertionPointColor = c; needsDisplay = true }
        return ok
    }

    /// ⌘ + scroll zooms the font of this (active) editor instead of scrolling.
    var onCommandScroll: ((_ deltaY: CGFloat) -> Void)?

    /// Resolves a character index to a detected URL, if any — set by `CodeEditorView`. Checked
    /// in `mouseDown` before the multi-caret ⌘-click handling, so ⌘-clicking a URL opens it
    /// instead of dropping a caret there.
    var linkLookup: ((Int) -> URL?)?

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            // Prefer the high-resolution trackpad delta; fall back to the mouse-wheel delta.
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
            onCommandScroll?(dy)
            return   // consume — don't scroll the document
        }
        super.scrollWheel(with: event)
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if pboard.name == .drag,
           let urls = pboard.readObjects(forClasses: [NSURL.self],
                                         options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            onDropFiles?(urls)
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    // MARK: — ⌘-click bare-caret multi-cursor
    //
    // `NSTextView.selectedRanges` is AppKit's own multi-range mechanism, but per its own header
    // doc the array may only contain more than one entry if every entry beyond a lone range is
    // NON-ZERO length: "elements are... (except for the case of a single range) [of]
    // non-zero-length." A ⌘-click caret is, by definition, zero-length — so it's outside
    // `selectedRanges`' contract and AppKit silently doesn't do anything useful with it
    // (confirmed live: swapping the trigger key from ⌘ to ⌥ made no difference at all, which
    // ruled out a modifier-detection bug and pointed straight at this). ⌘D/⌘⇧L are unaffected —
    // they add real (non-zero) selections, squarely within spec — see `CodeEditorView`'s
    // `addNextOccurrenceOfSelection`/`selectAllOccurrencesOfSelection`.
    //
    // The fix mirrors v1's own approach (`NSTextView+MultiCursor.swift`'s `insertionLocations`):
    // track secondary bare-caret offsets ourselves, draw them with `NSTextInsertionIndicator`
    // (macOS 14+, the same view Xcode's multi-cursor uses for exactly this), and replicate each
    // edit at every tracked offset by temporarily pointing `selectedRange` at it and calling
    // through to `super` — reusing 100% of AppKit's own typing/deletion logic rather than
    // reimplementing it. Perf: every entry point below starts with a `secondaryCarets.isEmpty`
    // check, so ordinary single-caret typing (the overwhelming majority of keystrokes) takes the
    // exact same fast path as before this feature existed — zero added cost.

    /// Character offsets of every EXTRA caret beyond the one AppKit already tracks natively
    /// (`selectedRange()`). Empty except while multi-cursor is actually in use.
    private var secondaryCarets: [Int] = []
    private var secondaryCaretIndicators: [NSTextInsertionIndicator] = []

    /// ⌘-click drops an extra caret at the clicked point instead of collapsing the selection
    /// to a single click — the same gesture VS Code/Xcode/Sublime use. ⌘-clicking exactly on an
    /// already-placed bare caret removes it, so a misplaced one can be fixed without an Esc-and-
    /// restart. Plain clicks (no ⌘) are untouched — `super` still owns normal positioning,
    /// double/triple-click word/line selection, and drag-to-select.
    override func mouseDown(with event: NSEvent) {
        // Double-click inside a quoted string or bracket pair selects the whole enclosed
        // content instead of just one word — e.g. double-clicking inside "a value" selects
        // `a value`, not just `a`.
        if event.clickCount == 2, !event.modifierFlags.contains(.command) {
            let point = convert(event.locationInWindow, from: nil)
            let idx = characterIndexForInsertion(at: point)
            if let range = Self.enclosingPairRange(in: string as NSString, at: idx) {
                setSelectedRange(range)
                return
            }
        }
        guard event.modifierFlags.contains(.command), event.clickCount == 1 else {
            super.mouseDown(with: event)
            return
        }
        // ⌘-click on a detected URL opens it instead of dropping a caret there.
        let clickPoint = convert(event.locationInWindow, from: nil)
        let clickIdx = characterIndexForInsertion(at: clickPoint)
        if let url = linkLookup?(clickIdx) {
            NSWorkspace.shared.open(url)
            return
        }
        // `super.mouseDown` normally makes the view first responder as a side effect of
        // tracking the click; skipping `super` entirely (below) skips that too.
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let idx = characterIndexForInsertion(at: point)
        if let existing = secondaryCarets.firstIndex(of: idx) {
            secondaryCarets.remove(at: existing)
        } else if idx != selectedRange().location {
            // A click exactly on the primary caret is a no-op, not a degenerate zero-distance
            // "second" caret stacked on top of the first.
            secondaryCarets.append(idx)
        }
        syncSecondaryCaretIndicators()
    }

    /// Esc collapses every secondary caret away, keeping only the primary — the standard escape
    /// hatch once you're done editing at multiple points. Falls through to the default cancel
    /// behavior (e.g. dismissing an inline panel) when there are no secondary carets.
    override func cancelOperation(_ sender: Any?) {
        guard !secondaryCarets.isEmpty else {
            super.cancelOperation(sender)
            return
        }
        secondaryCarets = []
        syncSecondaryCaretIndicators()
    }

    // MARK: — Double-click select-enclosing (quotes/brackets)

    private static let quoteUnits: Set<unichar> = [0x22, 0x27, 0x60]  // " ' `

    /// The range strictly between the nearest enclosing quote pair or bracket pair around `idx`
    /// (excluding the delimiters themselves), or nil if `idx` isn't inside one. Quotes are
    /// scanned per-line (they don't nest, and rarely span lines); brackets are depth-aware so
    /// nested pairs resolve to the innermost enclosing one. Bracket scans are bounded by
    /// `BracketPairs.scanLimit` so a double-click deep in a huge file can't freeze the UI.
    fileprivate static func enclosingPairRange(in text: NSString, at idx: Int) -> NSRange? {
        let len = text.length
        guard len > 0, idx >= 0, idx <= len else { return nil }

        let lineRange = text.lineRange(for: NSRange(location: min(idx, len - 1), length: 0))
        var positionsByQuote: [unichar: [Int]] = [:]
        for i in lineRange.location..<lineRange.upperBound {
            let c = text.character(at: i)
            if quoteUnits.contains(c) { positionsByQuote[c, default: []].append(i) }
        }
        for positions in positionsByQuote.values {
            var k = 0
            while k + 1 < positions.count {
                let lo = positions[k], hi = positions[k + 1]
                if idx > lo && idx <= hi { return NSRange(location: lo + 1, length: hi - lo - 1) }
                k += 2
            }
        }

        var depth = 0
        var openIdx: Int?
        var i = idx - 1
        let backStop = max(0, idx - BracketPairs.scanLimit)
        while i >= backStop {
            let c = text.character(at: i)
            if BracketPairs.closeToOpen[c] != nil {
                depth += 1
            } else if BracketPairs.openToClose[c] != nil {
                if depth == 0 { openIdx = i; break }
                depth -= 1
            }
            i -= 1
        }
        guard let open = openIdx,
              let closeUnit = BracketPairs.openToClose[text.character(at: open)]
        else { return nil }

        depth = 0
        var j = idx
        let forwardStop = min(len, idx + BracketPairs.scanLimit)
        while j < forwardStop {
            let c = text.character(at: j)
            if c == closeUnit {
                if depth == 0 { return NSRange(location: open + 1, length: j - open - 1) }
                depth -= 1
            } else if BracketPairs.openToClose[c] != nil, j != open {
                depth += 1
            }
            j += 1
        }
        return nil
    }

    /// Every character-insertion path (typed keys, autocomplete, paste, dictation) funnels
    /// through here — the single choke point needed to replicate typing at every secondary
    /// caret without hooking each individual key.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard !secondaryCarets.isEmpty else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        applyAtAllCarets { super.insertText(string, replacementRange: replacementRange) }
    }

    // Backspace/forward-delete/newline/tab/word-delete each get their own thin override below
    // (these are plain NSResponder methods NSTextView implements directly, not funneled through
    // `doCommandBySelector` in a way Swift can intercept). Everything else — arrow-key
    // movement, `cancelOperation:` (handled separately above), etc. — is simply never
    // overridden here, so it's untouched and unreplicated by construction.

    override func deleteBackward(_ sender: Any?) { replicated { super.deleteBackward(sender) } }
    override func deleteForward(_ sender: Any?) { replicated { super.deleteForward(sender) } }
    override func insertNewline(_ sender: Any?) { replicated { super.insertNewline(sender) } }
    override func insertTab(_ sender: Any?) { replicated { super.insertTab(sender) } }
    override func insertBacktab(_ sender: Any?) { replicated { super.insertBacktab(sender) } }
    override func deleteWordBackward(_ sender: Any?) { replicated { super.deleteWordBackward(sender) } }
    override func deleteWordForward(_ sender: Any?) { replicated { super.deleteWordForward(sender) } }

    private func replicated(_ superCall: () -> Void) {
        guard !secondaryCarets.isEmpty else {
            superCall()
            return
        }
        applyAtAllCarets(superCall)
    }

    /// Replicates `action` — a `super` call that always acts on `self.selectedRange` — at the
    /// primary caret AND every secondary caret, as one undo step. Processed highest-offset
    /// first: an edit at a higher offset can never invalidate a not-yet-processed lower one, so
    /// no offset-rebasing is needed between iterations (the classic multi-cursor trick).
    private func applyAtAllCarets(_ action: () -> Void) {
        let originalPrimary = selectedRange()
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }

        enum Slot { case primary, secondary }
        var all: [(slot: Slot, range: NSRange)] = secondaryCarets.map { (.secondary, NSRange(location: $0, length: 0)) }
        all.append((.primary, originalPrimary))
        all.sort { $0.range.location > $1.range.location }

        var newSecondaryCarets: [Int] = []
        var newPrimary = originalPrimary
        for entry in all {
            setSelectedRange(entry.range)
            action()
            switch entry.slot {
            case .primary:   newPrimary = selectedRange()
            case .secondary: newSecondaryCarets.append(selectedRange().location)
            }
        }
        secondaryCarets = newSecondaryCarets.sorted()
        // Restore the caret AppKit itself shows/blinks to the primary's post-edit position —
        // the loop above leaves it wherever the LAST (lowest-offset) entry landed otherwise.
        setSelectedRange(newPrimary)
        syncSecondaryCaretIndicators()
    }

    // MARK: — Secondary caret indicators (visible blinking carets beyond the primary one)
    //
    // `NSTextInsertionIndicator` (macOS 14+) is Apple's own mechanism for drawing an extra
    // blinking caret anywhere — the same view Xcode's multi-cursor uses. AppKit's classic single
    // caret only ever tracks the one at `selectedRange()`; every secondary bare-caret offset
    // needs one of these explicitly, positioned at its glyph rect.

    private func syncSecondaryCaretIndicators() {
        secondaryCaretIndicators.forEach { $0.removeFromSuperview() }
        secondaryCaretIndicators = []
        for offset in secondaryCarets {
            guard let rect = caretRect(atCharacterIndex: offset) else { continue }
            let indicator = NSTextInsertionIndicator(frame: rect)
            indicator.displayMode = .visible
            indicator.color = desiredCaretColor ?? insertionPointColor
            addSubview(indicator)
            secondaryCaretIndicators.append(indicator)
        }
    }

    /// The on-screen rect (view-local coordinates) of a thin caret at `idx`, including the
    /// end-of-document case where there's no glyph to anchor to.
    private func caretRect(atCharacterIndex idx: Int) -> NSRect? {
        guard let lm = layoutManager, textContainer != nil else { return nil }
        let numberOfGlyphs = lm.numberOfGlyphs
        func offsetRect(_ r: NSRect) -> NSRect {
            NSRect(x: r.minX + textContainerOrigin.x, y: r.minY + textContainerOrigin.y, width: 2, height: r.height)
        }
        if idx >= numberOfGlyphs {
            if lm.extraLineFragmentRect != .zero { return offsetRect(lm.extraLineFragmentRect) }
            guard numberOfGlyphs > 0 else { return nil }
            let fragment = lm.lineFragmentRect(forGlyphAt: numberOfGlyphs - 1, effectiveRange: nil)
            let loc = lm.location(forGlyphAt: numberOfGlyphs - 1)
            return offsetRect(NSRect(x: fragment.minX + loc.x, y: fragment.minY, width: 2, height: fragment.height))
        }
        let fragment = lm.lineFragmentRect(forGlyphAt: idx, effectiveRange: nil)
        let loc = lm.location(forGlyphAt: idx)
        return offsetRect(NSRect(x: fragment.minX + loc.x, y: fragment.minY, width: 2, height: fragment.height))
    }
}

final class CodeEditorView: NSView {
    let scrollView: NSScrollView
    private(set) var textView: NSTextView
    private var rulerView: LineNumberRulerView?

    var onSelectionChanged: ((_ line: Int, _ col: Int, _ selLen: Int) -> Void)?
    var onTextChanged: (() -> Void)?
    /// Called when file URLs are dropped onto the editor — used to OPEN them
    /// (instead of the text view's default of inserting the file path).
    var onDropFiles: (([URL]) -> Void)?

    private var language: Language?
    private var theme: Theme = .defaultDark
    private var highlightDebounce: Task<Void, Never>?

    var string: String {
        get { textView.string }
        set {
            // Programmatic load — suppress the storage delegate so it isn't reported as a
            // user edit, and reset the byte-length baseline for precise edit metrics.
            suppressEditEvents = true
            textView.string = newValue
            lastByteLength = newValue.utf8.count
            suppressEditEvents = false
            rulerView?.invalidateLineCount()
            scheduleHighlight()
        }
    }

    /// Precise per-edit byte metrics (P00 fast-follow): fired on real character edits with
    /// `(startByte, removedBytes, insertedBytes)`. Attribute-only edits (syntax highlighting)
    /// and programmatic loads are excluded. AppShell turns these into exact `TextChange`s.
    var onEdit: ((_ startByte: Int, _ removedBytes: Int, _ insertedBytes: Int) -> Void)?
    /// UTF-8 byte length after the last processed edit — used to derive removed-byte counts.
    private var lastByteLength = 0
    /// True while applying a programmatic string set (initial load / font apply) so the
    /// storage delegate does not mis-report it as a user edit.
    private var suppressEditEvents = false
    /// Above this document size, per-keystroke precise byte-range mapping is skipped (it is
    /// O(document)); the buffer mirror still keeps `ctx.buffer` in sync off the main thread.
    private static let preciseEditByteLimit = 512 * 1024

    override init(frame: NSRect) {
        // TextKit-1 editor text view that intercepts file drops (see DropOpenTextView).
        let tv = DropOpenTextView(frame: .zero)
        Self.configure(tv)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        let sv = NSScrollView(frame: .zero)
        sv.documentView = tv
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.drawsBackground = false  // let the window's glass backdrop show through

        self.textView = tv
        self.scrollView = sv
        super.init(frame: frame)

        sv.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sv)
        NSLayoutConstraint.activate([
            sv.leadingAnchor.constraint(equalTo: leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: trailingAnchor),
            sv.topAnchor.constraint(equalTo: topAnchor),
            sv.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        setupRuler(sv: sv, tv: tv)
        setupObservers(tv: tv, sv: sv)
        tv.delegate = self
        tv.textStorage?.delegate = self

        // Drop-to-open: a file dropped on the editor OPENS it (not insert-its-path).
        tv.onDropFiles = { [weak self] urls in self?.onDropFiles?(urls) }
        // ⌘ + scroll → zoom this editor's font (scroll up = bigger, down = smaller).
        tv.onCommandScroll = { [weak self] deltaY in self?.zoomFont(by: deltaY) }
        // ⌘-click on a detected URL opens it (checked before the multi-caret ⌘-click handling).
        tv.linkLookup = { [weak self] idx in self?.link(at: idx) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func configure(_ tv: NSTextView) {
        let editorFont = EditorFontStore.current()
        tv.font = editorFont
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.allowsUndo = true
        tv.drawsBackground = false  // transparent over the frosted glass backdrop
        tv.textColor = .textColor
        tv.backgroundColor = .clear
        tv.insertionPointColor = .controlAccentColor
        // Comfortable line spacing + generous insets for a premium code-editor feel.
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.3
        tv.defaultParagraphStyle = para
        // Ligatures on by default (2 = standard + discretionary) — takes effect automatically
        // for any font that actually ships ligature glyphs (e.g. Fira Code, Cascadia Code);
        // a no-op for fonts without them (SF Mono, JetBrains Mono).
        tv.typingAttributes = [.font: editorFont, .foregroundColor: NSColor.textColor, .paragraphStyle: para, .ligature: 2]
        tv.textContainerInset = NSSize(width: 8, height: 10)
    }

    private func setupRuler(sv: NSScrollView, tv: NSTextView) {
        let ruler = LineNumberRulerView(scrollView: sv, textView: tv)
        sv.verticalRulerView = ruler
        sv.hasVerticalRuler = true
        sv.rulersVisible = true
        self.rulerView = ruler
    }

    private func setupObservers(tv: NSTextView, sv: NSScrollView) {
        let clipView = sv.contentView
        clipView.postsBoundsChangedNotifications = true

        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.rulerView?.needsDisplay = true }
        }

        NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: tv,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.rulerView?.needsDisplay = true }
        }
    }

    func focusEditor() {
        window?.makeFirstResponder(textView)
    }

    /// Write-back (P00b): reflect a programmatic edit (Reformat, Find replace-all) that already
    /// landed in the HostKit buffer back into the NSTextView — the source of truth — as ONE
    /// undoable change, so the user sees it and ⌘Z reverts it in a single step. Routed through
    /// `shouldChangeText`/`didChangeText` so it joins the text view's own undo stack. The edit
    /// events it triggers are suppressed to avoid mirroring the change straight back out.
    func applyProgrammaticFullText(_ newText: String) {
        let tv = textView
        guard tv.string != newText else { return }
        let fullRange = NSRange(location: 0, length: (tv.string as NSString).length)
        guard tv.shouldChangeText(in: fullRange, replacementString: newText) else { return }
        let oldCaret = tv.selectedRange().location
        suppressEditEvents = true
        tv.textStorage?.replaceCharacters(in: fullRange, with: newText)
        tv.didChangeText()
        suppressEditEvents = false
        lastByteLength = newText.utf8.count
        // Keep the caret in a sensible spot rather than snapping to the end.
        let newLen = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: min(oldCaret, newLen), length: 0))
        rulerView?.invalidateLineCount()
        scheduleHighlight()
    }

    /// Accumulated ⌘-scroll delta; one font step per `zoomStepThreshold` of travel so a
    /// trackpad's stream of small deltas doesn't rocket the size.
    private var zoomAccum: CGFloat = 0
    private static let zoomStepThreshold: CGFloat = 4
    private static let minFontSize: CGFloat = 6
    private static let maxFontSize: CGFloat = 96

    /// Resize the active editor's font from a ⌘-scroll delta (up = larger, down = smaller).
    private func zoomFont(by deltaY: CGFloat) {
        guard deltaY != 0 else { return }
        zoomAccum += deltaY
        guard abs(zoomAccum) >= Self.zoomStepThreshold else { return }
        let step: CGFloat = zoomAccum > 0 ? 1 : -1
        zoomAccum = 0
        let base = textView.font ?? EditorFontStore.current()
        let newSize = min(Self.maxFontSize, max(Self.minFontSize, base.pointSize + step))
        guard newSize != base.pointSize else { return }
        applyEditorFont(NSFontManager.shared.convert(base, toSize: newSize))
        // Persist so new windows inherit the chosen size (other open windows are left as-is —
        // the zoom is scoped to the active editor, matching ⌘-scroll's per-window intent).
        EditorFontStore.setSize(newSize)
    }

    func applyEditorFont(_ font: NSFont) {
        textView.font = font
        textView.typingAttributes[.font] = font
        if let st = textView.textStorage {
            st.addAttribute(.font, value: font, range: NSRange(location: 0, length: st.length))
        }
        rulerView?.invalidate()
        scheduleHighlight()
        // Single chokepoint for every rich-tier font change (⌘±, reset, ⌘-scroll zoom, and the
        // menu/settings font-family pickers all route through here) — broadcast so the editor
        // grid overlay re-syncs its cell spacing to the new line height. The viewport tier posts
        // its own from ViewportSurface.zoomFont.
        NotificationCenter.default.post(name: .editorFontChanged, object: nil)
    }

    /// Real (not guessed) line height for the live font, as NSLayoutManager/NSParagraphStyle
    /// actually render it: `lineHeightMultiple` (1.3, set in `configure(_:)`) multiplies the
    /// font's own *natural* line height — `NSLayoutManager.defaultLineHeight(for:)`, which is
    /// `ceil(ascender - descender + leading)` — NOT the point size directly. This varies per
    /// font family/vendor (JetBrains Mono, SF Mono, Menlo, Monaco, Fira Code all differ), so a
    /// `fontSize * 1.30` guess (the old `GridMetrics` formula) only coincidentally matches for
    /// whichever font it was tuned against. Consumers (the grid overlay) should call this
    /// instead of re-deriving line height from point size.
    var effectiveLineHeight: CGFloat {
        let font = textView.font ?? EditorFontStore.current()
        let lm = textView.layoutManager ?? NSLayoutManager()
        return lm.defaultLineHeight(for: font) * 1.3
    }

    /// Real vertical text inset (matches the value set in `configure(_:)`); exposed alongside
    /// `effectiveLineHeight` so grid-style overlays don't have to guess this either.
    var effectiveTopInset: CGFloat { textView.textContainerInset.height }

    func setSyntax(language: Language?, theme: Theme) {
        self.language = language
        self.theme = theme
        applyHighlight()
        detectLinks()
    }

    /// Tints the insertion-point (caret) to the active theme's vibrant accent, and stores it so
    /// it survives the first-responder resets AppKit would otherwise apply.
    func setCaretColor(_ color: NSColor) {
        (textView as? DropOpenTextView)?.desiredCaretColor = color
        textView.insertionPointColor = color
        // Tint the selection to a translucent wash of the same accent, instead of the default
        // system selection color (which reads as an ugly brown/tan over the dark themes). The
        // foreground is left to the syntax colours so selected text stays legible.
        let selBG = color.usingColorSpace(.deviceRGB)?.withAlphaComponent(0.30) ?? color.withAlphaComponent(0.30)
        textView.selectedTextAttributes = [.backgroundColor: selBG]
        textView.needsDisplay = true
    }

    private func scheduleHighlight() {
        highlightDebounce?.cancel()
        highlightDebounce = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.applyHighlight()
            self?.detectLinks()
        }
    }

    // MARK: — Clickable URL detection

    /// Every detected URL's range + parsed value, refreshed on the same debounce as syntax
    /// highlighting. `⌘`-click on one of these (checked in `DropOpenTextView.mouseDown` before
    /// the multi-caret ⌘-click handling) opens it instead of adding a caret.
    private var detectedLinks: [(range: NSRange, url: URL)] = []
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private func detectLinks() {
        guard let detector = Self.linkDetector, let lm = textView.layoutManager,
              let storage = textView.textStorage else { return }
        let str = textView.string as NSString
        let fullRange = NSRange(location: 0, length: storage.length)
        lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: fullRange)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)
        detectedLinks = []

        // Link text color: the normal text color blended 20% toward the theme's accent hue —
        // a subtle tint, not the underline/background (which stay untouched by this feature).
        // `.textColor.usingColorSpace(_:)` resolves a dynamic system color against whatever
        // "current drawing appearance" happens to be active; called from here (a debounced
        // Task, not an actual draw pass) that's ambiguous and can resolve against the wrong
        // appearance — same bug as the minimap's dark/light fix (see APPKIT-GOTCHAS.md). Force
        // it against the app's real current appearance instead of leaving it to chance.
        let tc = theme.accent ?? theme.caretColor
        let accent = NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: 1.0)
        var resolvedText: NSColor?
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedText = NSColor.textColor.usingColorSpace(.deviceRGB)
        }
        let base = resolvedText ?? NSColor.textColor
        let mix = NSColor(
            calibratedRed: base.redComponent * 0.8 + accent.redComponent * 0.2,
            green: base.greenComponent * 0.8 + accent.greenComponent * 0.2,
            blue: base.blueComponent * 0.8 + accent.blueComponent * 0.2,
            alpha: 1.0
        )

        detector.enumerateMatches(in: str as String, range: NSRange(location: 0, length: str.length)) { result, _, _ in
            guard let result, let url = result.url else { return }
            detectedLinks.append((result.range, url))
            lm.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: result.range)
            lm.addTemporaryAttribute(.foregroundColor, value: mix, forCharacterRange: result.range)
        }
    }

    /// The link at `idx`, if `idx` falls inside a detected URL range — nil otherwise.
    private func link(at idx: Int) -> URL? {
        detectedLinks.first { idx >= $0.range.location && idx < $0.range.location + $0.range.length }?.url
    }

    private func applyHighlight() {
        guard let lang = language,
              let storage = textView.textStorage else { return }
        let str = textView.string
        let bytes = Array(str.utf8)
        let spans = makeHighlighter(for: lang).tokenize(bytes)
        let fullRange = NSRange(location: 0, length: storage.length)

        storage.beginEditing()
        // Reset to default text color
        storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: fullRange)
        // Ligatures on by default (see `configure(_:)`) — reasserted here too since this pass
        // re-scans the whole document on every edit; harmless no-op for non-ligature fonts.
        storage.addAttribute(.ligature, value: 2, range: fullRange)

        // Spans arrive in ascending, non-overlapping byte order — every lexer's tokenize()
        // returns resolveSpans(spans), which sorts by lowerBound and drops overlaps (see
        // HighlightKit/Lexer.swift) — so a single forward pass over the string's Unicode
        // scalars converts every byte offset to its UTF-16 offset in O(n) total. Re-walking
        // from the string start per span (the previous approach) was O(spans × n) — on HTML's
        // dense span stream (~1 span per 15-25 bytes) a 216 KB file took ~40s to open.
        var scalars = str.unicodeScalars.makeIterator()
        var currentScalar = scalars.next()
        var byteCursor = 0
        var utf16Cursor = 0
        let storageLen = storage.length

        func utf16Offset(forByteOffset target: Int) -> Int {
            while byteCursor < target, let scalar = currentScalar {
                byteCursor += UTF8.width(scalar)
                utf16Cursor += UTF16.width(scalar)
                currentScalar = scalars.next()
            }
            return utf16Cursor
        }

        // One NSColor per token kind (there are only a handful) instead of one per span.
        var colorCache: [HighlightToken: NSColor] = [:]
        func color(for token: HighlightToken) -> NSColor {
            if let cached = colorCache[token] { return cached }
            let tc = theme.color(for: token)
            let made = NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: tc.a)
            colorCache[token] = made
            return made
        }

        for span in spans {
            let nsColor = color(for: span.token)
            let startU16 = utf16Offset(forByteOffset: span.range.lowerBound)
            let endU16 = utf16Offset(forByteOffset: span.range.upperBound)
            let nsRange = NSRange(location: startU16, length: endU16 - startU16)
            guard nsRange.location >= 0, nsRange.upperBound <= storageLen else { continue }
            storage.addAttribute(.foregroundColor, value: nsColor, range: nsRange)
        }
        storage.endEditing()
    }

    // MARK: — Multi-caret: ⌘D add-next-occurrence, ⌘⇧L select-all-occurrences (P10)
    //
    // Deliberately built directly on `NSTextView.selectedRanges` (plural) — AppKit's own,
    // long-standing multi-insertion-point mechanism — rather than a separate model kept in sync
    // with the view. The text view is already this app's single source of truth for content
    // (see the P00 write-back comment above); it's the source of truth for *selection* here too.
    // The payoff: typing/deleting at every caret at once, as one undo, is free — AppKit already
    // does it the moment `selectedRanges.count > 1`. No custom draw code either: AppKit natively
    // renders a caret (or highlight) for every range in `selectedRanges`.

    /// The text to fan out from, promoting a bare caret to the word under it (VS Code/Xcode
    /// convention) so pressing ⌘D with nothing selected still does something useful.
    private func multiCaretNeedle() -> String? {
        var primary = textView.selectedRanges.map(\.rangeValue).last ?? textView.selectedRange()
        if primary.length == 0 {
            primary = textView.selectionRange(forProposedRange: primary, granularity: .selectByWord)
            guard primary.length > 0 else { return nil }
            textView.setSelectedRange(primary)
        }
        return (textView.string as NSString).substring(with: primary)
    }

    /// Forward search for `needle` starting at `from`, wrapping to the top of the document,
    /// skipping any range whose start already appears in `taken` (already-selected occurrences).
    private func nextOccurrence(of needle: String, in text: NSString, after: Int, excluding taken: Set<Int>) -> NSRange? {
        func firstMatch(in range: NSRange) -> NSRange? {
            var r = range
            while r.length > 0 {
                let found = text.range(of: needle, options: [], range: r)
                guard found.location != NSNotFound else { return nil }
                if !taken.contains(found.location) { return found }
                let next = found.upperBound
                guard next < r.upperBound else { return nil }
                r = NSRange(location: next, length: r.upperBound - next)
            }
            return nil
        }
        let full = text.length
        guard full > 0 else { return nil }
        if after < full, let hit = firstMatch(in: NSRange(location: after, length: full - after)) { return hit }
        return firstMatch(in: NSRange(location: 0, length: full))
    }

    /// ⌘D — add the next occurrence of the current selection (or word under the caret) as one
    /// more caret. Repeated presses fan out across the document, wrapping past the last match.
    func addNextOccurrenceOfSelection() {
        guard let needle = multiCaretNeedle() else { return }
        let ranges = textView.selectedRanges.map(\.rangeValue)
        let text = textView.string as NSString
        let searchFrom = ranges.map(\.upperBound).max() ?? 0
        guard let found = nextOccurrence(of: needle, in: text, after: searchFrom, excluding: Set(ranges.map(\.location))) else { return }
        textView.selectedRanges = (ranges + [found]).map { NSValue(range: $0) }
        textView.scrollRangeToVisible(found)
    }

    /// ⌘⇧L — select every occurrence of the current selection (or word under the caret) at once.
    func selectAllOccurrencesOfSelection() {
        guard let needle = multiCaretNeedle() else { return }
        let text = textView.string as NSString
        var ranges: [NSRange] = []
        var remaining = NSRange(location: 0, length: text.length)
        while remaining.length > 0 {
            let found = text.range(of: needle, options: [], range: remaining)
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            let next = found.upperBound
            guard next < remaining.upperBound else { break }
            remaining = NSRange(location: next, length: remaining.upperBound - next)
        }
        guard !ranges.isEmpty else { return }
        textView.selectedRanges = ranges.map { NSValue(range: $0) }
    }

    // MARK: — Surround selection (ported from the legacy app's `EditorTextView+SurroundSelection`)
    //
    // Wraps every active selection (or bare caret) in `begin`/`end` as ONE multi-range edit —
    // the same `shouldChangeText(inRanges:replacementStrings:)` + direct textStorage mutation
    // path `applyProgrammaticFullText` uses above, which is the documented AppKit pattern for
    // registering undo without going through `insertText`. A bare (zero-length) selection is
    // still wrapped, its caret landing between the two inserted delimiters — e.g. an empty
    // selection surrounded with "'"/"'" becomes "''" with the caret at its middle, matching
    // the legacy `String.surround(in:begin:end:)` algorithm this reimplements directly on
    // `NSRange`/UTF-16 offsets (the coordinate space `selectedRanges` already uses).

    /// Wraps every selection in `textView.selectedRanges` with `begin`/`end`, in one undoable
    /// multi-range edit, and re-selects each wrapped range (or, for a bare caret, places the
    /// caret between the two inserted delimiters).
    func surroundSelections(begin: String, end: String) {
        guard textView.isEditable else { return }
        let ranges = textView.selectedRanges.map(\.rangeValue)
        guard !ranges.isEmpty else { return }

        let text = textView.string as NSString
        let strings = ranges.map { begin + text.substring(with: $0) + end }

        var offset = 0
        let newSelectedRanges: [NSRange] = ranges.map { range in
            let location = range.location + offset + begin.utf16.count
            offset += begin.utf16.count + end.utf16.count
            return NSRange(location: location, length: range.length)
        }

        guard textView.shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: strings),
              let storage = textView.textStorage
        else { return }

        storage.beginEditing()
        for (string, range) in zip(strings, ranges).reversed() {
            storage.replaceCharacters(in: range, with: NSAttributedString(string: string, attributes: textView.typingAttributes))
        }
        storage.endEditing()
        textView.didChangeText()

        textView.selectedRanges = newSelectedRanges.map { NSValue(range: $0) }
        textView.undoManager?.setActionName("Surround Selection")
    }

    // MARK: — Search match highlighting (find bar)

    /// Monotonic forward cursor mapping between byte offsets and UTF-16 offsets over a string, via
    /// a single `unicodeScalars` walk. Targets must be requested in ascending order (each call
    /// resumes where the last left off) — matching how search maps ascending match ranges in one
    /// pass. Replaces three hand-rolled copies of this walk (highlight / selection / scroll).
    private struct ScalarOffsetCursor {
        private var iterator: String.UnicodeScalarView.Iterator
        private var current: Unicode.Scalar?
        private var byteCursor = 0
        private var utf16Cursor = 0

        init(_ string: String) {
            iterator = string.unicodeScalars.makeIterator()
            current = iterator.next()
        }

        /// UTF-16 offset at the given byte offset.
        mutating func utf16(forByte target: Int) -> Int {
            while byteCursor < target, let s = current {
                byteCursor += UTF8.width(s); utf16Cursor += UTF16.width(s); current = iterator.next()
            }
            return utf16Cursor
        }

        /// Byte offset at the given UTF-16 offset.
        mutating func byte(forUTF16 target: Int) -> Int {
            while utf16Cursor < target, let s = current {
                byteCursor += UTF8.width(s); utf16Cursor += UTF16.width(s); current = iterator.next()
            }
            return byteCursor
        }
    }

    private var searchHighlightRanges: [NSRange] = []

    /// Paint a translucent theme-accent block behind every search match (and a stronger block on
    /// the current one). Uses NSLayoutManager *temporary* attributes so it coexists with syntax
    /// foreground colours and never touches the text storage or undo stack. `byteRanges` must be
    /// ascending (SearchKit returns them in document order) — one forward scalar walk maps them.
    func setSearchHighlights(_ byteRanges: [Range<Int>], current: Int?) {
        guard let lm = textView.layoutManager, let storage = textView.textStorage else { return }
        clearSearchHighlights()
        guard !byteRanges.isEmpty else { return }

        let str = textView.string
        let storageLen = storage.length
        var cursor = ScalarOffsetCursor(str)

        let tc = theme.accent ?? theme.caretColor
        let base = NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: 0.28)
        let strong = NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: 0.55)

        var painted: [NSRange] = []
        painted.reserveCapacity(byteRanges.count)
        for (i, r) in byteRanges.enumerated() {
            let lo = cursor.utf16(forByte: r.lowerBound), hi = cursor.utf16(forByte: r.upperBound)
            let nr = NSRange(location: lo, length: hi - lo)
            guard nr.location >= 0, nr.length > 0, nr.upperBound <= storageLen else { continue }
            lm.addTemporaryAttribute(.backgroundColor, value: (i == current ? strong : base), forCharacterRange: nr)
            painted.append(nr)
        }
        searchHighlightRanges = painted
    }

    func clearSearchHighlights() {
        searchHighlightRanges = []
        guard let lm = textView.layoutManager, let storage = textView.textStorage else { return }
        // Remove across the WHOLE document, not just the tracked ranges: edits between paint and
        // clear shift offsets, so removing the stale ranges leaves orphan tinted spans behind.
        // Search highlighting is the only temporary-background user, so a full sweep is safe.
        lm.removeTemporaryAttribute(.backgroundColor,
                                    forCharacterRange: NSRange(location: 0, length: storage.length))
    }

    /// Byte range of the current selection (nil if empty) — for the find bar's in-selection scope.
    func selectedByteRange() -> Range<Int>? {
        let r = textView.selectedRange()
        guard r.length > 0 else { return nil }
        let str = textView.string
        var cursor = ScalarOffsetCursor(str)
        let lo = cursor.byte(forUTF16: r.location)
        let hi = cursor.byte(forUTF16: r.location + r.length)
        return lo < hi ? lo..<hi : nil
    }

    /// Byte range of the current selection, or a zero-length range at the caret when nothing is
    /// selected — unlike `selectedByteRange()` this never returns `nil` for a live rich-text
    /// surface, so callers that act on "the current line(s)" (e.g. toggle-comment) work from a
    /// bare caret too, not just an active selection.
    func selectionOrCaretByteRange() -> Range<Int> {
        let r = textView.selectedRange()
        let str = textView.string
        var cursor = ScalarOffsetCursor(str)
        let lo = cursor.byte(forUTF16: r.location)
        let hi = cursor.byte(forUTF16: r.location + r.length)
        return lo..<max(lo, hi)
    }

    /// Select and scroll to a match given its byte range, and flash the native find indicator.
    func selectAndScroll(toByteRange byteRange: Range<Int>) {
        guard let storage = textView.textStorage else { return }
        let str = textView.string
        var cursor = ScalarOffsetCursor(str)
        let lo = cursor.utf16(forByte: byteRange.lowerBound), hi = cursor.utf16(forByte: byteRange.upperBound)
        let nr = NSRange(location: lo, length: hi - lo)
        guard nr.location >= 0, nr.upperBound <= storage.length else { return }
        textView.setSelectedRange(nr)
        textView.scrollRangeToVisible(nr)
        // NOT showFindIndicator(for:) — that draws the system-YELLOW lozenge, which reads as an
        // ugly brown blob on every dark theme. Bounce a theme-accent ring instead.
        bounceFindIndicator(over: nr)
    }

    // MARK: — Matching-bracket flash

    /// When the caret sits right after a closing bracket, briefly flash its matching opener —
    /// same visual as the find-match bounce, so closing a deeply nested block gives instant
    /// visual confirmation of which opener it paired with. Runs on every selection change, so
    /// the scan works on raw UTF-16 units (no Character construction — lone surrogates crash
    /// `UnicodeScalar(unit)!`) and is bounded by `BracketPairs.scanLimit`.
    private func flashMatchingBracket() {
        let sel = textView.selectedRange()
        guard sel.length == 0, sel.location > 0 else { return }
        let text = textView.string as NSString
        let idx = sel.location - 1
        guard idx < text.length else { return }
        let ch = text.character(at: idx)
        guard let opener = BracketPairs.closeToOpen[ch] else { return }

        var depth = 1
        var i = idx - 1
        let backStop = max(0, idx - BracketPairs.scanLimit)
        while i >= backStop {
            let c = text.character(at: i)
            if c == ch { depth += 1 }
            else if c == opener {
                depth -= 1
                if depth == 0 { break }
            }
            i -= 1
        }
        guard depth == 0, i >= backStop else { return }
        bounceFindIndicator(over: NSRange(location: i, length: 1))
    }

    // MARK: — Themed find-indicator bounce

    private var bounceView: NSView?

    /// v1-style "found it" bounce, in the THEME's accent instead of the system yellow: a rounded
    /// accent ring pops over the match (spring-scale 1.3 → 1.0) and fades away. Pure overlay —
    /// never touches text storage or attributes. Respects Reduce Motion (no scale, quick fade).
    private func bounceFindIndicator(over nr: NSRange) {
        guard nr.length > 0, let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        bounceView?.removeFromSuperview()

        let glyphRange = lm.glyphRange(forCharacterRange: nr, actualCharacterRange: nil)
        var rect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
        rect.origin.x += textView.textContainerOrigin.x
        rect.origin.y += textView.textContainerOrigin.y
        rect = rect.insetBy(dx: -3, dy: -1.5)
        guard rect.width > 0, rect.height > 0 else { return }

        let acc = theme.accent ?? theme.caretColor
        let accent = NSColor(calibratedRed: acc.r, green: acc.g, blue: acc.b, alpha: 1)

        let v = NSView(frame: rect)
        v.wantsLayer = true
        guard let layer = v.layer else { return }
        layer.backgroundColor = accent.withAlphaComponent(0.22).cgColor
        layer.borderColor = accent.withAlphaComponent(0.95).cgColor
        layer.borderWidth = 1.5
        layer.cornerRadius = min(5, rect.height / 2)
        // Centre the anchor so the scale bounce grows from the middle, not the corner.
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: rect.midX, y: rect.midY)
        textView.addSubview(v)
        bounceView = v

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            let bounce = CAKeyframeAnimation(keyPath: "transform.scale")
            bounce.values = [1.35, 0.94, 1.05, 1.0]
            bounce.keyTimes = [0, 0.5, 0.78, 1]
            bounce.duration = 0.30
            bounce.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                      CAMediaTimingFunction(name: .easeInEaseOut),
                                      CAMediaTimingFunction(name: .easeInEaseOut)]
            layer.add(bounce, forKey: "findBounce")
        }
        // Hold briefly, then fade out and remove.
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.25 : 0.45)) { [weak self, weak v] in
            guard let v, v.superview != nil else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                v.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak v] in
                v?.removeFromSuperview()
                if let self, self.bounceView === v { self.bounceView = nil }
            })
        }
    }
}

// MARK: — NSTextViewDelegate

extension CodeEditorView: NSTextViewDelegate {
    func textViewDidChangeSelection(_ notification: Notification) {
        let sel = textView.selectedRange()
        let str = textView.string as NSString
        let loc = sel.location
        let selLen = sel.length

        // Find the line range containing loc
        let lineRange = str.lineRange(for: NSRange(location: loc, length: 0))
        let col = loc - lineRange.location + 1

        // Count lines up to lineRange.location
        var ln = 1
        var scanPos = 0
        while scanPos < lineRange.location {
            let r = str.lineRange(for: NSRange(location: scanPos, length: 0))
            if r.length == 0 { break }
            ln += 1
            scanPos = r.upperBound
        }

        onSelectionChanged?(ln, col, selLen)
        rulerView?.invalidate()
        flashMatchingBracket()
    }

    func textDidChange(_ notification: Notification) {
        onTextChanged?()
        rulerView?.invalidateLineCount()
        scheduleHighlight()
    }
}

// MARK: — NSTextStorageDelegate (precise per-edit byte metrics, P00)

extension CodeEditorView: NSTextStorageDelegate {
    func textStorage(_ textStorage: NSTextStorage,
                     didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange,
                     changeInLength delta: Int) {
        // Only real character edits — ignore attribute-only passes (syntax highlighting) and
        // the programmatic string load (guarded by suppressEditEvents).
        guard editedMask.contains(.editedCharacters), !suppressEditEvents else { return }
        // Precise byte-range mapping is O(document) (UTF-16→UTF-8), so skip it on big files to
        // keep typing latency flat — the buffer mirror still syncs (off-main) so features that
        // read the buffer stay correct; only the fine-grained change events are dropped.
        guard textStorage.length <= Self.preciseEditByteLimit else { return }
        let (change, newLen) = TextChange.fromEditedRange(
            newText: textStorage.string,
            editedLocation: editedRange.location,
            editedLength: editedRange.length,
            previousByteLength: lastByteLength
        )
        lastByteLength = newLen
        onEdit?(change.range.lowerBound, change.range.count, change.insertedLength)
    }
}
