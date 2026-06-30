# PRP P14 — Minimap

**Section:** Writing & editing  ·  **CoreNG status:** PARTIAL (difficulty 3/5)

## 1. What it is (user-facing)

> "A tiny scaled picture of the whole file on the right edge, keeps pace as you scroll."

A narrow, scaled-down render of the whole document on the right edge, showing the document's actual shape (line lengths + syntax color), with a draggable thumb marking the visible region that tracks the editor as you scroll — and scrolls the editor when you drag it.

## 2. Legacy (v1) implementation (real paths/symbols)

- `CodeDraft/Sources/Document Window/Text View/MinimapView.swift` — a full `NSView` minimap; imports `SyntaxParsers`, uses `OSLog`. Has eligibility thresholds (≤20 MB, ≤200 k lines, large-doc threshold ~4 M chars) to disable on huge files.
- Drew scaled glyph runs with syntax color and a live visible-range thumb tied to the scroll view.

## 3. Current state in CoreNG (real files/symbols; exists vs missing)

**Exists:**

- `Features/Minimap/MinimapFeature.swift` — registers `Command(id: "minimap.toggle")`; `MinimapController` mounts `MinimapView` as `ctx.surfaces.mount(view, in: .overlay(anchor: "right"))` (80 pt wide), observes `ctx.changes.stream` to refresh line count.
- `MinimapView` draws a thumb (`model.thumbRect(in:)`) and a `DragGesture` that calls `model.onScrollRequest?(fraction)`.
- `MinimapMetrics` — pure/testable: `thumbRect(visibleStart:visibleEnd:)`, `scrollFraction(forClickY:)`, `startLine(forScrollFraction:)`.

**Missing / broken:**

- **Renders generic ticks, not the document.** `MinimapLinesBackground` (a `Canvas`) draws one faint uniform tick per line — it does **not** read line lengths or syntax color. There's no scaled glyph/shape render, so it isn't actually "a scaled picture of the file."
- **Drag-scroll is a no-op.** `MinimapController.scroll(to:)` only sets `model.scrollFraction` — the comment says "in a full integration the viewport's NSScrollView would be scrolled here." Dragging the thumb does nothing to the editor.
- **Thumb doesn't track scrolling.** `model.visibleStartLine`/`visibleEndLine` are never updated from the real viewport, so the thumb sits at the top and never moves as you scroll.
- **No eligibility gate** for huge files (v1 had one).

## 4. Implementation plan to parity

> Glyph/color rendering depends on the same render plumbing as P11. The DecorationStore wiring fix is **not** strictly required for the minimap (the minimap is its own surface, not a DecorationStore consumer), but the minimap **does** need a real bidirectional binding to the viewport's scroll state, which is the same seam gap. Fix that seam here.

1. **Bind the viewport scroll → minimap thumb (WindowSurfaces / RenderKit).** Expose the viewport's visible byte/line range (RenderKit already has `ViewportMetrics`) as an observable the `MinimapController` subscribes to; map it through `MinimapMetrics.thumbRect(visibleStart:visibleEnd:)` into `model.visibleStartLine/visibleEndLine`. Now the thumb tracks scrolling ("keeps pace").
2. **Make drag-scroll real (WindowSurfaces).** Replace the no-op `scroll(to:)`: from `fraction` compute `MinimapMetrics.startLine(forScrollFraction:)` and tell the viewport's scroll view to scroll to that line's byte offset (`buffer.byteOffset(ofLineStart:)`). This needs a scroll seam from the feature down to the `NSScrollView`/`DocumentView` — add it to the surface API so the feature stays above AppShell.
3. **Render the real document shape (RenderKit).** Replace `MinimapLinesBackground`'s uniform ticks with a scaled render that reads per-line lengths (and, ideally, `HighlightKit` spans for color) for the visible minimap window only — O(visible-in-minimap), not the whole buffer. Reuse `HighlightController` spans so minimap color matches the editor (and tracks theme via ThemeProvider).
4. **Eligibility gate.** Port v1's thresholds: auto-disable the minimap for very large files (e.g. > ~20 MB or > ~200 k lines) to protect the perf budget.
5. **Persist the toggle.** Remember show/hide per the user's preference (the toggle currently has no persistence).

## 5. Test scenarios

1. Toggle the minimap on → a scaled overview appears on the right edge.
2. Scroll the editor → the thumb moves in step ("keeps pace") and matches the visible region.
3. Drag the thumb (or click) → the editor scrolls to that position (drag-scroll now works).
4. Minimap reflects line shape — long lines look longer than short lines (not uniform ticks).
5. Syntax color in the minimap matches the editor; switching theme updates both.
6. 100 k-line file → minimap renders without lag (O(visible) render); a > 20 MB file auto-disables the minimap (eligibility gate).
7. Edit the document (add/remove lines) → minimap line count and shape update via `ctx.changes.stream`.
8. Toggle persists across reopening the document.
