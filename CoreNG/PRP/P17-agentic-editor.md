# PRP P17 — Agentic Editor

**Section:** AI assistant  ·  **CoreNG status:** DROPPED (2026-07-05) — owner won't run AI-driven
editing in this app. `Features/ChangeMarkers/ChangeMarkersFeature.swift`, `HostKit/Decoration.swift`,
`RenderKit/DecorationTypes.swift`/`DecorationDraw.swift`/`ViewportDecorations.swift`, and the
`DecorationAdapter`/`DecorationClickRecognizer` placeholders were deleted entirely — not just
unwired, gone. Kept below for historical reference only.

## 1. What it is (user-facing)

"Watch Claude edit your text live. Colored bars in the margin mark each change, click one to undo it, the whole edit is a single undo."

After a Claude turn, each AI-authored change gets a gutter marker (a `sparkles` symbol), an inline run highlight, and a tinted left border. Clicking a marker reverts just that change (an inverse edit). The whole turn collapses to one undo. "Show Original" peeks at the pre-edit text.

## 2. Legacy (v1) implementation   (real paths/symbols)

In v1 (PRP 28) change provenance rode on TextKit temp attributes and the markers were drawn in the legacy `EditorTextView`; the AI write-back came from `DocumentInspectorView.reconcile` (see P16 §2). AI edits were marked by default; opt-in `highlightsManualEdits` also marked the user's own edits. Gutter bars + inline highlight + left border + click-to-revert + "Show Original" peek.

## 3. Current state in CoreNG       (real files/symbols; exists vs missing)

`CoreNG/Editor/Sources/Features/ChangeMarkers/ChangeMarkersFeature.swift`

**Exists and is well-built:**
- `@MainActor public final class ChangeMarkersFeature: AppFeature`. `wireDocument` creates a `ChangeMarkerTracker` and loops `for await batch in ctx.changes.stream`.
- `@MainActor final class ChangeMarkerTracker` — fields `decorations: DecorationStore`, `runs: [String: ChangeRun]`, `runCounter`. `handle(batch:ctx:)` calls `decorations.applyEdit(editRange:insertedLength:)` per `TextChange`, then `addRun(for:tag:ctx:)` for `.programmatic` (provenance gating — AI-only by default).
- `addRun` creates 3 decorations per run: `.gutterMarker(symbolName: "sparkles", tint:)`, `.inlineRun(style: .highlight(...))`, `.leftBorder(tint:)`.
- `revert(runID:...)` removes the 3 decorations then applies the inverse edit: `ctx.editor.applyEdit([EditCommand(...)], provenance: .programmatic(tag: "revert"), undoName: "Revert Change", emittingTo: ctx.changes)`.
- `struct ChangeRun`: `id`, `range: Range<Int>`, `tag`, `revertAction: @MainActor () -> Void`.

**Supporting seams (all real):**
- `HostKit/TextChange.swift` — `enum Provenance { .user, .programmatic(tag:) }`, `struct TextChange { range, insertedLength, provenance }`, `final class TextChangeStream { yield(_:), var stream }`, `extension Editor { applyEdit(_:provenance:undoName:emittingTo:) }`.
- `HostKit/Decoration.swift` — `DecorationStore` with `applyEdit(editRange:insertedLength:)`, `add(_:)`, `remove(id:)`.
- `HostKit/DocumentContext.swift` — `DocumentContext { buffer, editor, search, decorations, changes, lifecycle, surfaces }`.

**CRITICAL shared bug — the pipeline is UNWIRED (gates the whole feature):**
1. **No AI `TextChange` is ever emitted.** Chat `.done` (`ChatView.swift:226`) only clears `isWaiting`; it never calls `ctx.editor.applyEdit(... emittingTo: ctx.changes)`. So `ctx.changes.stream` sees nothing from Claude and `ChangeMarkerTracker` never builds a run. **(This is the same keystone as P16.)**
2. **`DecorationStore` is never connected to the view.** `decorationSource: ViewportDecorationSource?` is a weak property on `DocumentView` (declared `_decorationSource` in `DocumentView.swift:31`, exposed via `DecorationDraw.swift`), but **it is set nowhere** by `FeatureBootstrap` or any feature. It's wired at the AppShell level by `EditorWindowController` when it builds the render view — and `ChangeMarkersFeature`'s store is not the one handed to the view. So markers render nothing.
3. **`DecorationClickRecognizer` is never instantiated.** Defined at `AppShell/EditorWindowController.swift:648` (`@MainActor final class DecorationClickRecognizer: NSClickGestureRecognizer`, `init(documentView:onHit:)`, `@objc handleClick` → `dv.decoration(at:)` → `onHit`), with the comment "kept for compilation; wired to render view only when present." Click-to-revert is therefore unreachable.
4. **No "Show Original" peek.**

## 4. Implementation plan to parity (steps against HostKit seams)

**Keystone (shared with P16):** make AI edits emit a `.programmatic(tag:"ai")` `TextChange` into `ctx.changes` **and** wire `DecorationStore → DocumentView.decorationSource` so the markers render.

1. **Emit the AI `TextChange`.** Implement P16 §3: on chat `.done`, read disk and `ctx.editor.applyEdit([replace fullRange], provenance: .programmatic(tag: "ai"), undoName: "Claude Edit", emittingTo: ctx.changes)`. This is the only producer that feeds `ChangeMarkerTracker.handle`. (Note: a single full-buffer replace yields one giant run; if per-hunk markers are wanted, diff `preTurn` vs disk and emit one `EditCommand`/`TextChange` per hunk so each maps to its own `ChangeRun`. Decide hunk-granularity here — recommend per-hunk for usable click-to-revert.)

2. **Wire `DecorationStore` → `DocumentView`.** In `EditorWindowController` (where the render view is created and `DecorationClickRecognizer` lives), set `documentView.decorationSource` to a `ViewportDecorationSource` backed by the **same `DecorationStore` instance** that `ChangeMarkersFeature.wireDocument` writes to (it comes from `ctx.decorations` in `DocumentContext`). Ensure `FeatureBootstrap.wireDocument` and the window controller share one `DecorationStore` per document so `add`/`remove` from the tracker reaches the drawing path (`DecorationDraw.swift`).

3. **Instantiate `DecorationClickRecognizer`.** In `EditorWindowController`, build `DecorationClickRecognizer(documentView:onHit:)` and add it to the render view. The `onHit: (RenderDecoration) -> Void` must map the hit decoration back to its `ChangeRun.id` and call the tracker's `revert(runID:)`. Expose a lookup (run-id ↔ decoration-id) from `ChangeMarkerTracker` so the click can resolve the run.

4. **Verify provenance gating.** Confirm `.programmatic(tag:"revert")` from `revert(...)` does NOT spawn a new marker run (avoid revert→marker loops). `handle` already gates on `.programmatic` — ensure the `"revert"` tag is excluded (the existing `addRun(for:tag:)` should skip tag `"revert"`; verify or add the guard).

5. **"Show Original" peek.** Store `preTurn` (or per-hunk original text) on each `ChangeRun`. Add a peek affordance (hover/secondary-click on the gutter marker) that overlays the original text for that run. Lowest priority; ship steps 1-4 first.

6. **(Optional)** opt-in `highlightsManualEdits`: also `addRun` for `.user` provenance behind a setting, matching v1.

## 5. Test scenarios

- Run a Claude turn that edits text: gutter `sparkles` markers, inline highlight, and left border appear on the changed lines (proves emit + DecorationStore wiring + draw path).
- Click a margin marker: that hunk reverts via the inverse edit; the marker disappears; `⌘Z` of a revert restores it (revert is its own undo step "Revert Change").
- Manual typing produces **no** markers by default (provenance gating on `.user`).
- A revert does not itself spawn a new marker (no loop).
- "Show Original" reveals the pre-edit text for a run, then dismisses.
- Whole Claude turn is a single `⌘Z` (undo name "Claude Edit").
