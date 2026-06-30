# PRP-02 — Viewport Renderer: DocumentView, Caret & Selection

| | |
|---|---|
| **ID** | PRP-02 |
| **Title** | RenderKit — viewport-only text view, caret, selection, scrolling |
| **Module(s)** | `RenderKit` (new), consumes `BufferKit` (PRP-01) |
| **Depends on** | PRP-01 (BufferKit: `DocumentBuffer` actor, line index, async line reads) |
| **Status** | TODO |

---

## 2. Objective

Deliver `RenderKit`: a custom layer-backed `NSView` (`DocumentView`) hosted in an `NSScrollView`
that **lays out and draws only the visible lines** of a document. It pulls the visible line range
from `DocumentBuffer` asynchronously, renders it with **TextKit 2** (Core Text per-line as the
documented fallback), and shows a **precise caret** and **selection** that survive scrolling on a
1,000,000-line file at 60 fps (120 fps on ProMotion). This PRP renders and navigates; it does
**not** mutate the buffer — it exposes the seams that PRP-03 (EditKit) plugs into.

---

## 3. Contract coverage

Satisfies these `../PRP.md` behaviors and perf targets:

- **§2 Caret is precise.** Click-to-position, arrow keys, word-jump, line-jump, doc start/end;
  one visible character = one caret step (grapheme clusters), correct around emoji/accents.
  → Steps 7–9.
- **§2 Selection.** Extend by character/word/line/paragraph, select-all; selection survives
  scrolling. (Replace-selection-by-typing is the *seam*; the mutation lives in PRP-03.)
  → Steps 10–11.
- **§2 Scrolling is smooth.** Flick/drag a 1 M-line file, no blank flashes, no stutter on
  jump-to-end; virtual scroll metrics from the line index. → Steps 3–6.
- **§7 P3 (typing latency < 8 ms).** Render must be cheap enough that PRP-03's per-keystroke
  redraw stays sub-frame: viewport-only relayout + dirty-rect invalidation only. → Steps 5, 12.
- **§7 P4 (scroll 1 M lines, sustained 60 fps, no blank frames).** Primary target. → Steps 4–6 + perf test.
- **§7 P5 (first-paint contribution).** First visible-range paint happens from the first
  `DocumentBuffer` partial result; never wait for whole-document layout. → Steps 4, 6.
- **§7 P12-adjacent** — not owned here, but the render path must not block the main thread so the
  palette stays summonable; all large reads are `async`. → Step 4.
- **Seams (PRP-00 §6 "No TODO without a seam").** `DocumentViewDelegate`, `RenderHost`,
  `CaretController` hooks for EditKit; gutter-region reservation seam for PRP-07. → Steps 2, 12.

---

## 4. Background the executor needs

Assume you do **not** know AppKit or TextKit 2. Read this section before writing code.

### 4.1 The AppKit view/scroll stack

- **`NSView`** is a rectangular drawing/event region. You subclass it and override
  `draw(_ dirtyRect: NSRect)` to paint, and key/mouse event methods to handle input.
- **Coordinate systems.** AppKit is **bottom-left origin by default** (y grows up). Text editors
  want **top-left, y grows down**: override `isFlipped` to return `true`. Do this — every offset
  math below assumes flipped coordinates (line 0 at y=0).
- **`NSScrollView`** provides the scrollers and a **clip view** (`NSClipView`, the
  `contentView`). It scrolls its `documentView` (our `DocumentView`) by changing the clip view's
  `bounds.origin`. The `documentView` declares its **full** size via its `frame`; the scroll view
  only ever *shows* a window onto it. The visible portion is `scrollView.contentView.bounds`
  (a.k.a. `documentVisibleRect`).
- **Layer-backed.** Set `wantsLayer = true` so drawing is GPU-composited and scrolling is cheap.
  Also set `layerContentsRedrawPolicy = .onSetNeedsDisplay` so AppKit does **not** auto-redraw the
  whole layer on bounds change — we control invalidation.
- **Responsive scrolling / overdraw.** AppKit may ask us to draw a band slightly larger than the
  visible rect ("overdraw") for smooth scrolling; honor `dirtyRect`, and implement
  `prepareContent(in:)` to pre-render an overdraw band (see Step 6).
- **Gotcha:** an `NSView` taller than ~2^24 px hits a CALayer size ceiling. A 1 M-line file at
  ~17 px/line is ~17 M px — **over the limit**. We must NOT make the frame literally that tall.
  We use a **scaled / virtualized scroll** (Step 4): cap the layer height and remap the scroller.

### 4.2 The "virtual scroll" trick (core of P4)

The document view's *logical* height is `lineCount * lineHeight`. If that exceeds a safe layer
ceiling (call it `maxLayerHeight`, e.g. 1_000_000 px), we **do not** size the frame to the logical
height. Instead:

- Frame height = `min(logicalHeight, maxLayerHeight)`.
- We keep a `scrollScale = logicalHeight / frameHeight` (≥ 1).
- When the clip view scrolls to frame-y `fy`, the **logical** top is `fy * scrollScale`. The first
  visible line = `floor(logicalTop / lineHeight)`.
- We only ever layout/draw the lines in the visible band, positioned at their *frame* y. This
  keeps the layer small while letting the scroller address all 1 M lines.

For the common case where `logicalHeight ≤ maxLayerHeight`, `scrollScale == 1` and it is a plain
1:1 mapping (preferred — exact pixel scrolling). Document the scaled mode as the large-file path.

### 4.3 Line metrics from BufferKit (PRP-01)

`BufferKit` exposes (assume these signatures from PRP-01; if names differ, adapt and note it):

```swift
actor DocumentBuffer {
    var lineCount: Int { get async }
    /// UTF-8 bytes of lines [range], LF-normalized, no trailing newline per line.
    func lines(_ range: Range<Int>) async -> [LineSlice]
    /// Byte offset of the first byte of line `index`.
    func byteOffset(ofLine index: Int) async -> Int
    /// (line, columnByte) for a buffer byte offset.
    func position(ofByteOffset offset: Int) async -> (line: Int, columnByte: Int)
}
struct LineSlice { let index: Int; let bytes: ArraySlice<UInt8> /* or String */ }
```

For **non-wrapped** layout (this PRP), every line is one row of height `lineHeight`, so
`logicalHeight = lineCount * lineHeight` exactly — no per-line measurement needed for vertical
metrics. (Soft-wrap, which makes height an *estimate*, is **PRP-07**; leave the seam.)
`lineHeight` is derived once from the monospace font (Step 3).

### 4.4 TextKit 2 (default rendering engine)

TextKit 2 is Apple's modern text layout system (macOS 12+). Key types:

- **`NSTextContentManager` / `NSTextContentStorage`** — owns the text model and vends
  `NSTextElement`s (paragraphs). Backed by an `NSTextStorage` (an `NSAttributedString`).
- **`NSTextLayoutManager`** — lays text out into **`NSTextLayoutFragment`**s (a laid-out
  paragraph) on demand. It is **lazy and viewport-friendly**: you give it a *viewport* and it
  only builds fragments for that region.
- **`NSTextViewportLayoutController`** — the bridge that, given a viewport rect, calls back with
  the fragments to draw via `enumerateTextLayoutFragments`/its delegate
  `NSTextViewportLayoutControllerDelegate`. This is the API that makes "lay out only the visible
  range" first-class. We feed it **only the visible line range's text**.
- **`NSTextSelection` / `NSTextSelectionNavigation`** — TextKit 2's selection + caret navigation
  engine. It moves selections by `.character`, `.word`, `.line`, `.paragraph`, `.document`
  destinations and is **grapheme-cluster correct** — this is how we get "one visible char = one
  caret step" around emoji/accents for free (satisfies §2 + PRP-00 §6).
- **`NSTextLayoutFragment.layoutFragmentFrame`** gives the fragment's rect; caret/selection rects
  come from `textLayoutManager.textSelectionSegmentFrame(...)` /
  `enumerateTextSegments(in:type:.standard)`.

**Why not feed TextKit 2 the whole document?** Because building an `NSTextStorage` for 1 M lines
costs memory and time and defeats P4/P9. Instead we run TextKit 2 over a **windowed content
storage** holding only the visible (+overdraw) lines, and translate coordinates ourselves
(Step 5). The content manager is rebuilt/refilled as the viewport moves.

### 4.5 Core Text (documented fallback)

If the Step-13 benchmark shows TextKit 2 cannot hold 60 fps on the 1 M-line scroll (P4),
fall back to **Core Text per visible line**:

- For each visible line, build a `CTLine` via `CTLineCreateWithAttributedString` and draw it with
  `CTLineDraw(line, ctx)` at the line's baseline. `CTLineGetStringIndexForPosition` /
  `CTLineGetOffsetForStringIndex` give click↔offset hit testing; iterate grapheme clusters with
  Swift `String.Index` to keep caret steps correct.
- Core Text per-line is dead simple and extremely fast for the non-wrapped viewport case; the cost
  is we re-implement selection geometry and navigation by hand (which TextKit 2 gives us).

**Decision: default to TextKit 2** (less hand-rolled selection logic, future-proofs soft-wrap in
PRP-07). The renderer is built behind a `LineRenderer` protocol (Step 5) so the engine is
swappable; ship `TextKit2LineRenderer` and keep `CoreTextLineRenderer` as the documented fallback,
selected by a benchmark gate (Step 13).

### 4.6 Caret / selection terminology

- A **caret** is a zero-length selection at a byte offset. Store the model as **buffer byte
  offsets** (PRP-00 §6); convert to grapheme steps only here at the interaction layer.
- **Affinity**: at a soft-wrap boundary (PRP-07) a caret can sit at end-of-line-N or
  start-of-line-N+1; store an `affinity` flag now (unused until wrap) — leave the seam.
- Blinking caret: a repeating `Timer` (~530 ms, the macOS default
  `NSTextInsertionPointBlinkPeriodOn`) toggling a `caretVisible` bool and invalidating the caret
  rect only.

---

## 5. Files

Create under `Editor/Sources/RenderKit/`:

- `RenderKit/DocumentView.swift` — the `NSView` subclass: drawing, events, viewport math.
- `RenderKit/RenderHost.swift` — `NSScrollView` wrapper + public entry type `DocumentRenderView`.
- `RenderKit/ViewportMetrics.swift` — line-height, visible-range, virtual-scroll math (pure, testable).
- `RenderKit/LineRenderer.swift` — `LineRenderer` protocol + shared types (`RenderLine`, theme).
- `RenderKit/TextKit2LineRenderer.swift` — default TextKit 2 engine.
- `RenderKit/CoreTextLineRenderer.swift` — fallback Core Text engine.
- `RenderKit/CaretController.swift` — caret model, blink, navigation (char/word/line/doc).
- `RenderKit/SelectionModel.swift` — selection model + extend ops; the EditKit seam.
- `RenderKit/DocumentViewDelegate.swift` — delegate protocol (the seam PRP-03 implements).

Create under `Editor/Tests/RenderKitTests/`:

- `ViewportMetricsTests.swift`, `CaretNavigationTests.swift`, `SelectionTests.swift`,
  `ScrollPerfTests.swift`.

Modify:

- `Editor/Package.swift` — add the `RenderKit` library target (depends on `BufferKit`) and the
  `RenderKitTests` test target.

---

## 6. Steps

### Step 1 — Add the RenderKit target

**Goal:** RenderKit compiles as an SPM module that depends on BufferKit.

**Do:**
1. In `Editor/Package.swift`, add a `.target(name: "RenderKit", dependencies: ["BufferKit"])`.
2. Add `.testTarget(name: "RenderKitTests", dependencies: ["RenderKit", "BufferKit"])`.
3. Add `RenderKit` to `products` if BufferKit is a product, mirroring its style.
4. Create empty `RenderKit/RenderKit.swift` with `import AppKit` to force a buildable module.

**Code sketch:**
```swift
.target(name: "RenderKit", dependencies: ["BufferKit"]),
.testTarget(name: "RenderKitTests", dependencies: ["RenderKit", "BufferKit"]),
```

**Acceptance check:** `swift build` succeeds and `swift build --target RenderKit` lists RenderKit.

---

### Step 2 — Define the seams (delegate + public render type)

**Goal:** Declare the extension points PRP-03/PRP-07 attach to, with no higher-level logic inside.

**Do:**
1. In `DocumentViewDelegate.swift` define `protocol DocumentViewDelegate: AnyObject` with the
   editing/IME hooks EditKit (PRP-03) will implement: `insertText`, `deleteBackward`,
   selection-changed notification, and a "buffer mutated, relayout range" callback.
2. In `RenderHost.swift` declare `public final class DocumentRenderView: NSView` — the public
   façade that hosts the scroll view + `DocumentView`, and exposes `weak var editingDelegate`.
3. Add a gutter-reservation seam: `var leadingInset: CGFloat` on `DocumentView` (0 here; PRP-07
   sets it for the gutter). All x-coordinate math must add `leadingInset`.

**Code sketch:**
```swift
public protocol DocumentViewDelegate: AnyObject {
    func documentView(_ v: DocumentView, insertText: String, replacing: Range<Int>) // byte range
    func documentViewDeleteBackward(_ v: DocumentView)
    func documentView(_ v: DocumentView, selectionDidChange sel: SelectionModel)
    /// Called by EditKit after a mutation so the renderer drops cached lines for `byteRange`.
    func documentView(_ v: DocumentView, didMutate byteRange: Range<Int>)
}
```

**Acceptance check:** Module compiles; `DocumentRenderView` and `DocumentViewDelegate` are
`public` and visible from a test `@testable import RenderKit`.

---

### Step 3 — ViewportMetrics: line height & font (pure, testable)

**Goal:** Compute `lineHeight` and visible-line math without any view, so it is unit-testable.

**Do:**
1. In `ViewportMetrics.swift` make `struct ViewportMetrics`.
2. Compute `lineHeight` from a monospace font: `let f = NSFont.monospacedSystemFont(ofSize: 13,
   weight: .regular)`; `lineHeight = ceil(f.ascender - f.descender + f.leading)` (round up so
   rows never overlap; cache it).
3. Add `func visibleLineRange(visibleRect: CGRect, lineCount: Int, scrollScale: CGFloat) ->
   Range<Int>`: maps the clip-view rect to a logical line range (see §4.2), clamped to
   `0..<lineCount`. Pad by `overdrawLines` (e.g. 4) top & bottom.
4. Add `func frameHeight(lineCount:) -> (height: CGFloat, scrollScale: CGFloat)` implementing the
   `maxLayerHeight` cap (§4.2). For `logicalHeight ≤ maxLayerHeight` return `(logicalHeight, 1)`.
5. Add `func frameY(forLine:) -> CGFloat` and `func line(atFrameY:) -> Int` (inverse), both
   honoring `scrollScale`.

**Code sketch:**
```swift
struct ViewportMetrics {
    let lineHeight: CGFloat
    let maxLayerHeight: CGFloat = 1_000_000
    func frameHeight(lineCount n: Int) -> (CGFloat, CGFloat) {
        let logical = CGFloat(n) * lineHeight
        if logical <= maxLayerHeight { return (logical, 1) }
        return (maxLayerHeight, logical / maxLayerHeight)
    }
    func visibleLineRange(visibleRect r: CGRect, lineCount n: Int, scrollScale s: CGFloat) -> Range<Int> {
        let topLogical = r.minY * s, botLogical = r.maxY * s
        let first = max(0, Int((topLogical / lineHeight).rounded(.down)) - 4)
        let last  = min(n, Int((botLogical / lineHeight).rounded(.up)) + 4)
        return first..<max(first, last)
    }
}
```

**Acceptance check:** `ViewportMetricsTests` proves: for 1_000_000 lines `scrollScale > 1` and
`frameHeight == maxLayerHeight`; for 100 lines `scrollScale == 1`; `visibleLineRange` for a
800 px-tall rect at top returns roughly `0..<(48+pad)` lines at 17 px/line; round-trip
`line(atFrameY: frameY(forLine: k)) == k`.

---

### Step 4 — DocumentView skeleton + virtual frame + async line fetch

**Goal:** A flipped, layer-backed view sized by virtual metrics that pulls only the visible range
from `DocumentBuffer` asynchronously and caches it.

**Do:**
1. In `DocumentView.swift`: `final class DocumentView: NSView`. Override `isFlipped { true }`.
   In `init` set `wantsLayer = true`, `layerContentsRedrawPolicy = .onSetNeedsDisplay`.
2. Hold `let buffer: DocumentBuffer`, `var metrics: ViewportMetrics`, `var scrollScale: CGFloat`.
3. Implement `func updateFrameSize() async` — read `await buffer.lineCount`, compute
   `(h, scale)` via metrics, set `frame.size = NSSize(width: contentWidth, height: h)`,
   `scrollScale = scale`. Call on open and after PRP-03 mutations.
4. Add a small **line cache**: `var lineCache: [Int: RenderLine]` keyed by line index, plus a
   `currentVisible: Range<Int>`.
5. Implement `func ensureVisibleLinesLoaded()`: compute `visibleLineRange` from
   `enclosingScrollView?.contentView.bounds`; if it differs from what's cached, launch a
   `Task` that does `let slices = await buffer.lines(range)`, fills `lineCache`, evicts lines far
   outside the range, then `await MainActor.run { setNeedsDisplay(visibleRectForLines(range)) }`.
   Coalesce: cancel the previous in-flight fetch `Task` before starting a new one.
6. **Never** call `await` from `draw(_:)`. `draw` only paints what is already in `lineCache`; a
   not-yet-loaded line draws blank-but-correct-height (it gets repainted when the Task lands —
   this is the streaming-first-paint behavior, not a "blank frame" in the P4 sense because height
   is already correct, so no layout jump).

**Code sketch:**
```swift
final class DocumentView: NSView {
    override var isFlipped: Bool { true }
    private var fetchTask: Task<Void, Never>?
    func ensureVisibleLinesLoaded() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let range = metrics.visibleLineRange(visibleRect: clip.bounds, lineCount: cachedLineCount, scrollScale: scrollScale)
        guard range != currentVisible else { return }
        currentVisible = range
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            guard let self else { return }
            let slices = await buffer.lines(range)
            if Task.isCancelled { return }
            await MainActor.run {
                for s in slices { self.lineCache[s.index] = RenderLine(s) }
                self.evictOutside(range)
                self.setNeedsDisplay(self.rect(forLines: range))
            }
        }
    }
}
```

**Acceptance check:** Open `million.txt`: `frame.height == maxLayerHeight`,
`lineCache.count` stays small (≤ ~visible+overdraw+evict-slack, e.g. < 200), and the main thread
never blocks (no `await` reached from `draw`). Log the visible range on scroll and confirm it
tracks the scroller.

---

### Step 5 — LineRenderer protocol + draw() painting the viewport

**Goal:** Paint only visible lines via a swappable renderer; this is the cheap redraw path P3/P4 rely on.

**Do:**
1. In `LineRenderer.swift`: `protocol LineRenderer { func draw(line: RenderLine, at origin: CGPoint, in ctx: CGContext, theme: Theme) ; func xOffset(inLine: RenderLine, forByteColumn: Int) -> CGFloat ; func byteColumn(inLine: RenderLine, forX: CGFloat) -> Int }`.
   The last two are the hit-testing primitives caret/selection need (grapheme-correct).
2. `RenderLine` holds the line's text (`String`, decoded from the slice once) + cached engine
   object (a `CTLine` or `NSTextLayoutFragment`), built lazily on first draw.
3. In `DocumentView.draw(_ dirtyRect:)`:
   - Get `ctx = NSGraphicsContext.current!.cgContext`.
   - Fill background (theme).
   - Compute the line range intersecting `dirtyRect` (not the whole visible range — honor
     `dirtyRect` for cheap partial redraw — this is what keeps caret blink and single-line edits
     sub-frame for P3).
   - For each such line in `lineCache`, compute `origin = CGPoint(x: leadingInset, y:
     frameY(forLine:))` and call `renderer.draw(line:at:in:theme:)`.
   - Then draw selection rects (Step 11) and caret (Step 9) on top.
4. Hold `var renderer: LineRenderer` chosen at init (Step 13 decides which).

**Code sketch:**
```swift
override func draw(_ dirtyRect: NSRect) {
    let ctx = NSGraphicsContext.current!.cgContext
    theme.background.setFill(); dirtyRect.fill()
    let lines = metrics.lineRange(intersecting: dirtyRect, scrollScale: scrollScale)
    drawSelection(in: lines, ctx: ctx)
    for i in lines {
        guard let rl = lineCache[i] else { continue }
        renderer.draw(line: rl, at: CGPoint(x: leadingInset, y: metrics.frameY(forLine: i)), in: ctx, theme: theme)
    }
    drawCaretIfVisible(ctx: ctx)
}
```

**Acceptance check:** Opening a small file renders correct text top-to-bottom in flipped coords;
resizing the window repaints; a `setNeedsDisplay` of one line's rect repaints only that line
(verify by logging `dirtyRect`).

---

### Step 6 — Wire NSScrollView, scroll tracking & overdraw (P4 + P5)

**Goal:** Smooth virtual scrolling with no blank frames and first-paint from partial data.

**Do:**
1. In `RenderHost.swift` build the stack: `scrollView = NSScrollView()`,
   `scrollView.hasVerticalScroller = true`, `scrollView.contentView = NSClipView()` (flipped),
   `scrollView.documentView = documentView`, `scrollView.drawsBackground = true`,
   `scrollView.verticalScrollElasticity = .allowed`.
2. Observe scrolling: set `scrollView.contentView.postsBoundsChangedNotifications = true`, observe
   `NSView.boundsDidChangeNotification` from the clip view; in the handler call
   `documentView.ensureVisibleLinesLoaded()` and `documentView.setNeedsDisplay(...)` for the new
   band. (Cheap: fetch is coalesced/async per Step 4.)
3. Override `documentView.prepareContent(in proposedRect:)` to expand the prepared rect by an
   overdraw band (e.g. one screen height) and pre-fetch those lines, so a flick has lines ready
   before they scroll on screen → **no blank frames**.
4. For **jump-to-end** (Cmd-Down / scroll to bottom): set clip bounds to the max; because frame
   height is virtualized and height-per-line is exact, the scroller lands precisely and
   `ensureVisibleLinesLoaded` fetches the last band; lines paint at correct height immediately
   (blank-but-sized) then fill in < one fetch — assert no layout jump.
5. **First paint (P5 contribution):** as soon as `DocumentBuffer` returns the first visible-range
   partial (PRP-01 streams open), `draw` runs. Do not gate first paint on whole-doc indexing —
   only the visible range's line offsets are needed.

**Code sketch:**
```swift
NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
    object: scrollView.contentView, queue: .main) { [weak self] _ in
    self?.documentView.ensureVisibleLinesLoaded()
}
override func prepareContent(in rect: NSRect) {
    let band = rect.insetBy(dx: 0, dy: -rect.height) // one extra screen each way
    super.prepareContent(in: band)
    prefetchLines(for: band)
}
```

**Acceptance check:** Manual: flick `million.txt` top→bottom — text tracks the scroller, no white
gaps, scroller thumb is tiny and reaches the true last line. `ScrollPerfTests` (Step 13) asserts
sustained ≥ 60 fps frame interval. Jump-to-end shows the final lines with no visible relayout.

---

### Step 7 — CaretController: model + byte↔grapheme conversion

**Goal:** Caret stored as a buffer byte offset, moved by grapheme clusters, with click hit-testing.

**Do:**
1. In `CaretController.swift`: `final class CaretController` holding `var byteOffset: Int`,
   `var affinity: Affinity = .downstream` (seam for wrap), `weak var view: DocumentView?`.
2. `func point(forByteOffset:) -> CGPoint?` — uses `buffer.position(ofByteOffset:)` to get
   `(line, columnByte)`, then `renderer.xOffset(inLine:forByteColumn:)` + `frameY(forLine:)`.
3. `func byteOffset(forPoint p: CGPoint) async -> Int` — line = `metrics.line(atFrameY: p.y)`;
   load that line; `col = renderer.byteColumn(inLine:forX: p.x - leadingInset)`; return
   `await buffer.byteOffset(ofLine: line) + col`. **Hit-test must snap to grapheme boundaries** —
   the renderer's `byteColumn` returns a boundary, never the middle of a multi-byte char/emoji.
4. Grapheme stepping helpers operate on the *line's* `String`: use `String.index(after:)` /
   `index(before:)` over `Character`s, then convert the `String.Index` back to a UTF-8 byte
   column via `utf8.distance`. This guarantees one caret step = one visible character (§2).

**Code sketch:**
```swift
func nextGraphemeOffset(from off: Int) async -> Int {
    let (line, col) = await buffer.position(ofByteOffset: off)
    let s = lineString(line)
    guard let si = s.utf8Index(atByteColumn: col), si < s.endIndex else {
        return await buffer.byteOffset(ofLine: line + 1) // step to next line start
    }
    let next = s.index(after: si)            // one grapheme cluster
    return await buffer.byteOffset(ofLine: line) + s.utf8.distance(from: s.startIndex, to: next)
}
```

**Acceptance check:** `CaretNavigationTests` on a line `"a😀é\u{0301}b"`: stepping right from
offset 0 lands on byte boundaries 0→1→(after 😀)→(after combined é)→… i.e. **4 visible steps**,
never inside the emoji's 4 UTF-8 bytes or between base+combining mark.

---

### Step 8 — Keyboard navigation: arrows, word, line, doc

**Goal:** All §2 caret movements via keyboard, grapheme-correct, using AppKit's command routing.

**Do:**
1. In `DocumentView`, override `keyDown(_:)` → call `interpretKeyEvents([event])` so AppKit maps
   keys to `NSResponder` action selectors (`doCommand(by:)` route). This gives us standard Mac
   shortcuts for free.
2. Implement the responder action methods, each delegating to `CaretController`:
   `moveLeft/Right`, `moveUp/Down`, `moveWordLeft/Right` (Option+arrow),
   `moveToBeginningOfLine/EndOfLine` (Cmd+Left/Right), `moveToBeginningOfDocument/EndOfDocument`
   (Cmd+Up/Down). Up/Down preserve a **goal column** (remember target x; snap to nearest grapheme
   boundary on the new line).
3. Word motion: use TextKit 2 `NSTextSelectionNavigation.destinationSelection(...,
   destination: .word, ...)` when the TextKit2 renderer is active; for the Core Text fallback,
   implement word boundaries via `String.enumerateSubstrings(in:, options: .byWords)`.
4. After any move: clamp offset to `0...bufferByteLength`, reset blink (caret on), scroll the
   caret into view (`scrollToVisible(caretRect)`), invalidate old+new caret rects, notify the
   delegate `selectionDidChange`.

**Code sketch:**
```swift
override func keyDown(with e: NSEvent) { interpretKeyEvents([e]) }
override func moveRight(_ s: Any?) { Task { caret.byteOffset = await caret.nextGraphemeOffset(from: caret.byteOffset); afterMove() } }
override func moveToEndOfDocument(_ s: Any?) { Task { caret.byteOffset = await buffer.byteLength; afterMove() } }
```

**Acceptance check:** `CaretNavigationTests`: from a known offset, each action lands on the
expected byte offset on a fixture with emoji/accents and varied line lengths; Cmd+Down on
`million.txt` lands at the document end and scrolls there (covered with Step 6's jump-to-end).

---

### Step 9 — Caret drawing + blink

**Goal:** A precise, blinking insertion bar at the caret offset.

**Do:**
1. `func caretRect() -> CGRect?`: `point(forByteOffset: caret.byteOffset)` →
   `CGRect(x: p.x, y: p.y, width: 1, height: lineHeight)` (use 1 px, or 2 on Retina via
   `convertToBacking`).
2. Blink: a `Timer.scheduledTimer(withTimeInterval: 0.530, repeats: true)` toggling
   `caretVisible`; on toggle, `setNeedsDisplay(caretRect())` (invalidate **only** the caret rect —
   keeps blink off the hot path, protects P3). Pause blink (show solid) for 0.5 s after any move.
3. In `draw`, after lines, if `caretVisible && isFirstResponder` fill the caret rect with
   `theme.caretColor`.
4. Become first responder: override `acceptsFirstResponder { true }`; on `mouseDown` call
   `window?.makeFirstResponder(self)`.

**Code sketch:**
```swift
func startBlink() {
    blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.53, repeats: true) { [weak self] _ in
        guard let self else { return }
        self.caretVisible.toggle()
        if let r = self.caretRect() { self.setNeedsDisplay(r) }
    }
}
```

**Acceptance check:** Manual: a thin bar blinks at the click point, sits exactly between glyphs
(not overlapping), and stays solid briefly while arrowing. Invalidation log shows only the
1×lineHeight caret rect repainting on blink, not the whole view.

---

### Step 10 — Mouse: click-to-position, drag-select, double/triple click

**Goal:** Precise pointer interaction feeding caret + selection.

**Do:**
1. `mouseDown(with:)`: convert event to view coords (`convert(event.locationInWindow, from: nil)`),
   `Task { let off = await caret.byteOffset(forPoint: p); selection.collapse(to: off); refresh() }`.
   Track `event.clickCount` for 2 (word) / 3 (line/paragraph) selection (Step 11 ops).
2. `mouseDragged(with:)`: convert point, compute byte offset, `selection.extend(to: off)`,
   invalidate the changed selection band; **auto-scroll** when the pointer is outside the clip
   view (use a repeating timer that scrolls and extends).
3. `mouseUp(with:)`: stop auto-scroll, notify delegate.
4. All hit-testing snaps to grapheme boundaries (Step 7 guarantee).

**Code sketch:**
```swift
override func mouseDown(with e: NSEvent) {
    window?.makeFirstResponder(self)
    let p = convert(e.locationInWindow, from: nil)
    Task {
        let off = await caret.byteOffset(forPoint: p)
        switch e.clickCount { case 2: selection.selectWord(at: off, in: self)
                              case 3: selection.selectLine(at: off, in: self)
                              default: selection.collapse(to: off) }
        afterSelectionChange()
    }
}
```

**Acceptance check:** Manual: single click positions caret exactly; double-click selects the word
under the pointer; triple-click selects the line; drag extends and auto-scrolls past the edge.

---

### Step 11 — SelectionModel + extend by char/word/line/paragraph + select-all

**Goal:** A selection model that survives scrolling and supports all §2 extension granularities.

**Do:**
1. In `SelectionModel.swift`: `struct SelectionModel { var anchor: Int; var head: Int }` (byte
   offsets); `var range: Range<Int> { min(anchor,head)..<max(...) }`, `var isCaret: Bool`.
   (Single selection here; **multi-cursor is PRP-03** — leave `var ranges: [SelectionModel]` seam
   as a documented array the model can grow into.)
2. Extend ops (each moves `head`, keeps `anchor`): `extendByCharacter(dir:)`, `extendByWord(dir:)`,
   `extendByLine(dir:)`, `extendByParagraph(dir:)` — Shift+(arrow / Option+arrow / Cmd+arrow).
   Reuse the same grapheme/word/line primitives from Steps 7–8 (TextKit 2
   `NSTextSelectionNavigation` granularities for the default engine).
3. `selectAll(_:)` → `anchor = 0; head = bufferByteLength`.
4. `selectWord(at:)`, `selectLine(at:)`, `selectParagraph(at:)` for mouse clicks.
5. **Survives scrolling:** selection is stored as byte offsets, *independent of pixels*, so
   scrolling never changes it; only its drawn rects recompute from current viewport geometry.
6. Notify `documentView(_:selectionDidChange:)` on every change (the EditKit seam).

**Code sketch:**
```swift
override func moveRightAndModifySelection(_ s: Any?) {
    Task { selection.head = await caret.nextGraphemeOffset(from: selection.head); afterSelectionChange() }
}
override func selectAll(_ s: Any?) { Task { selection.anchor = 0; selection.head = await buffer.byteLength; afterSelectionChange() } }
```

**Acceptance check:** `SelectionTests`: Shift+Right extends by one grapheme; Shift+Option+Right by
one word; Shift+Cmd+Right to line end; Cmd+A selects whole buffer; after a programmatic scroll the
selection `range` is byte-identical (unchanged) and re-renders at the new on-screen position.

---

### Step 12 — Selection drawing + EditKit edit seams (no mutation here)

**Goal:** Draw selection highlight; expose the hooks PRP-03 uses to type/delete (without
implementing mutation in this PRP).

**Do:**
1. `func selectionRects(in lineRange:) -> [CGRect]`: for the selected byte range intersected with
   the visible lines, build per-line highlight rects via `renderer.xOffset(inLine:forByteColumn:)`
   for start/end columns; full-width to line end for interior lines. (TextKit2 path can use
   `textLayoutManager.enumerateTextSegments(in:type:.selection)`.)
2. In `draw`, before glyphs, fill those rects with `theme.selectionColor` (with reduced alpha when
   not first responder).
3. **Edit seam:** implement the `NSTextInputClient`-style entry only as *forwarding*:
   `insertText` / `deleteBackward(_:)` etc. call `editingDelegate?.documentView(self, insertText:
   ..., replacing: selection.range)` — RenderKit performs **no** buffer mutation. When PRP-03's
   delegate later mutates the buffer, it calls back `didMutate(byteRange:)`, and RenderKit responds
   by: dropping affected `lineCache` entries, `updateFrameSize()` (line count may change), moving
   caret/selection to the post-edit offset the delegate returns, and `setNeedsDisplay`.
4. Add `var isEditingEnabled` flag (false until a delegate is set) so the view is read-only by
   default — exactly matching this PRP's "renders but does not edit" scope.

**Code sketch:**
```swift
// NSTextInputClient hook — forwards, never mutates here.
func insertText(_ s: Any, replacementRange: NSRange) {
    guard let d = editingDelegate else { return } // read-only without delegate
    d.documentView(self, insertText: String(describing: s), replacing: selection.range)
}
func documentView(_ v: DocumentView, didMutate r: Range<Int>) {
    invalidateLineCache(intersecting: r); Task { await updateFrameSize(); setNeedsDisplay(bounds) }
}
```

**Acceptance check:** Selection paints as a colored band behind text across multi-line selections
and survives scroll. With no delegate, typing does nothing (read-only). A stub delegate in tests
receives `insertText(..., replacing:)` with the correct byte range and, after calling
`didMutate`, the view drops the right cache lines (assert via `@testable` inspection).

---

### Step 13 — Benchmark gate: TextKit 2 vs Core Text (P4 decision)

**Goal:** Prove the default TextKit 2 engine meets P4; if not, switch to the Core Text fallback —
both already exist behind `LineRenderer`.

**Do:**
1. Implement both engines fully enough to draw lines + hit-test (`TextKit2LineRenderer`,
   `CoreTextLineRenderer`).
2. In `ScrollPerfTests`, drive a programmatic scroll of `million.txt` from top to bottom in steps,
   recording frame intervals (use `CACurrentMediaTime()` around forced `displayIfNeeded()` on an
   off-window layer-backed view, or run under Instruments Core Animation FPS for the manual check).
3. Compute the 99th-percentile frame interval. **Gate:** ≤ 16.67 ms (60 fps); on ProMotion the
   stricter ≤ 8.33 ms (120 fps) is the stretch target — note PRP-00 dropped power throttling, so
   the renderer always targets the display's native refresh.
4. If TextKit 2 fails the gate, set the default `renderer` to `CoreTextLineRenderer` and record the
   measured numbers + decision in this file's header note. Default stays TextKit 2 if it passes.

**Code sketch:**
```swift
func test_scroll_million_lines_60fps() async throws {
    let v = makeView(file: "million.txt")
    var intervals: [CFTimeInterval] = []
    for y in stride(from: 0, to: v.maxLogicalY, by: 800) {
        v.scroll(toLogicalY: y); let t0 = CACurrentMediaTime()
        v.displayIfNeeded(); intervals.append(CACurrentMediaTime() - t0)
    }
    XCTAssertLessThanOrEqual(percentile(intervals, 0.99), 1.0/60.0)
}
```

**Acceptance check:** The perf test passes (p99 frame interval ≤ 16.67 ms) with the chosen engine;
the header note states which engine ships and the measured p99.

---

## 7. Tests

Under `Editor/Tests/RenderKitTests/`:

- **`ViewportMetricsTests.swift`** — `frameHeight`/`scrollScale` cap for 1 M lines and 1:1 for
  small files; `visibleLineRange` bounds + overdraw padding; `line(atFrameY:)` ↔ `frameY(forLine:)`
  round-trip. (Step 3)
- **`CaretNavigationTests.swift`** — grapheme stepping over emoji/combining marks (4 visible steps
  on `"a😀é\u{0301}b"`); arrow/word/line/doc-start/end land on expected byte offsets; goal-column
  preserved on up/down; click hit-test snaps to grapheme boundaries. (Steps 7–8, 10)
- **`SelectionTests.swift`** — extend by char/word/line/paragraph; select-all spans whole buffer;
  selection is byte-identical after a scroll; double/triple-click select word/line. (Step 11)
- **`ScrollPerfTests.swift`** — `million.txt` top→bottom p99 frame interval ≤ 16.67 ms (P4);
  jump-to-end produces no blank-frame / no layout jump (assert caret/last-line rect is sized
  before the fetch lands); `lineCache.count` stays bounded during the scroll (P9-adjacent). (Steps 6, 13)

All perf tests run against the `Editor/Bench/corpus/` files from PRP-01 (§8). Gate tests on the
corpus being present; skip with a clear message if not generated yet.

---

## 8. Definition of done

- [ ] `RenderKit` target builds (Step 1) and exposes `public DocumentRenderView` +
      `DocumentViewDelegate` seams (Step 2).
- [ ] `DocumentView` is flipped, layer-backed, virtual-sized; opens `million.txt` with a capped
      frame and bounded `lineCache` (Step 4).
- [ ] Only visible (+overdraw) lines are ever fetched and drawn; `draw` never `await`s; the main
      thread never blocks on a buffer read (Steps 4–5).
- [ ] Scrolling `million.txt` end-to-end is smooth with no blank frames; jump-to-end has no layout
      jump (Step 6) — **P4** asserted by `ScrollPerfTests` (Step 13).
- [ ] First visible-range paint happens from the first buffer partial, not whole-doc layout —
      **P5 contribution** (Step 6).
- [ ] Caret moves by one grapheme cluster per step around emoji/accents; arrow/word/line/doc
      motions correct; click positions precisely — **§2 caret** (Steps 7–10).
- [ ] Selection extends by char/word/line/paragraph, select-all works, survives scrolling, draws a
      highlight band — **§2 selection** (Steps 11–12).
- [ ] Caret blinks and only its rect invalidates; single-line edits/blink stay off the full-redraw
      path so PRP-03 can hit **P3** (Steps 5, 9, 12).
- [ ] No mutation occurs in RenderKit; `insertText`/`deleteBackward` forward to
      `editingDelegate`; `didMutate(byteRange:)` invalidates the right cache + resizes — the PRP-03
      seam (Step 12).
- [ ] Engine decision recorded: TextKit 2 default, Core Text fallback, with measured p99 in the
      header note (Step 13).
- [ ] All `RenderKitTests` pass; perf tests pass on the PRP-01 corpus.

---

## 9. Manual verification

Run from the repo root (`/Users/tanguysalmon/CompilePlayGround/CodeTest/Editor`):

```sh
# 1. Build + unit/perf tests
swift build
swift test --filter RenderKitTests           # all behavioral + perf assertions pass

# 2. Visual + scroll smoothness on the 1M-line corpus (P4)
#    Launch the dev harness window that hosts DocumentRenderView on million.txt,
#    then flick top->bottom and Cmd-Down to jump to end.
xcodebuild -scheme RenderKitDemo -destination 'platform=macOS' run   # or run from Xcode
```

What proves success:

- **Build/tests:** `swift test` reports all `RenderKitTests` green, including
  `test_scroll_million_lines_60fps` (p99 frame interval ≤ 16.67 ms) and the grapheme-stepping
  caret tests.
- **P4 manual:** Instruments → Core Animation → FPS stays at the display refresh (60/120) while
  flicking `million.txt`; no white/blank bands appear; the scroll thumb reaches the genuine last
  line; Cmd-Down lands on the final line with no visible relayout jump.
- **Caret manual:** Click between an emoji and the next character — the caret bar sits exactly on
  the boundary; pressing Right once steps the whole emoji, never inside it.
- **Selection manual:** Cmd-A highlights the whole document band; scrolling keeps the same logical
  selection; double/triple-click select word/line.
- **Read-only seam:** With no `editingDelegate` set, typing produces no change (RenderKit does not
  mutate); the test stub delegate confirms `insertText(_, replacing:)` is forwarded with the
  correct byte range.
