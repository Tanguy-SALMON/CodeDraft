# PRP P14 — Minimap

**Section:** Writing & editing  ·  **CoreNG status:** PARTIAL (difficulty 2/5 — mechanics done, visual fidelity remains)

## 1. What it is (user-facing)

> "A tiny scaled picture of the whole file on the right edge, keeps pace as you scroll."

A narrow, scaled-down render of the whole document on the right edge, showing the document's actual shape (line lengths + syntax color) plus section markers (headings/MARK comments/function names), with a draggable thumb marking the visible region that tracks the editor as you scroll — and scrolls the editor when you drag it.

## 2. Legacy (v1) implementation (real paths/symbols)

- `CodeDraft/Sources/Document Window/Text View/MinimapView.swift` — a full `NSView` minimap; imports `SyntaxParsers`, uses `OSLog`. Eligibility thresholds (≤20 MB, ≤200 k lines, large-doc threshold ~4 M chars, NUL-byte / replacement-char ratio, minified-code detection) auto-disable it on unsuitable files.
- Drew scaled glyph runs colored from real `textStorage.foregroundColor` syntax runs (not a flat tint) and a live visible-range thumb tied to the scroll view.
- **Outline/title overlay** — Xcode-style pill labels for headings/`MARK`/function/class names, fed from `SyntaxController.outlineItems` (a full tree-sitter + regex outline parser in `Packages/Syntax`), de-overlapped vertically, drawn over the blocks.
- Hiding the editor's own scrollbar while the minimap is visible (`hasVerticalScroller = overflows && !visible`) — the minimap *is* the scroll indicator.

## 3. Current state in CoreNG (as of this session — mechanics are DONE; rendering fidelity is the remaining gap)

**Done:**

- `Features/Minimap/MinimapFeature.swift` — `MinimapFeature` (AppFeature, registers `minimap.toggle`) → `MinimapController` (per-document) → `MinimapModel` (`@MainActor ObservableObject`) → `MinimapNSView` (Core Graphics `NSView`) hosted via `MinimapHostView`/`NSViewRepresentable`.
- **Real mount point** — docks into a trailing layout slot beside the editor (`WindowSurfaces.editorTrailingContainer`, wired in `EditorWindowController.buildUI`), narrowing the text like the legacy stack view — not a floating overlay covering the rightmost columns.
- **Real scroll binding, both directions** — `WindowSurfaces.onScrollChange: (CGFloat, CGFloat) -> Void` pushes `(scrollFraction, visibleFraction)` on every scroll tick (visibleFraction = visible height / doc height, sizing the thumb correctly); `editorViewportMetrics: () -> (scroll, visible)` is a pull seam used at mount time before the first scroll; `scrollToFraction` drives the real `NSScrollView` when the user clicks/drags the minimap. Wired for both `ViewportSurface` and `RichTextSurface`.
- **Editor's own scrollbar auto-hides** while the minimap is shown, restores when hidden/ineligible (`WindowSurfaces.setScrollerVisible`, legacy parity with `hasVerticalScroller = overflows && !visible`).
- **Eligibility gates** — size (`≤20 MB`), line count (`≤200 k`), and a binary/whitespace-only gate (`>5 %` control-byte ratio, mirroring `EncodingDetector.binaryScore`, plus empty-doc detection) — an ineligible document (e.g. a file shown in hex view) hides the strip without touching the user's persisted on/off preference.
- **Persisted toggle**, default **on** (`UserDefaults` key `minimap.isVisible`, registered default `true`) — **View → Toggle Minimap (⌃⌘M)** + Command Palette (`minimap.toggle`).
- **Outline labels** (`Features/Minimap/MinimapOutline.swift`) — a lightweight, self-contained regex detector (not the legacy tree-sitter engine) finds: MARK comments (any comment style), `#`/`##` headings (works in any file, not just Markdown — catches ad-hoc section markers in data/CSV dumps too), and function/class/struct declarations tuned per language (Swift, Python, JS/TS, Go, Rust, Java/Kotlin/C#, PHP, Ruby, Shell, SQL `CREATE TABLE/VIEW/PROCEDURE`, C/C++/Obj-C `@interface`). Rendered as de-overlapped pill labels (MARK/class items in semibold), truncated to fit the 80 pt strip.
- Live updates on every buffer edit (`ctx.changes.stream`, 150 ms debounce) and every theme change.

**Missing — visual fidelity ("does it read as *text*?"):**

The block render is proportional (indent offset + non-whitespace width, normalized to the widest line — real per-line *shape*) but two things keep it from reading as "a scaled picture of the file" the way VS Code/Xcode's minimaps do:

1. **No syntax color.** Every block fills with one flat accent tint at 40 % alpha — there's no way to visually distinguish a comment line from a string-heavy line from a keyword-heavy line. HighlightKit already computes per-line highlight spans for the editor; the minimap doesn't reuse them.
2. **One solid rectangle per line, not per-token.** Real minimaps draw a short mark *per word/token*, with real gaps at the whitespace between them — that visual "dash-and-gap" texture is what actually reads as *shrunk-down text* to the eye. CoreNG currently draws one contiguous block from first-to-last non-whitespace character per line, which reads as a bar chart / solid mass at typical file lengths (confirmed visually: a ~300-line Python file renders as a dense uniform blue stripe, not a legible "shape").

Secondary polish: the outline label pills are fairly heavy (opaque-ish background, full-width pills) and visually compete with the block texture underneath rather than reading as a light annotation over it.

## 4. Implementation plan — remaining work (text-shape fidelity)

1. **Per-token segments.** In `reloadLineData()`, instead of one `(widthRatio, indentRatio)` pair per line, split each line into its whitespace-separated runs and record each run's `(startRatio, widthRatio)` pair. In `MinimapNSView.draw()`, fill one small rect per run instead of one rect per line — this alone produces the "tiny text" look (dashes with gaps), independent of color.
2. **Real syntax color per run.** Read `HighlightController`/`HighlightKit` span colors for the same line range already being scanned (bounded — only for eligible, already-loaded documents) and tint each token-run rect with its real highlight color instead of the flat accent, mirroring legacy's `textStorage.foregroundColor` read. Keep it O(document) once per debounced rebuild, not per draw.
3. **Tone down label pills.** Smaller font and/or lower background opacity, no stroke — so they sit as a subtle annotation over the now-textured blocks rather than a competing UI layer. Consider anchoring as a short left-edge tag instead of a full-width pill for dense outlines.
4. *(Already done, keep as regression tests below)*: scroll binding, drag-scroll, scrollbar hiding, eligibility, persistence, outline labels.

## 5. Test scenarios

1. Toggle the minimap on → a scaled overview appears in a real layout slot beside the editor (not floating over the text), narrowing it.
2. Scroll the editor → the thumb moves in step and its *height* reflects the real visible fraction (not a fixed size).
3. Drag the thumb (or click) → the editor scrolls to that position; dragging is 1:1, clicking may animate.
4. While the minimap is visible, the editor's own vertical scrollbar is hidden; hiding the minimap brings it back.
5. Open a binary/hex-view file → minimap stays hidden (eligibility gate), and the user's on/off preference is untouched (opening a normal text file afterward still shows it if enabled).
6. A `## Section` comment line, a `// MARK: - Foo`, and a `func`/`def`/`class` declaration each produce a pill label on the strip, positioned at the right line.
7. 100 k-line file → minimap renders without lag; a > 20 MB file auto-disables the minimap.
8. Edit the document (add/remove lines) → minimap shape, line count, and outline labels update via `ctx.changes.stream` (debounced).
9. Toggle persists across reopening the document (default on).
10. **(New, for the remaining work)** A line with multiple words (e.g. `def foo(x, y):`) renders as multiple short marks with visible gaps, not one solid bar.
11. **(New)** A comment-heavy line and a string-heavy line are visually distinguishable by color, matching the editor's syntax highlight colors; switching theme updates both.
