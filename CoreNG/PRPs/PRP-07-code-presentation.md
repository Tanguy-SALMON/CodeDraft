# PRP-07 — Code Presentation: Gutter, Soft-Wrap, Invisibles, Indentation

| Field | Value |
|---|---|
| **ID** | PRP-07 |
| **Title** | Code presentation: line numbers/gutter, soft-wrap, invisibles, indentation |
| **Module(s)** | `RenderKit` (extends PRP-02 viewport); calls `BufferKit` (PRP-01) and `EditKit` (PRP-03) |
| **Depends on** | PRP-01 (BufferKit: buffer + line index), PRP-02 (RenderKit viewport, caret/selection), PRP-03 (EditKit: edit ops + undo) |
| **Status** | TODO |

---

## 2. Objective

Add the **presentation** layer of `../PRP.md` §4 that PRP-02 did not build: a line-number
**gutter** that stays in sync while editing and highlights the current line; optional **invisibles**
(spaces/tabs/newlines drawn as glyphs); **soft-wrap** on/off (wrap to viewport width, or horizontal
scroll when off); and **indentation** behavior (tabs-or-spaces with configurable width, auto-indent,
indent/outdent of selections, and one-undo-step reflow of existing indentation). Everything stays
**viewport-only and fast** — wrap and gutter never lay out off-screen lines, and reflow is a single
EditKit transaction. Syntax highlighting is explicitly **out of scope** (that is PRP-05).

---

## 3. Contract coverage

Maps to `../PRP.md` §4 ("Code presentation — behavior") and §7 perf targets:

- **Line numbers & gutter** — "Accurate line numbers that stay in sync while editing; current line
  is highlighted; the gutter has room for future markers (left as a clean seam)."
- **Invisibles & wrapping** — "Optional display of spaces/tabs/newlines; soft-wrap on/off; with
  wrap off, horizontal scrolling works on long lines."
- **Indentation** — "Tabs or spaces with a configurable width; auto-indent on new lines; indent /
  outdent of selections; reflow existing indentation to a chosen style/width on request."
- **Perf:** P3 (typing < 8 ms at 1 M lines — gutter/wrap re-layout stays viewport-only),
  P4 (scroll 1 M lines at 60 fps — gutter and wrap metrics are O(visible)), and the §2 contract
  "an indent reflow undoes as **one** step" (via EditKit, PRP-03).

Out of scope here (claimed elsewhere): syntax highlighting (PRP-05), themes (PRP-05), caret/
selection mechanics (PRP-02), undo stack itself (PRP-03), line-ending conversion (PRP-04).

---

## 4. Background the executor needs

Assume you do **not** know AppKit/TextKit. Read this whole section before coding.

### 4.1 What PRP-02 already gives you (the seam you build on)

PRP-02 built a viewport `NSView` inside an `NSScrollView`. Concretely, assume these exist (names
are the PRP-02 contract; adjust to the real symbols if they differ, but keep the shapes):

- `DocumentView: NSView` — draws only the visible lines. It is the `documentView` of an
  `NSScrollView`. Its `intrinsicContentSize` / frame height encodes the **estimated** full document
  height so the scroller thumb is the right size.
- `LineLayout` — for one visible line: its byte range in the buffer, its `CGRect` in document
  coordinates, and the laid-out glyphs (TextKit 2 `NSTextLayoutFragment` or a Core Text `CTLine`).
- `Viewport` — computes which line numbers are visible from the scroll position and the line index,
  and a `lineMetrics` provider giving `lineHeight` and y-position estimation.
- `LineIndex` (BufferKit, PRP-01) — `lineCount`, `offset(ofLine:)`, `line(atOffset:)`,
  `lineRange(_:)` in O(log n). This is the single source of truth for "where lines start."
- `DocumentBuffer` actor (BufferKit) — `async` reads of byte ranges; the view requests **only** the
  visible range.

You extend `DocumentView` and its layout; you do **not** rewrite the viewport.

### 4.2 Gutter: how it sits next to the scroll view

The gutter is a **separate, narrow `NSView`** pinned to the left edge, drawn in **window/clip
coordinates** and kept scrolled in lockstep with the document — it is NOT part of the scrollable
document content, so it never participates in horizontal scroll and never lays out off-screen rows.

Two correct AppKit approaches; pick the first:

1. **`NSScrollView.verticalRulerView`** (the built-in ruler seam). Set
   `scrollView.hasVerticalRuler = true`, `scrollView.rulersVisible = true`, and assign a custom
   `NSRulerView` subclass. AppKit already keeps a ruler synchronized with vertical scroll and
   resizes the document content area to make room — this is exactly the gutter contract. Override
   `drawHashMarksAndLabels(in:)` to paint numbers.
2. **Sibling `NSView` + scroll observation** (fallback if the ruler fights you): a `GutterView`
   added beside the scroll view; observe `NSView.boundsDidChangeNotification` on the scroll view's
   `contentView` (`clipView.postsBoundsChangedNotifications = true`) and call
   `gutter.needsDisplay = true` on every scroll so it repaints with the new visible line range.

**Vertical sync is the key idea:** the gutter asks the *same* `Viewport`/`LineIndex` for the
visible line range and the *same* `lineMetrics` for y-positions, so a line number is always drawn at
exactly the y of its text line. No second layout pass, no off-screen rows.

**Width** = enough digits for `lineIndex.lineCount` (`floor(log10(count)) + 1`) times the digit
advance of the gutter font, plus left/right padding, plus a reserved **marker lane** (see seam).

**Current-line highlight:** the gutter (and optionally a full-width row band in the document)
paints the row containing the **primary caret** with a subtle background. The caret's line number
comes from `lineIndex.line(atOffset: primaryCaret.offset)` (PRP-02 owns the caret).

**Gotcha — `flipped`:** text views use a flipped coordinate system (origin top-left). Make
`GutterView.isFlipped = true` (or your `NSRulerView` already matches the document's flip) so y math
agrees with the document view. Mismatched flip = numbers drawn upside-down/offset.

### 4.3 Invisibles: drawing whitespace glyphs

Invisibles are a **draw-time overlay**, not an edit. When enabled, for each visible line you draw a
glyph wherever the source byte is a space/tab/newline:

| Source | Glyph | Unicode |
|---|---|---|
| space (U+0020) | `·` middle dot | U+00B7 |
| tab (U+0009) | `→` rightwards arrow | U+2192 |
| newline (LF) | `¬` not sign (or `↵`) | U+00AC |

Draw them in a dim color (e.g. `NSColor.tertiaryLabelColor`) at the glyph origin of the
corresponding character. With TextKit 2 you can iterate the fragment's glyph positions; with Core
Text use `CTLineGetOffsetForStringIndex` to get each character's x. Tabs are drawn once at the tab's
start x (the arrow), spaces one dot per space. This must **not** change layout metrics — invisibles
are purely additive paint. Toggling just sets `showInvisibles` and calls `needsDisplay = true`.

### 4.4 Soft-wrap: how it interacts with the line index and scroll metrics

This is the subtle part. There are **two notions of "line"**:

- **Logical line** — a real line in the buffer, delimited by LF. This is what `LineIndex` counts
  and what the **gutter numbers**. Wrapping never changes logical line numbers.
- **Visual (display) row** — a horizontal strip in the viewport. With wrap OFF, one logical line =
  one visual row. With wrap ON, one long logical line = several visual rows.

**Rule: the gutter always numbers logical lines.** A wrapped logical line shows its number on its
**first** visual row only; continuation rows show a blank gutter cell (this is standard, e.g.
Xcode/VS Code). So wrapping changes *vertical pixel layout* but **not** the line-number sequence.

**Wrap ON — layout (still viewport-only):**

1. Set the text container width = viewport content width (TextKit 2:
   `textContainer.size.width = clipView.bounds.width - gutterWidth`; container tracks width via
   `widthTracksTextView`-equivalent / `lineBreakMode = .byWordWrapping`). The framework breaks each
   logical line into multiple layout fragments — but **only for the lines you ask it to lay out**,
   i.e. the visible range. You never wrap the whole 1 M-line document.
2. For the visible logical lines, lay out fragments and stack their rects to get the visible block's
   pixel height. Caret/selection (PRP-02) already map byte offset → glyph rect; with wrap on, a
   logical line just yields taller geometry — no API change, just more fragments.

**Wrap ON — scroll metrics (the estimation trick):** with wrap on, total document pixel height is
unknown without laying out every line, which we refuse to do (P4). So estimate:

- `estimatedHeight = lineCount * averageVisualRowsPerLine * lineHeight`, where
  `averageVisualRowsPerLine` is sampled from the **visible** lines (or a small fixed sample) — e.g.
  `ceil(avgLineWidthPx / containerWidth)`. Start at `1.0` and refine as lines are measured.
- Maintain a small LRU `wrapCache: [logicalLine: visualRowCount]` for lines that have actually been
  laid out (i.e. scrolled through). Use exact counts for cached lines and the estimate for the rest
  when computing the scroll thumb size and converting scroll-offset → top visible line.
- This mirrors PRP-02's existing height **estimation** for the unwrapped case; you are extending the
  same estimator with a per-line row multiplier. The scroller stays "good enough"; tiny thumb drift
  as the estimate refines is acceptable (same trade PRP-02 already makes).

**Wrap OFF (default):** one logical line = one visual row. The text container width is "infinite"
(no wrapping); the `DocumentView` is as wide as the **widest laid-out line**, and the
`NSScrollView` shows a **horizontal scroller** for long lines. PRP-02 already sizes document width;
ensure horizontal scroll is enabled (`scrollView.hasHorizontalScroller = true`). The gutter, being a
ruler/sibling pinned left, does **not** scroll horizontally.

**Toggle:** flipping `softWrap` reconfigures the text container width (finite vs infinite),
invalidates the visible layout + the height estimate, and repaints. Caret stays on the same byte
offset; PRP-02 re-derives its rect from the new layout.

### 4.5 Indentation

Two config knobs live in a small `IndentSettings` struct: `useSpaces: Bool`, `width: Int` (spaces
per indent level / tab display width). One indent "unit" = `useSpaces ? String(repeating:" ",
count: width) : "\t"`.

- **Auto-indent on newline:** when the user presses Return, copy the **leading whitespace** of the
  current logical line and insert it after the newline. Pure EditKit insert; one undo coalesced unit
  with the newline. (Smart/electric indent for `{`/`:` is out of scope — leading-whitespace copy
  only.)
- **Indent selection (Tab on multi-line selection):** prepend one indent unit to the start of every
  logical line that the selection touches. If the selection is empty or single-line, Tab inserts one
  unit at the caret instead (normal tab behavior).
- **Outdent (Shift-Tab):** remove up to one indent unit (`width` spaces, or one leading tab) from
  the start of each touched line. Lines with less leading whitespace lose what they have; no error.
- **Reflow (on request):** convert **all** existing leading whitespace in a range (default: whole
  document, or selection) to the chosen style/width — e.g. tabs→spaces or re-tab to a new width,
  preserving each line's indent **level**. This is **one EditKit transaction = one undo step**.

All four are computed as plain text edits and applied through **EditKit (PRP-03)** so undo,
multi-cursor, and the line index stay consistent. RenderKit here only computes the edit and the new
selection; EditKit applies it. Indent/outdent must **preserve and shift the selection** so repeated
Tab keeps the same lines selected.

**Gotcha — visual tab width:** a tab character should render `width` columns wide. TextKit/Core Text
need a tab stop set every `width * spaceAdvance` points, else tabs render as a single default stop.
Set default tab stops on the paragraph style used for layout.

---

## 5. Files

Create under `Editor/Sources/RenderKit/`:

- `Presentation/GutterView.swift` — the line-number gutter (`NSRulerView` subclass or sibling view).
- `Presentation/InvisiblesRenderer.swift` — draws whitespace glyphs over visible lines.
- `Presentation/WrapController.swift` — soft-wrap on/off, container width, row-count estimation/cache.
- `Presentation/Indenter.swift` — computes auto-indent / indent / outdent / reflow edits.
- `Presentation/IndentSettings.swift` — `IndentSettings` struct + defaults.
- `Presentation/PresentationConfig.swift` — observable bundle: `showInvisibles`, `softWrap`,
  `showGutter`, `IndentSettings`, plus the gutter **marker seam** protocol.

Modify:

- `Editor/Sources/RenderKit/DocumentView.swift` (PRP-02) — install the gutter, route invisibles
  draw, ask `WrapController` for container width, handle Tab/Shift-Tab/Return key intents.
- `Editor/Sources/RenderKit/Viewport.swift` (PRP-02) — accept a per-line visual-row multiplier from
  `WrapController` when estimating height and mapping scroll offset → visible logical line.

Tests under `Editor/Tests/RenderKitTests/`:

- `GutterViewTests.swift`, `WrapControllerTests.swift`, `IndenterTests.swift`,
  `IndentSettingsTests.swift`.

---

## 6. Steps

### Step 1 — Config + indent settings + marker seam

**Goal:** one observable place for all presentation toggles, and the documented gutter-marker seam.

**Do:**
1. Create `IndentSettings.swift` with `struct IndentSettings: Equatable` (`useSpaces`, `width`,
   computed `unit: String`) and `static let `default`` (`useSpaces: true, width: 4`).
2. Create `PresentationConfig.swift` with an `@Observable` (or `ObservableObject`) `PresentationConfig`
   holding `showGutter`, `showInvisibles`, `softWrap`, `indent: IndentSettings`.
3. In the same file, declare the **marker seam** — a protocol the gutter will query but whose logic
   lives in a later layer. No implementation here.

**Code sketch:**
```swift
public struct IndentSettings: Equatable, Sendable {
    public var useSpaces: Bool
    public var width: Int                          // columns per indent / tab display width
    public var unit: String { useSpaces ? String(repeating: " ", count: width) : "\t" }
    public static let `default` = IndentSettings(useSpaces: true, width: 4)
}

@Observable public final class PresentationConfig {
    public var showGutter = true
    public var showInvisibles = false
    public var softWrap = false                    // OFF by default → horizontal scroll
    public var indent: IndentSettings = .default
}

/// SEAM (PRP-00 §6): later layers (git, diagnostics, bookmarks) supply gutter markers.
/// The gutter reserves a lane and asks this provider per visible line. The core ships
/// NO implementation — this is a pure extension point with no higher-level logic.
public protocol GutterMarkerProvider: AnyObject {
    /// Markers for a logical line (0-based). Return [] when none. Drawn in the reserved lane.
    func markers(forLine line: Int) -> [GutterMarker]
}
public struct GutterMarker: Sendable { public var symbol: String; public var color: NSColor }
```

**Acceptance check:** `IndentSettingsTests` asserts `IndentSettings(useSpaces:false,width:4).unit ==
"\t"` and `(useSpaces:true,width:2).unit == "  "`. Module compiles.

---

### Step 2 — Gutter view: width + numbers, synced to the viewport

**Goal:** a left gutter that draws correct, top-left-aligned line numbers for exactly the visible
logical lines, recomputing on scroll and on edit.

**Do:**
1. Create `GutterView` as an `NSRulerView` subclass (orientation `.vertical`) installed via
   `scrollView.verticalRulerView` + `rulersVisible = true`. Hold weak refs to `lineIndex`,
   `Viewport`, `PresentationConfig`, and the primary-caret accessor.
2. Implement `requiredThickness`/`ruleThickness` = `digitsWidth(lineIndex.lineCount) + padding +
   markerLaneWidth`. Recompute when `lineCount` crosses a power of ten.
3. Override `drawHashMarksAndLabels(in:)`: ask `Viewport` for the visible logical line range and, for
   each, ask `lineMetrics` for its y; draw the 1-based number right-aligned in the digit lane.
4. Reserve `markerLaneWidth` on the left as the **marker seam** (drawn empty for now; if a
   `GutterMarkerProvider` is set, draw its markers — provider is nil by default).
5. Set `clientView = documentView` so the ruler tracks the document's scroll automatically.

**Code sketch:**
```swift
final class GutterView: NSRulerView {
    weak var lineIndex: LineIndex?
    weak var viewport: Viewport?
    var config: PresentationConfig!
    var primaryCaretLine: () -> Int = { 0 }
    weak var markerProvider: GutterMarkerProvider?   // SEAM, nil by default

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let vp = viewport, let idx = lineIndex else { return }
        let visible = vp.visibleLineRange()                 // logical lines, O(log n)
        let caretLine = primaryCaretLine()
        for line in visible {
            let y = vp.yPosition(ofLine: line)              // shared metrics → perfect sync
            if line == caretLine { drawCurrentLineBand(atY: y) }
            drawNumber(line + 1, atY: y, height: vp.lineHeight)
            markerProvider?.markers(forLine: line).forEach { drawMarker($0, atY: y) }
        }
    }
    var markerLaneWidth: CGFloat = 14   // reserved; no logic
}
```

**Acceptance check:** Launch the demo harness on `million.txt`: numbers render beside lines, start at
1, match the text rows; scrolling to line 500,000 shows `500001`-area numbers aligned to their text;
inserting a newline at top shifts all subsequent numbers by one (re-derived from `lineIndex`, no
stale cache). `GutterViewTests` asserts `digitsWidth(lineCount: 1_000_000)` reserves 7 digits and
that `requiredThickness` grows when `lineCount` goes 999→1000.

---

### Step 3 — Current-line highlight

**Goal:** the logical line containing the primary caret is visibly highlighted in the gutter (and an
optional full-width row band in the document).

**Do:**
1. In `GutterView.drawCurrentLineBand`, fill the gutter row at the caret line with a subtle color
   (`NSColor.selectedTextBackgroundColor` at low alpha or `NSColor.gridColor`).
2. In `DocumentView` (PRP-02), optionally fill the same y-band across the content width before
   drawing text, gated on a `config`-driven flag (default on). Use the shared `yPosition(ofLine:)`.
3. Repaint both on caret move: subscribe to PRP-02's caret-changed signal and set
   `needsDisplay = true` on gutter + document (cheap; visible-only).

**Acceptance check:** Moving the caret with arrow keys moves the highlighted band line-for-line; the
band stays correctly aligned after scrolling and after soft-wrap toggling (Step 5). Visual check in
harness.

---

### Step 4 — Invisibles overlay + toggle

**Goal:** when `showInvisibles` is on, spaces/tabs/newlines render as dim glyphs without changing
layout; toggling is instant.

**Do:**
1. Create `InvisiblesRenderer` with `draw(line:layout:in:font:color:)` that, given a visible line's
   bytes and its laid-out glyph geometry, draws `·`/`→`/`¬` at the right x for each space/tab/newline.
2. Get per-character x from the layout: TextKit 2 fragment glyph positions, or Core Text
   `CTLineGetOffsetForStringIndex`. Draw in `NSColor.tertiaryLabelColor`. One dot per space; one
   arrow at the tab's start x; one `¬` at end-of-line x.
3. In `DocumentView.draw`, after text, call the renderer for each visible line iff
   `config.showInvisibles`. Do not alter any metric.
4. Wire a toggle entry point (`config.showInvisibles.toggle()` → `needsDisplay = true`).

**Code sketch:**
```swift
struct InvisiblesRenderer {
    func draw(line: LineLayout, font: NSFont, color: NSColor, in ctx: CGContext) {
        for (i, scalar) in line.text.unicodeScalars.enumerated() where scalar.isWhitespaceGlyph {
            let x = line.xOffset(ofCharacter: i)               // from the existing layout
            let g: String = scalar == " " ? "·" : scalar == "\t" ? "→" : "¬"
            g.draw(at: CGPoint(x: line.rect.minX + x, y: line.rect.minY),
                   withAttributes: [.font: font, .foregroundColor: color])
        }
    }
}
```

**Acceptance check:** Harness on a file mixing tabs and spaces: toggling invisibles shows `·` for
each space, `→` at each tab, `¬` at line ends; caret x-positions and line wrapping are **unchanged**
with invisibles on vs off (proves no metric drift). Toggle latency is a single repaint.

---

### Step 5 — Soft-wrap controller: container width + viewport-only layout

**Goal:** `WrapController` drives wrap on/off by setting the text container width and reports a
per-line visual-row count; layout stays visible-range-only.

**Do:**
1. Create `WrapController` holding `config`, `containerWidth: CGFloat`, and a
   `wrapCache: [Int: Int]` (logical line → measured visual rows, small LRU).
2. `func containerWidth(forViewport width: CGFloat, gutter: CGFloat) -> CGFloat`: returns
   `config.softWrap ? (width - gutter) : .greatestFiniteMagnitude` (infinite ⇒ no wrap ⇒ horizontal
   scroll).
3. `func visualRows(forLine:layout:) -> Int`: when laying out a visible line, store the actual
   fragment count in `wrapCache` and return it.
4. On toggle, clear `wrapCache`, recompute container width, ask PRP-02 to relayout the visible range,
   and invalidate the height estimate (Step 6). Caret offset is preserved; PRP-02 re-derives rect.
5. Configure horizontal scrolling: `scrollView.hasHorizontalScroller = !config.softWrap` (wrap on ⇒
   no horizontal scroll needed).

**Code sketch:**
```swift
final class WrapController {
    var config: PresentationConfig
    private var wrapCache: [Int: Int] = [:]      // exact rows for lines we've laid out
    func containerWidth(viewport: CGFloat, gutter: CGFloat) -> CGFloat {
        config.softWrap ? max(1, viewport - gutter) : .greatestFiniteMagnitude
    }
    func recordVisualRows(line: Int, count: Int) { wrapCache[line] = count }   // refines estimate
    func cachedRows(line: Int) -> Int? { wrapCache[line] }
    func reset() { wrapCache.removeAll() }
}
```

**Acceptance check:** `WrapControllerTests`: with `softWrap=false`, `containerWidth` is
`.greatestFiniteMagnitude`; with `softWrap=true`, it equals `viewport - gutter`. Harness: a file
with a 5,000-char line — wrap ON shows it wrapped to several rows within the window (no horizontal
scroller); wrap OFF shows one row with a horizontal scroller; the gutter number appears only on the
first wrapped row, continuation rows blank.

---

### Step 6 — Wrap-aware scroll metrics (height estimation)

**Goal:** keep the scroll thumb correct under wrap **without** laying out the whole document, by
extending PRP-02's height estimator with a per-line visual-row multiplier.

**Do:**
1. In `Viewport` (PRP-02), add a `rowsPerLine(_:) -> Int` hook backed by `WrapController`:
   exact (cached) count if known, else the current average estimate.
2. `estimatedDocumentHeight = Σ rowsPerLine(line) ≈ lineCount * avgRows * lineHeight`, where
   `avgRows` is sampled from visible/cached lines (start 1.0, refine as lines are measured).
3. When mapping scroll-offset → top visible logical line, walk the estimate (cached rows where
   known) the same way PRP-02 already maps offset→line for the unwrapped case.
4. After scrolling through new lines and caching their real row counts, recompute `avgRows`; small
   thumb drift as it refines is accepted (documented, same trade as PRP-02's existing estimate).
5. With `softWrap=false`, `rowsPerLine` is always 1 — estimator reduces exactly to PRP-02's.

**Code sketch:**
```swift
extension Viewport {
    func rowsPerLine(_ line: Int) -> Int { wrap.cachedRows(line: line) ?? averageRows }
    func estimatedHeight() -> CGFloat {
        guard wrap.config.softWrap else { return CGFloat(lineIndex.lineCount) * lineHeight }
        return CGFloat(lineIndex.lineCount) * CGFloat(averageRows) * lineHeight   // refined live
    }
}
```

**Acceptance check:** Harness on `million.txt` with wrap ON: the thumb is a plausible size, dragging
it jumps to roughly the right region, and flicking scroll stays at 60 fps with no blank frames (P4) —
i.e. no full-document layout happened. `WrapControllerTests` checks that exact cached counts override
the average in `estimatedHeight`/`rowsPerLine`.

---

### Step 7 — Indenter: auto-indent, indent, outdent

**Goal:** compute the text edits + new selection for Return auto-indent, Tab indent, and Shift-Tab
outdent, applied via EditKit as proper undo units.

**Do:**
1. Create `Indenter` with `let settings: () -> IndentSettings` and a `lineIndex`.
2. `autoIndentInsertion(atCaret:) -> Edit`: read leading whitespace of the caret's logical line,
   return an insert of `"\n" + leadingWS` (so EditKit applies newline+indent as one coalesced unit).
3. `indent(selection:) -> (edits:[Edit], newSelection)`: for each logical line the selection touches,
   insert `settings().unit` at the line start; shift the selection to keep the same lines selected.
   Empty/single-line selection ⇒ insert one unit at the caret instead.
4. `outdent(selection:) -> (edits:[Edit], newSelection)`: for each touched line, delete up to one
   leading unit (`width` spaces or one `\t`); lines with less lose what they have.
5. In `DocumentView` (PRP-02 key handling), route `insertNewline:` → autoIndent, `insertTab:` →
   indent, `insertBacktab:` (Shift-Tab) → outdent, each applied through **EditKit** so undo +
   line index update happen there.

**Code sketch:**
```swift
struct Indenter {
    let settings: () -> IndentSettings
    let lineIndex: LineIndex
    func indent(_ sel: Selection, in buf: BufferReader) -> (edits: [Edit], sel: Selection) {
        let lines = lineIndex.lines(touchedBy: sel)
        let unit = settings().unit
        let edits = lines.map { Edit.insert(unit, at: lineIndex.offset(ofLine: $0)) }
        return (edits, sel.shiftedForInserts(unit.utf8.count, perLine: lines))
    }
    func outdent(_ sel: Selection, in buf: BufferReader) -> (edits: [Edit], sel: Selection) { … }
    func autoIndentNewline(atCaret c: Int, in buf: BufferReader) -> Edit {
        let lead = buf.leadingWhitespace(ofLineContaining: c)
        return .insert("\n" + lead, at: c)
    }
}
```

**Acceptance check:** `IndenterTests` (pure, no UI): given lines `["foo","  bar","baz"]` with
spaces width 2: Tab on a selection spanning all three prepends `"  "` to each; Shift-Tab removes one
level (`bar` loses its indent, `foo`/`baz` unchanged if none); Return at end of `  bar` inserts
`"\n  "`. Each operation is **one** EditKit transaction → one undo (assert the undo stack grows by 1).

---

### Step 8 — Reflow existing indentation (one undo step)

**Goal:** rewrite all leading whitespace in a range to a target style/width as a single EditKit
transaction.

**Do:**
1. Add `Indenter.reflow(range:to:) -> [Edit]`: for each logical line in `range`, parse its leading
   whitespace, compute its indent **level** (expand tabs at the *source* width to columns, divide by
   source level size), then emit the new leading whitespace in `target` style/width that preserves
   that level. Body text untouched.
2. Default range = whole document; allow a selection-scoped range.
3. Apply the whole edit list as **one** EditKit transaction (single undo entry). Update selection to
   stay sensible (keep caret on its logical line).
4. Expose `DocumentView.reflowIndentation(to:)` to be wired to a View menu command (menu lives in
   PRP-08; here just the entry point).

**Code sketch:**
```swift
extension Indenter {
    func reflow(range: Range<Int>, to target: IndentSettings, source: IndentSettings) -> [Edit] {
        range.compactMap { line in
            let (oldWS, bodyStart) = lineIndex.leadingWhitespace(of: line)
            let level = indentLevel(oldWS, columns: source.width)
            let newWS = String(repeating: target.unit, count: level)
            guard newWS != oldWS else { return nil }
            return .replace(lineIndex.offset(ofLine: line) ..< bodyStart, with: newWS)
        }
    }
}
// caller: editKit.transaction { indenter.reflow(...).forEach(apply) }   // ONE undo step
```

**Acceptance check:** `IndenterTests`: a doc indented with tabs (level 0/1/2) reflowed to spaces
width 4 yields leading `""`, `"    "`, `"        "` with bodies intact; reflow is exactly **one**
undo entry and a single redo restores the spaces version. Mixed tabs+spaces normalize by column
level, not by naive character swap.

---

## 7. Tests

Add under `Editor/Tests/RenderKitTests/`:

- `IndentSettingsTests.swift` — `unit` for tabs vs spaces; default = spaces/4.
- `GutterViewTests.swift` — `digitsWidth`/`requiredThickness` for line counts crossing powers of ten;
  visible-range numbers are 1-based and derive from `lineIndex` (no stale cache after an insert).
- `WrapControllerTests.swift` — `containerWidth` for wrap on/off; `cachedRows` overrides `averageRows`
  in height estimation; toggle resets the cache.
- `IndenterTests.swift` — auto-indent copies leading WS; indent/outdent multi-line selection with
  selection preserved; outdent floor at zero; **reflow is one transaction** (assert undo depth +1
  per op, via an EditKit test double / spy).
- **Perf assertion (P3):** with a 1,000,000-line buffer and `softWrap=true`, a single keystroke +
  gutter/visible re-layout completes < 8 ms (XCTest `measure`, visible-range-only — fails if any path
  iterates all lines).

---

## 8. Definition of done

- [ ] Gutter draws accurate 1-based line numbers for the visible range, synced on scroll and on edit,
      with width growing as `lineCount` grows; numbers come from `LineIndex` (no stale cache).
- [ ] Current logical line is highlighted in the gutter (and optional document band), tracking the
      primary caret across scroll and wrap.
- [ ] Gutter reserves a documented **marker lane / `GutterMarkerProvider` seam** with **no** marker
      logic in the core (PRP-00 §6 compliant).
- [ ] Invisibles toggle draws `·`/`→`/`¬` for space/tab/newline with **zero** metric change.
- [ ] Soft-wrap toggles: ON wraps long lines to viewport width (continuation rows have blank gutter,
      number on first row only); OFF gives horizontal scrolling on long lines.
- [ ] Wrap layout and gutter are **viewport-only**: no full-document layout; scroll metrics use the
      per-line row estimate/cache; P4 (60 fps) holds on `million.txt` with wrap on.
- [ ] Indent settings configurable (tabs/spaces + width); auto-indent copies previous line's leading
      whitespace on Return.
- [ ] Tab/Shift-Tab indent/outdent a multi-line selection, preserving the selection; single-line/empty
      selection inserts one unit at the caret.
- [ ] Reflow rewrites existing indentation to a chosen style/width as **one** undo step (via EditKit).
- [ ] All §7 tests pass; the P3 perf assertion passes.

---

## 9. Manual verification

Run from `Editor/`:

```sh
swift build
swift test --filter RenderKitTests          # gutter/wrap/indent unit + P3 perf
```

In the RenderKit demo harness (the window PRP-02 added):

```sh
swift run RenderKitDemo Bench/corpus/million.txt
```

1. **Gutter:** numbers appear left of text, start at 1, align to rows. Scroll to the end — numbers
   near `1000000` align correctly. Type a newline at the top — every following number shifts by one.
2. **Current line:** arrow up/down — the highlighted gutter band follows the caret.
3. **Invisibles:** toggle (View menu / shortcut) — `·`/`→`/`¬` appear; caret x and wrapping unchanged.
4. **Soft-wrap:** open `Bench/corpus/source.swift` (or a file with a very long line). Toggle wrap ON
   — the long line wraps inside the window, no horizontal scroller, gutter number only on the first
   wrapped row. Toggle OFF — one row, horizontal scroller appears. Scroll stays fluid both ways.
5. **Indent:** select several lines, press Tab (each line indents, selection kept), Shift-Tab
   (outdents). Press Return mid-file on an indented line — the new line keeps the indent. **Cmd-Z
   once** undoes the whole indent/outdent/reflow as a single step.
6. **Reflow:** with a tab-indented file and spaces/4 settings, invoke "Reflow Indentation" — all
   leading whitespace becomes spaces preserving levels; one Cmd-Z reverts it entirely.

**Proof of success:** every box in §8 is observable above, `swift test` is green including the P3
measure, and scrolling `million.txt` with wrap on shows no blank frames (Instruments Core Animation
fps ≈ 60), confirming layout stayed viewport-only.
