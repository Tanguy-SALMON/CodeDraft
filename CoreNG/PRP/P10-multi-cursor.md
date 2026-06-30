# PRP P10 — Multi-cursor

**Section:** Writing & editing  ·  **CoreNG status:** PORTED (difficulty 2/5)

## 1. What it is (user-facing)

> "Drop a cursor on each line, then type once to edit every line at the same time."

Place several carets, then a single keystroke is applied at every caret at once. The flagship gesture is **⌘D**: select a word, press ⌘D to add the next occurrence as a second caret, keep pressing to fan out. Typing replaces them all; the whole multi-caret edit is **one undo**. Vertical caret stacking (⌥-drag / add-caret-above-below) and box/column selection round it out.

## 2. Legacy (v1) implementation (real paths/symbols)

- `CodeDraft/Sources/Document Window/Text View/NSTextView+MultiCursor.swift` — `protocol MultiCursorEditing: NSTextView` with `insertionLocations: [Int]`, `selectionOrigins: [Int]`, `insertionIndicators: [NSTextInsertionIndicator]`; `insertionRanges: [NSRange]` merges `selectedRanges + insertionLocations`.
- `CodeDraft/Sources/Document Window/Text View/EditorTextView+SelectOccurrence.swift` — the v1 ⌘D "select next occurrence".
- Built on TextKit's native insertion-location machinery (AppKit-managed), so v1 typing-at-many-carets is AppKit-driven.

## 3. Current state in CoreNG (real files/symbols; exists vs missing)

**Exists — this is genuinely ported and ahead of v1 in places:**

- `EditKit/MultiCursor.swift` — an `extension EditSession` with the real engine, model-owned (not AppKit-owned):
  - `addNextOccurrence()` — ⌘D. Reads the primary selection's bytes (`readBytes(primary.range)`), `findForward(_:from:bufLen:)` (chunked 64 KB literal scan, wraps to 0), appends a `Selection` to the `SelectionSet`.
  - `addCaretBelow()` / `addCaretAbove()` — column-preserving vertical caret stacking via `buffer.lineColumn(atByteOffset:)`.
  - `selectColumn(fromLine:toLine:fromColumn:toColumn:)` — box/column selection.
  - `clearSecondaryCarets()` — collapse back to the primary.
- `Features/FindMulti/FindMultiFeature.swift` — registers `Command(id: "find.addNextMatch")` (⌘D) plus an `NSEvent.addLocalMonitorForEvents` fallback; `FindMultiController.addNextMatch()` records the needle in `FindHistoryStore` then calls `ctx.editor.addNextOccurrence()`.
- Multi-caret typing = **one undo**: per-selection edits go through `EditSession` insert/`applyCompound`, so the SelectionSet is mutated atomically. (Verified: `FindMultiFeature` header comment "Multi-cursor edit = one undo (via applyCompound in EditSession, already the case)".)
- Registered in `Features/FeatureBootstrap.swift` (`FindMultiFeature()` under Wave 3).

**Missing / gaps:**

- **⌘⇧L select-all-occurrences** — no command exists. `addNextOccurrence()` adds only the *next* one; there is no "select every match in the document" that fans `SelectionSet` to all hits at once.
- **No visible secondary-caret indicators in the render path** unless the viewport draws every `Selection` in the set — confirm `RenderKit/DocumentView` renders the full `SelectionSet`, not just the primary, or the extra carets are invisible.
- `addCaretAbove/Below` and `selectColumn` exist in EditKit but **have no Command / shortcut wired** in any Feature (only ⌘D is bound). They are dead until a feature calls them.

## 4. Implementation plan to parity (steps against HostKit seams)

1. **⌘⇧L Select All Occurrences (CommandRegistry).** Add to `FindMultiFeature.registerApp`: `Command(id: "find.selectAllMatches", shortcut: ⌘⇧L)`. Implement `EditSession.selectAllOccurrences()` in `EditKit/MultiCursor.swift`: take the primary selection's bytes, loop `findForward` from 0 across the whole buffer, build a `SelectionSet` of every hit, `updateSelections(...)`. Reuse the existing `findForward`/`linearSearch` helpers — do not add a second scanner.
2. **Bind vertical stacking (CommandRegistry).** Add `Command`s for `editor.addCaretAbove` (⌥⌘↑) and `editor.addCaretBelow` (⌥⌘↓) calling the existing `EditSession.addCaretAbove()/addCaretBelow()`. No new EditKit code.
3. **Confirm render of the full SelectionSet (WindowSurfaces / RenderKit).** Verify `DocumentView` draws a caret/selection for every `Selection` in `editor.selections.items`, not just `.last`. If it draws only primary, extend the viewport draw to iterate the set (this is a render change, not an EditKit one).
4. **Esc collapses (CommandRegistry or key monitor).** Wire Esc → `EditSession.clearSecondaryCarets()` when more than one caret is present, so the user can bail out.
5. **History dedup with FindFeature.** ⌘D's `FindHistoryStore.shared` is the same store P11 should read for its history dropdown — keep one store, do not fork.

> Note: multi-cursor does **not** depend on the DecorationStore wiring bug (P11/P14) — carets are part of the selection render path, not decorations.

## 5. Test scenarios

1. Select `foo`, press ⌘D three times → four carets on the four nearest `foo`s; type `bar` → all become `bar`; one ⌘Z restores all four `foo`s.
2. ⌘D past the last occurrence wraps to the top of the document (no crash, no duplicate caret on the same range).
3. ⌘⇧L on `foo` → a caret on **every** `foo` in the file at once; type once → all replaced; single undo.
4. ⌥⌘↓ three times from a single caret stacks four carets down the same column; column position is preserved on short lines (clamped to line end, no caret past EOL).
5. Box-select via `selectColumn` across 5 lines, type a prefix → prefix inserted on all 5 lines.
6. With 4 carets active, press Esc → collapses to the primary caret only.
7. Large file (≥1 MB): ⌘D stays responsive (chunked scan; no full-buffer load).
