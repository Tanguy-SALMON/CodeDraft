# PRP P15 — Editor grid

**Section:** Writing & editing  ·  **CoreNG status:** PORTED (difficulty 1/5)

## 1. What it is (user-facing)

> "An optional graph-paper grid of square cells, colored to match your theme."

An optional graph-paper overlay behind the text — faint grid lines forming square cells, tinted to the active theme. Purely decorative; toggled on/off.

## 2. Legacy (v1) implementation (real paths/symbols)

- **Spec-only in v1.** PRP 3 (Editor Grid) was *Planned*, never implemented in `CodeDraft/Sources/`. So CoreNG is **ahead** of v1 here — there is nothing to port, only polish to finish.

## 3. Current state in CoreNG (real files/symbols; exists vs missing)

**Exists — effectively done:**

- `Features/Grid/EditorGridFeature.swift` — registers `Command(id: "grid.toggle")`; `GridState.toggleGrid()` mounts `GridOverlayView` as `ctx.surfaces.mount(view, in: .overlay(anchor: "background"))` (positioned `.below` the content) and unmounts to disable.
- `GridOverlayView` — a SwiftUI `Canvas` drawing vertical + horizontal lines via `cgCtx.strokePath()`, `allowsHitTesting(false)`, `accessibilityHidden(true)` (decorative).
- `GridMetrics` — pure/testable: `horizontalSpacing = round(fontSize * 0.60)`, `verticalSpacing = round(fontSize * 1.30)` (13 pt default). **No DecorationStore dependency** — it's a pure background render layer, so the DecorationStore wiring bug does **not** affect it.
- Registered in `FeatureBootstrap.swift` (Wave 3).

**Missing / gaps (settings polish only):**

- **Cells aren't square.** `horizontalSpacing` (~7.8 pt) ≠ `verticalSpacing` (~16.9 pt), so the grid is rectangular, not the "square cells" the copy promises.
- **Color is hard-coded, not theme-tinted.** It draws `NSColor.labelColor.withAlphaComponent(0.05)` — fixed, ignores the active theme. Website says "colored to match your theme."
- **Metrics are static defaults**, not derived from the editor's real font (`fontSize: 13` literal); if the user changes font size the grid won't follow.
- **No persistence** of the on/off state.
- `GridMetrics` is not fed by any live font source — `GridState.init` always constructs `GridMetrics()`.

## 4. Implementation plan to parity

1. **Square cells (GridMetrics).** Add a "square" mode that uses one spacing for both axes (e.g. drive both off `verticalSpacing`, i.e. the line height, or a user-chosen cell size). Keep the line-aligned mode available, but default to square to match the copy.
2. **Theme tint (ThemeProvider).** Replace the hard-coded `labelColor.withAlphaComponent(0.05)` with a color pulled from the active theme via the `ThemeProvider` seam (`ThemeStore`), so the grid recolors on theme switch (consistent with P12/P14 and MEMORY "ui-accent-follows-theme"). Pass the resolved `ThemeColor` into `GridOverlayView`.
3. **Live font metrics (RenderKit).** Feed `GridState` the editor's actual font size/metrics from the viewport instead of the hard-coded 13 pt, and rebuild the overlay when the font changes.
4. **Persist the toggle.** Store grid on/off in user defaults and restore it when a document opens (mirror P14's toggle persistence).
5. **Settings entry (optional).** Surface a preference for grid on/off + cell size, since this is "optional."

## 5. Test scenarios

1. Run `grid.toggle` → a faint graph-paper grid appears behind the text; toggle again → it disappears.
2. Cells are visually square (after the square-cell fix), not tall rectangles.
3. Switch theme → grid line color updates to match the new theme.
4. Change editor font size → grid spacing follows.
5. The grid never intercepts clicks/typing (`allowsHitTesting(false)`), and screen readers skip it (`accessibilityHidden`).
6. Toggle state persists across reopening the document.
7. Large file + grid on → no scroll/typing lag (Canvas draws only the visible frame).
