# PRP P10 — Multi-cursor

**Section:** Writing & editing  ·  **CoreNG status:** DONE (2026-07-04) for ⌘D + ⌘⇧L + ⌘-click; difficulty was 2/5

## 1. What it is (user-facing)

> "Drop a cursor on each line, then type once to edit every line at the same time."

Place several carets, then a single keystroke is applied at every caret at once. **⌘D** selects a word, then adds the next occurrence as a second caret each additional press. **⌘⇧L** selects every occurrence at once. **⌘-click** drops (or removes) a bare caret wherever you point — VS Code/Xcode-style — for hand-placed carets that don't need to match any text. **Esc** collapses back to one caret. Typing/deleting at every caret is **one undo**.

## 1a. Correction (2026-07-04) — the "✅ ⌘D works" status below was wrong

A pre-implementation check found the previously-shipped ⌘D had **no visible effect at all**:
`EditKit/MultiCursor.swift`'s `EditSession.addNextOccurrence()` mutated an isolated,
model-owned `SelectionSet`, but `RichTextSurface`/`CodeEditorView` — the actual editable
`NSTextView` — never read that model; it only ever read `textView.selectedRange()`
(singular). Zero references to AppKit's plural `selectedRanges` existed anywhere in
`AppShell`/`HostKit`/`EditKit`. Pressing ⌘D updated memory nobody looked at.

**The fix, shipped 2026-07-04, two different mechanisms for two different cases:**

- **⌘D / ⌘⇧L (real selections):** operate directly on `NSTextView.selectedRanges` — AppKit's
  own native multi-range mechanism. Fully within AppKit's documented contract (its own header
  requires every range beyond a lone one to be *non-zero-length*, and matched occurrences
  always are), so once `selectedRanges.count > 1`, AppKit natively draws every selection and
  applies typing/deletion at all of them as one undo — no custom code needed for this part.
- **⌘-click (bare carets):** `selectedRanges` does **not** support this — a zero-length entry
  is only valid when it's the *sole* entry in the array, per that same header doc. A first pass
  tried appending a zero-length range anyway; it silently did nothing (confirmed live by
  swapping the trigger key from ⌘ to ⌥ — identical non-result either way, which ruled out a
  modifier-detection bug and pointed at this contract violation instead). Fixed by tracking
  secondary bare-caret offsets in a private array (`secondaryCarets: [Int]`, mirroring v1's own
  `insertionLocations: [Int]` approach) with three parts:
  - **Visible carets:** `NSTextInsertionIndicator` (macOS 14+ — the same view Xcode's own
    multi-cursor uses) drawn at each offset's glyph rect.
  - **Replicated typing:** `insertText`/`deleteBackward`/`deleteForward`/`insertNewline`/
    `insertTab`/`insertBacktab`/`deleteWord{Backward,Forward}` each temporarily point
    `selectedRange` at every tracked offset (highest-offset first, so no rebasing is needed
    between iterations) and call through to `super` there — reusing 100% of AppKit's own
    typing/deletion logic — all wrapped in one `undoManager` group.
  - **Zero added cost when unused:** every override starts with a `secondaryCarets.isEmpty`
    check, so ordinary single-caret typing (the overwhelming majority of keystrokes) takes the
    exact same path as before this feature existed.

Files touched: `CodeEditorView.swift` (`addNextOccurrenceOfSelection()`/
`selectAllOccurrencesOfSelection()` for ⌘D/⌘⇧L; `DropOpenTextView`'s `mouseDown`/`cancelOperation`/
`insertText`/delete-and-newline overrides + `applyAtAllCarets`/`syncSecondaryCaretIndicators`
for ⌘-click), `HostKit/Surfaces.swift` (`addNextCaretMatch`/`selectAllCaretMatches` seams, same
pattern as `setSearchHighlights`), `Features/FindMulti/FindMultiFeature.swift` (routes ⌘D/⌘⇧L
through the seams instead of the old `EditSession` model; also picked up the "route to the key
window's controller, not an arbitrary one" fix `FindFeature.swift` already had).
`EditKit/MultiCursor.swift`'s old model (`addNextOccurrence`, `addCaretAbove/Below`,
`selectColumn`) is now unused dead code — left in place, not deleted, out of this fix's scope.

**Not done:** vertical caret stacking (⌥⌘↑/↓) and box/column selection — `EditKit/MultiCursor.swift`
still has these methods, but nothing binds a shortcut to them or bridges them to either
mechanism above. Real remaining work if wanted.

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
