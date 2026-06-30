# PRP-13 — Viewport Editing Surface: make the streaming view actually editable

| Field | Value |
|---|---|
| **ID** | PRP-13 |
| **Title** | Fix and complete `RenderKit.DocumentView` so the large-file tier is visibly editable (input, caret, selection, scroll) over the piece table — the bugs that forced the NSTextView pivot |
| **Module(s)** | `RenderKit/` (`DocumentView`, `RenderHost`, viewport metrics, decoration source), with `AppShell/LiveEditController` as the delegate. Consumes `BufferKit` (`DocumentBuffer`), `EditKit` (`EditSession`), `HighlightKit` (visible-region color), `HostKit` (decorations). |
| **Depends on** | PRP-02 (the view exists), PRP-03 (EditKit), PRP-01 (buffer + line index), PRP-05 (highlight). **Consumed by PRP-12** (which installs this surface) and **proven by PRP-14**. |
| **Status** | TODO |

> Obeys `PRP-00` §2 (viewport-only; TextKit 2 for the visible range, **Core Text per-line allowed as
> the documented fallback**) and `CODING-DOCTRINE.md` §3/§4 (this is the **hot path** — optimize
> ruthlessly, value types, no per-frame allocation, no whole-doc work).

---

## 2. Objective

A streaming viewport view (`DocumentView`) and its edit wiring (`LiveEditController` →
`EditSession` → `DocumentBuffer`) already exist, but the view was **shelved**: commit history records
*"text invisible, no keyboard … the container was left unsized so glyphs never laid out."* Because of
that, the app fell back to `NSTextView` and the big-file tier has **no working editing surface**.

This PRP makes `DocumentView` a **correct, interactive, viewport-only editing surface**:

- **Text is visible.** The visible line range lays out and draws (TextKit 2 over the visible range,
  or Core Text per visible line) with correct container sizing and scroll metrics from the line index.
- **Keyboard works.** First responder, key input, IME/marked text, delete/return/arrows, paste —
  routed through `LiveEditController` to `EditSession` (the wiring exists; the input plumbing must be
  correct).
- **Caret & selection are precise** over grapheme clusters (emoji/accents), survive scrolling, and
  map click↔offset correctly.
- **Nothing whole-document.** Layout, draw, caret math, and highlight all operate on the **visible
  range only**, pulling bytes from `DocumentBuffer` on demand. No `String` of the file.
- **Decorations render** here (the `ViewportDecorationSource`/`DecorationAdapter` becomes real, not a
  no-op), so HostKit gutter/inline markers work on the large-file tier too.

This is the **keystone** of the whole core: it is the thing that makes "dramatically faster on huge
files" actually true in the app, not just in an isolated benchmark.

---

## 3. Contract coverage

- **`../PRP.md` §2** — typing instant, caret precise, selection, smooth scroll — **on the viewport
  surface**, so they hold at 1 M lines / multi-GB. Targets **P3** (<8 ms keystroke), **P4** (60 fps
  scroll), **P5** (first visible paint).
- **`../PRP.md` §3 / §4** — open-anything stays usable progressively; highlight is visible-region only
  on this tier (graceful degradation). **P2/P9** via PRP-12's load discipline + this view's
  visible-only memory profile.
- **PRP-00 §2 locked** — viewport-only rendering realized as specified (the locked decision the
  NSTextView pivot bypassed).

---

## 4. Background the executor needs

### 4.1 Why the prior attempt failed (don't repeat)
- **Unsized text container / clip view ordering** → glyphs never laid out → "invisible text." Ensure
  the document view's frame height comes from the **line index virtual height** (line count ×
  line-height, or wrapped-row count from `WrapController`), and the visible rect drives layout.
- **No key input** → the view wasn't first responder / didn't implement `keyDown`/`insertText:` /
  `NSTextInputClient`. A custom editing `NSView` must implement **`NSTextInputClient`** for real text
  input + IME, not just `keyDown`.

### 4.2 The two legal render strategies (pick by benchmark, PRP-00 §2)
1. **TextKit 2 over the visible range** — an `NSTextLayoutManager` whose content provider yields only
   the visible lines from the buffer. Preferred (gives IME, BiDi, shaping for free).
2. **Core Text per visible line** — `CTLine` per visible line, manual caret/selection geometry. The
   documented fallback if (1) can't hit P3/P4.
   Either way: **only visible lines** are ever laid out.

### 4.3 Reuse
- `RenderHost.DocumentRenderView` (scroll host), `DocumentView` (the surface), `WrapController`
  (visual-row metrics, already tested), `SelectionModel`, `ViewportMetrics`, `DocumentViewDelegate`,
  `LiveEditController` (serial edit chain — keep), `DocumentBuffer.read(byteRange:)` + line index,
  `HighlightKit` visible-region API.

### 4.4 Hot-path rules (doctrine §3/§4)
Per keystroke / per frame: value types, reuse scratch buffers, no allocation in the draw loop, no
`any` dispatch inside the line loop, `os_signpost` behind `EDITOR_PROFILE`. Caret blink and selection
draw must be dirty-rect, not full-view redraw.

---

## 5. Files

Modify (primary):
```
Editor/Sources/RenderKit/DocumentView.swift        // NSTextInputClient input, visible-range layout+draw, caret/selection geometry
Editor/Sources/RenderKit/RenderHost.swift          // container sizing from virtual height; scroll → visible range
Editor/Sources/RenderKit/ViewportMetrics.swift     // visible line/row range ⇄ rect math
```
Create:
```
Editor/Sources/RenderKit/TextInput.swift           // NSTextInputClient conformance (marked text/IME, insert, delete, move)
Editor/Sources/RenderKit/CaretLayer.swift          // dirty-rect caret + selection rects
Editor/Sources/RenderKit/ViewportDecorations.swift  // real ViewportDecorationSource (replaces the no-op adapter)
Editor/Tests/RenderKitTests/
  ViewportLayoutTests.swift
  TextInputTests.swift
  CaretGeometryTests.swift
  DecorationDrawTests.swift
```

---

## 6. Steps

### Step 1 — Container sizing & visible-range layout (kill "invisible text")
**Goal:** the visible lines lay out and draw; scrolling updates the visible range.

**Do:**
1. Set the document view's frame height to the **virtual height** from the line index (or
   `WrapController` rows × line height). Width per wrap policy.
2. On scroll/resize, compute the **visible line range** from the visible rect (`ViewportMetrics`) and
   lay out **only** those lines, pulling bytes via `DocumentBuffer.read(byteRange:)` for that range.
3. Draw the laid-out visible lines (TextKit 2 visible content provider, or Core Text per line).

**Acceptance:** `ViewportLayoutTests` — for a known fixture, the visible range for a given scroll
offset is correct, and only that range is read. Manual: text is visible in light + dark (offscreen
PDF render, as the prior commit did).

---

### Step 2 — `NSTextInputClient` (real keyboard + IME)
**Goal:** typing, deleting, arrows, return, paste, and marked-text/IME all work and route to EditKit.

**Do:**
1. Make `DocumentView` first responder; implement `NSTextInputClient`
   (`insertText:replacementRange:`, `setMarkedText:…`, `unmarkText`, `selectedRange`, `markedRange`,
   `firstRect(forCharacterRange:)`, `characterIndex(for:)`).
2. Route committed input through the existing `DocumentViewDelegate` →
   `LiveEditController` → `EditSession` (serial chain stays). Marked text renders inline but isn't
   committed to the buffer until confirmed.
3. Standard key bindings via `doCommand(by:)` (deleteBackward/Forward, move*, insertNewline).

**Acceptance:** `TextInputTests` — simulate `insertText("a")`, backspace, arrow, and a 2-phase IME
commit; assert buffer + selection match. Manual: type in the viewport surface and see characters and
a working caret.

---

### Step 3 — Caret & selection geometry (grapheme-correct, dirty-rect)
**Goal:** precise caret/selection over emoji/accents, surviving scroll, cheap to draw.

**Do:**
1. `CaretLayer` draws the caret + selection rects for the **visible** selection only, invalidating
   just the changed rects (no full redraw); caret blink via a bounded timer (`[weak self]`, cancelled
   on resign/deinit).
2. Click → character offset and offset → rect via `ViewportMetrics` + the line layout, using
   grapheme-cluster boundaries (one visible char = one caret step).
3. Selection extend by char/word/line; multi-caret rects from `EditKit.SelectionSet`.

**Acceptance:** `CaretGeometryTests` — click positions, arrow stepping across an emoji, and
selection-rect math for a wrapped line are correct. Manual: caret lands right; selection highlights
correctly while scrolling.

---

### Step 4 — Visible-region highlighting
**Goal:** syntax color on the large-file tier without whole-doc work.

**Do:** ask `HighlightKit` to color **only the visible range** (the tier's `HighlightStrategy` is
`.visibleOnly`); apply colors as the lines draw; recolor the visible range on edit/scroll.

**Acceptance:** colors appear for visible code; scrolling recolors the newly visible range; no
whole-document tokenization. (Perf asserted in PRP-14.)

---

### Step 5 — Real decoration source (HostKit on the viewport)
**Goal:** the no-op `DecorationAdapter` becomes a working `ViewportDecorationSource`.

**Do:** implement `ViewportDecorationSource` so HostKit's `DecorationStore` results draw in the
viewport: gutter markers in the reserved gutter, inline runs/border/background over visible glyph
runs, click hit-testing → `revert`. Resolve to concrete draw commands **before** the line loop.

**Acceptance:** `DecorationDrawTests` — a marker at a known offset draws at the right gutter line and
shifts correctly when text above it changes; click maps to the decoration.

---

## 7. Tests

- **ViewportLayoutTests** — visible-range computation + read-only-visible.
- **TextInputTests** — insert/delete/move/IME route to EditKit; buffer + selection correct.
- **CaretGeometryTests** — grapheme-correct caret stepping & rects; click↔offset.
- **DecorationDrawTests** — gutter/inline draw + offset-shift + hit-test.
- (Perf — P3/P4/P5 through this view — owned by **PRP-14**.)

---

## 8. Definition of done

- [ ] Text is **visible** and the visible range lays out from the buffer (no whole-doc).
- [ ] Keyboard + IME work via `NSTextInputClient`, routed to `EditSession`.
- [ ] Caret/selection are grapheme-correct, survive scrolling, drawn dirty-rect.
- [ ] Visible-region highlighting; no whole-document tokenization.
- [ ] HostKit decorations draw and hit-test on this surface (adapter no longer a no-op).
- [ ] All RenderKit tests green; `EDITOR_PROFILE` signposts present on the draw/input path.

---

## 9. Manual verification

```bash
cd Editor && swift build && swift test --filter RenderKit
```
Drive the window with `ViewportSurface` (PRP-12) on a large fixture: type and see characters + caret;
select across an emoji; scroll a million lines smoothly; confirm a HostKit gutter marker tracks its
line through edits. Offscreen-PDF render light + dark shows text + syntax colors (matching the check
the prior pivot used). Real timing numbers come from **PRP-14**.
