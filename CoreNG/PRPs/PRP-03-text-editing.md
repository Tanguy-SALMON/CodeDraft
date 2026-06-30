# PRP-03 — EditKit: Typing, Undo/Redo, Multiple Cursors

| Field | Value |
|---|---|
| **ID** | PRP-03 |
| **Title** | EditKit — typing/insert/delete/replace, custom coalescing undo stack, multiple cursors |
| **Module(s)** | `EditKit` (new). Reads `BufferKit` (PRP-01). Exposes hooks consumed by `RenderKit` (PRP-02). |
| **Depends on** | **PRP-01 (BufferKit)** — `DocumentBuffer` actor, `insert`/`delete`, line index. **PRP-02 (RenderKit hooks)** — caret/selection geometry + the change-notification seam. |
| **Status** | TODO |

---

## 2. Objective

EditKit turns user intent ("type a", "delete back", "paste", "add cursor below") into byte-range
mutations on the `DocumentBuffer` and keeps an in-memory model of N insertion points
(carets/selections). It provides a **custom coalescing command stack** so that each *logical*
action undoes/redoes as exactly one step, with unlimited history. All edits apply **synchronously
on the main thread** to the in-memory structure (piece table + line index are O(log n)); only the
heavy follow-up (re-highlight, full reflow) is deferred/async — those seams point at PRP-05/PRP-07.
The hard target is **P3: < 8 ms per keystroke at 1,000,000 lines**.

---

## 3. Contract coverage

Behaviors from `../PRP.md`:

- **§2 Typing feels instant** — insert/delete/replace are O(log n) through the piece table +
  incremental line-index update; no full-buffer work on the hot path. → **P3**.
- **§2 Multiple cursors** — N insertion points; type/delete at all simultaneously;
  add-next-occurrence; column (vertical/block) selection.
- **§2 Selection** — replace-selection-by-typing; selection-aware insert/delete. (Caret *movement*
  and hit-testing geometry are RenderKit/PRP-02; EditKit consumes the resulting offsets.)
- **§2 Undo / redo** — unlimited history; one logical action = one undo step (typed run coalesces,
  paste = one, find-replace-all = one, indent reflow = one); redo restores exactly.
- **§2 Never blocks** — edits are synchronous in-memory; highlight/reflow are debounced/async.

Perf targets: **P3** (typing < 8 ms @ 1 M lines). EditKit also provides the single-undo-step
primitive that **P8** (replace-all as one undo step, PRP-06) and PRP-07 (indent reflow) rely on.

Cross-PRP seams this PRP must leave open:
- **PRP-05/PRP-07 reflow seam:** after applying an edit, EditKit emits a `BufferChange` and does
  **not** itself recolor or re-wrap. RenderKit subscribes; HighlightKit debounces.
- **PRP-06 seam:** `EditSession.applyCompound(_:)` lets find-replace-all push many splices as one
  undo step.

---

## 4. Background the executor needs

Assume the executor knows Swift but not this codebase, AppKit text input, or piece tables.

### 4.1 What BufferKit (PRP-01) gives us

`DocumentBuffer` is an `actor`. Relevant surface (from PRP-01 — confirm exact signatures there):

```swift
actor DocumentBuffer {
    /// Total byte length (UTF-8). O(1).
    var byteCount: Int { get }
    /// Replace bytes in [range] with `bytes`. Updates piece table + line index. O(log n).
    func splice(_ range: Range<Int>, with bytes: [UInt8]) async
    /// Read a byte range (used by RenderKit for the visible window). O(log n + len).
    func bytes(in range: Range<Int>) async -> [UInt8]
    /// Line index helpers, all O(log n):
    func lineIndex(ofByteOffset off: Int) async -> Int
    func byteOffset(ofLineStart line: Int) async -> Int
    var lineCount: Int { get async }
    /// Change notification seam (PRP-01/PRP-02): publishes splices for the renderer.
    var changes: AsyncStream<BufferChange> { get }
}

struct BufferChange: Sendable {        // emitted by BufferKit on every splice
    let range: Range<Int>              // bytes replaced (old coordinates)
    let newLength: Int                 // length of inserted bytes
    let lineDelta: Int                 // change in line count
}
```

**Key fact for P3:** `splice` is the only mutation; it is O(log n). EditKit must never scan the
whole buffer per keystroke. Multi-cursor edits are *several* splices, but N is small (tens), so
total cost is O(N log n).

**Offsets are UTF-8 byte offsets** (PRP-00 §6). Carets at the UI layer move by grapheme; EditKit
stores byte offsets and converts at the boundary.

### 4.2 Why a custom undo stack (not `NSUndoManager`)

`NSUndoManager` allocates per registration, coalesces poorly, and crossing the main-thread/actor
boundary per keystroke would blow the 8 ms budget. We store **value-type commands** in a plain
array and apply their inverse. This is locked by PRP-00 §2.

The invertible unit is a **splice**: `replace bytes[range] with insertedBytes`. Its inverse is
`replace bytes[range.lowerBound ..< range.lowerBound+insertedBytes.count] with removedBytes`. If a
command stores both `removedBytes` and `insertedBytes`, undo and redo are symmetric and **redo
restores exactly** (byte-identical).

### 4.3 Multi-cursor model

We keep `selections: [Selection]`, each `Selection` = an `anchor` and `head` byte offset (caret =
empty selection where `anchor == head`). Invariants: sorted by `lowerBound`, non-overlapping,
deduped. A caret is a zero-width selection.

When typing inserts/deletes at multiple points, **apply splices right-to-left** (highest offset
first) so earlier splices don't shift later offsets. After applying, recompute each remaining
selection's offset by the cumulative delta of splices that occurred before it.

### 4.4 AppKit text-input seam (where keystrokes come from)

RenderKit's document `NSView` adopts `NSTextInputClient`. Its `insertText(_:replacementRange:)`,
`deleteBackward(_:)`, `deleteForward(_:)`, `insertNewline(_:)`, paste, etc. call into an
`EditSession` owned per document. EditKit defines `EditSession`; PRP-02/PRP-08 wire the AppKit
callbacks to it. EditKit does **not** import AppKit on the hot path (keep it testable); it takes
plain Swift inputs (a `String` to insert, a delete direction).

### 4.5 Gotchas

- **Grapheme vs byte:** "delete backward" must delete one *grapheme cluster* (could be 1–N bytes:
  emoji ZWJ sequences, accents). Compute the previous grapheme boundary, not `offset-1`.
- **Right-to-left application:** always splice high→low to keep offsets stable within one action.
- **Coalescing across selection edits:** only coalesce when the cursor set is "the same logical
  run" (see Step 5 predicate). A click that moves the caret breaks the run.
- **Empty-buffer / end-of-buffer:** delete-forward at EOF and delete-back at offset 0 are no-ops,
  not errors.
- **CRLF normalized to LF internally** (PRP-00 §2): EditKit only ever deals with `\n`. Newline
  conversion on save is FileKit (PRP-04).

---

## 5. Files

Create under `Editor/Sources/EditKit/`:

| Path | Purpose |
|---|---|
| `Editor/Sources/EditKit/Selection.swift` | `Selection`, `SelectionSet` (sorted, non-overlapping carets/selections). |
| `Editor/Sources/EditKit/EditCommand.swift` | `EditCommand` (one splice w/ removed+inserted bytes), `CompoundCommand`. |
| `Editor/Sources/EditKit/UndoStack.swift` | Coalescing command stack: push/undo/redo + coalescing predicate. |
| `Editor/Sources/EditKit/EditSession.swift` | The orchestrator: typing/delete/paste/replace, drives buffer + undo + selections. |
| `Editor/Sources/EditKit/MultiCursor.swift` | add-next-occurrence, column/block selection, add-cursor-above/below. |
| `Editor/Sources/EditKit/Grapheme.swift` | byte↔grapheme boundary helpers over a byte window. |

Modify:

| Path | Change |
|---|---|
| `Editor/Package.swift` | Add `EditKit` library target + `EditKitTests`; deps: `BufferKit`. |

Tests under `Editor/Tests/EditKitTests/` (see §7).

---

## 6. Steps

### Step 1 — Selection model

**Goal:** A sorted, non-overlapping set of carets/selections in byte coordinates.

**Do:**
1. In `Selection.swift`, define `struct Selection: Equatable, Sendable` with `var anchor: Int`,
   `var head: Int`. Computed `range: Range<Int>` = `min...max`; `isCaret: Bool` = `anchor == head`;
   `var caret: Int { head }`.
2. Define `struct SelectionSet: Sendable`: holds `private(set) var items: [Selection]` kept
   **sorted by `range.lowerBound`** and **non-overlapping** (merge/dedupe on insert).
3. Add `mutating func normalize()` — sort, merge overlapping, drop duplicates, ensure ≥1 item.
4. Add `func shifted(by deltas: [(at: Int, delta: Int)]) -> SelectionSet` — apply cumulative
   offset deltas (used after splices). A delta `at` applies to any offset `>= at`.

**Code sketch:**
```swift
struct Selection: Equatable, Sendable {
    var anchor: Int, head: Int
    var range: Range<Int> { min(anchor, head) ..< max(anchor, head) }
    var isCaret: Bool { anchor == head }
    var caret: Int { head }
}

struct SelectionSet: Sendable {
    private(set) var items: [Selection]
    init(_ s: [Selection]) { items = s; normalize() }
    mutating func normalize() {
        items.sort { $0.range.lowerBound < $1.range.lowerBound }
        var out: [Selection] = []
        for s in items {
            if let last = out.last, s.range.overlaps(last.range) || s.range.lowerBound == last.range.upperBound {
                // merge carets/selections that touch
                out[out.count-1] = Selection(anchor: min(last.range.lowerBound, s.range.lowerBound),
                                             head:  max(last.range.upperBound, s.range.upperBound))
            } else { out.append(s) }
        }
        if out.isEmpty { out = [Selection(anchor: 0, head: 0)] }
        items = out
    }
}
```

**Acceptance check:** `SelectionSetTests` — inserting overlapping selections merges them; touching
carets dedupe; `shifted(by:)` moves later carets and leaves earlier ones put.

---

### Step 2 — Grapheme boundary helpers

**Goal:** Move by one visible character (grapheme cluster), not one byte.

**Do:**
1. In `Grapheme.swift`, add `func previousGraphemeStart(before offset: Int, readingBytes: (Range<Int>) -> [UInt8]) -> Int`
   and `func nextGraphemeEnd(after offset: Int, readingBytes: ...) -> Int`.
2. Read a small bounded window around `offset` (e.g. 64 bytes back / forward, growing if the window
   splits a cluster), decode as UTF-8 into a `String`, and use `String.Index` grapheme stepping to
   find the boundary, then map back to a byte offset. Never read the whole buffer.
3. Handle window edges: if the candidate boundary lands at the window edge, widen and retry.

**Code sketch:**
```swift
enum Grapheme {
    static func previousGraphemeStart(before off: Int, read: (Range<Int>) -> [UInt8]) -> Int {
        if off == 0 { return 0 }
        var win = 64
        while true {
            let lo = max(0, off - win)
            let s = String(decoding: read(lo ..< off), as: UTF8.self)
            guard let lastIdx = s.indices.last else { return lo }
            let prev = s.index(before: s.endIndex)
            // byte length of the final grapheme:
            let tailBytes = s[prev...].utf8.count
            let boundary = off - tailBytes
            if boundary > lo || lo == 0 { return boundary }  // safely inside window
            win *= 2                                           // grew over the edge, retry
        }
    }
}
```

**Acceptance check:** `GraphemeTests` — deleting back over `"é"` (combining), a flag emoji, and a
ZWJ family emoji each removes exactly one cluster (correct byte count), at buffer start it is a
no-op.

---

### Step 3 — EditCommand (the invertible unit)

**Goal:** One value-type splice that can be applied, inverted, and coalesced.

**Do:**
1. In `EditCommand.swift` define `struct EditCommand: Sendable`:
   - `let range: Range<Int>` — bytes **removed** (in pre-edit coordinates).
   - `let removedBytes: [UInt8]` — what was there (for undo / exact redo).
   - `let insertedBytes: [UInt8]` — what replaces it.
   - `let timestamp: ContinuousClock.Instant` — for time-based coalescing.
   - Convenience: `var insertedRange: Range<Int>` = `range.lowerBound ..< range.lowerBound + insertedBytes.count`.
   - `var byteDelta: Int` = `insertedBytes.count - removedBytes.count`.
2. Define `struct CompoundCommand: Sendable` = `var parts: [EditCommand]` + `let label: String`
   (e.g. "Paste", "Replace All", "Indent"). One `CompoundCommand` = **one undo step**.
   Parts are stored **already ordered low→high**; apply high→low, undo low→high.
3. Add `func inverse(of c: EditCommand) -> EditCommand`:
   range = `c.insertedRange`, removed = `c.insertedBytes`, inserted = `c.removedBytes`.

**Code sketch:**
```swift
struct EditCommand: Sendable {
    let range: Range<Int>
    let removedBytes: [UInt8]
    let insertedBytes: [UInt8]
    let timestamp: ContinuousClock.Instant
    var insertedRange: Range<Int> { range.lowerBound ..< range.lowerBound + insertedBytes.count }
    var byteDelta: Int { insertedBytes.count - removedBytes.count }
}

struct CompoundCommand: Sendable {
    var parts: [EditCommand]           // sorted by range.lowerBound, ascending
    let label: String
    var selectionsBefore: [Selection]  // restored on undo
    var selectionsAfter:  [Selection]  // restored on redo
}
```

**Acceptance check:** `EditCommandTests` — `inverse(inverse(c)) == c` byte-for-byte; `byteDelta`
correct for pure insert, pure delete, and replace.

---

### Step 4 — Applying compound commands to the buffer

**Goal:** Apply/undo/redo a `CompoundCommand` against `DocumentBuffer` with stable offsets.

**Do:**
1. In `EditCommand.swift` (or a small `BufferApply.swift`), add an async applier:
   `func apply(_ cmd: CompoundCommand, to buffer: DocumentBuffer) async`.
2. **Apply forward:** iterate `parts` **descending** by `range.lowerBound`; for each call
   `await buffer.splice(part.range, with: part.insertedBytes)`. Descending order keeps every
   later (lower-offset) part's coordinates valid.
3. **Undo:** build inverses, then iterate **descending** by the inverse's `range.lowerBound`
   (i.e. the inserted ranges) and splice each back. Because parts were captured against the
   pre-edit buffer, undoing in descending inserted-offset order restores exactly.
4. Capture `removedBytes` *before* splicing when first building the command (Step 6), by reading
   `buffer.bytes(in: range)`.

**Code sketch:**
```swift
func apply(_ cmd: CompoundCommand, to buffer: DocumentBuffer) async {
    for p in cmd.parts.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
        await buffer.splice(p.range, with: p.insertedBytes)
    }
}
func undo(_ cmd: CompoundCommand, to buffer: DocumentBuffer) async {
    let invs = cmd.parts.map(EditCommand.inverse)
    for p in invs.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
        await buffer.splice(p.range, with: p.insertedBytes)
    }
}
```

**Acceptance check:** `ApplyTests` — apply a 3-part compound (insert at offsets 10/20/30), read
buffer, undo, buffer is byte-identical to original; redo reproduces the edited buffer exactly.

---

### Step 5 — UndoStack with the coalescing predicate

**Goal:** Unlimited history where a typed run coalesces into one step; everything else is its own
step; redo restores exactly.

**Do:**
1. In `UndoStack.swift` define `final class UndoStack` (main-thread confined; not Sendable across
   actors) with `private var undoStack: [CompoundCommand] = []` and
   `private var redoStack: [CompoundCommand] = []`.
2. `func push(_ cmd: CompoundCommand, coalescable: Bool)`:
   - Clears `redoStack` (a new edit invalidates redo).
   - If `coalescable`, the top of `undoStack` is also a coalescable typed run, **and**
     `shouldCoalesce(top, cmd)` is true → merge `cmd.parts` into the top command (extend its
     `insertedBytes`/range per part, update `selectionsAfter`, refresh `timestamp`). Else append.
3. `func canUndo / canRedo`, `func popUndo() -> CompoundCommand?` (moves to redo),
   `func popRedo() -> CompoundCommand?` (moves to undo).
4. **Coalescing predicate** `shouldCoalesce(_ prev: CompoundCommand, _ next: CompoundCommand) -> Bool`
   — coalesce **only** typed-character runs / contiguous deletes. Spell out precisely:

   **Coalesce when ALL hold:**
   - **Kind:** both are `coalescable` runs with the **same** `label` — one of `"Typing"` or
     `"Deleting"` (typing and deleting do not merge with each other).
   - **Time:** `next.parts.first.timestamp - prev.parts.last.timestamp <= 600 ms`
     (`Self.coalesceWindow`). A pause longer than this starts a fresh undo step.
   - **Locality / contiguity (per cursor):** the two actions have the **same cursor count**, and
     for each cursor the new splice is *adjacent* to the previous one:
     - Typing: `next.part.range.lowerBound == prev.part.insertedRange.upperBound` (caret kept
       moving right with no jump).
     - Deleting (backspace): `next.part.range.upperBound == prev.part.range.lowerBound`
       (deletions kept eating leftward, contiguous).
   - **No word-boundary break (optional, recommended):** typing a whitespace/newline after
     non-whitespace still coalesces, but a newline (`\n`) **ends** the run so the next line is a
     fresh undo step (matches editor muscle memory). Implement as: if the just-typed text contains
     `\n`, mark the top command `sealed` so the *next* push won't merge.
   - **Selection identity:** coalescing requires the cursor set didn't get rebuilt by a click /
     arrow move. The `EditSession` sets `coalescable = false` whenever selection was changed by a
     non-typing event since the last edit (Step 6 tracks a `selectionDirty` flag).

   **Never coalesce:** paste, replace-by-typing of a non-empty selection (it's a discrete replace),
   find-replace-all, indent reflow, programmatic edits → push with `coalescable: false`.

**Code sketch:**
```swift
final class UndoStack {
    static let coalesceWindow: Duration = .milliseconds(600)
    private var undoStack: [CompoundCommand] = []
    private var redoStack: [CompoundCommand] = []
    private var topSealed = false

    func push(_ cmd: CompoundCommand, coalescable: Bool) {
        redoStack.removeAll()
        if coalescable, !topSealed, var top = undoStack.last,
           shouldCoalesce(top, cmd) {
            for (i, p) in cmd.parts.enumerated() { top.parts[i] = merge(top.parts[i], p) }
            top.selectionsAfter = cmd.selectionsAfter
            undoStack[undoStack.count - 1] = top
        } else {
            undoStack.append(cmd)
        }
        topSealed = cmd.label == "Typing" && cmd.parts.contains { $0.insertedBytes.contains(0x0A) }
    }

    func shouldCoalesce(_ prev: CompoundCommand, _ next: CompoundCommand) -> Bool {
        guard prev.label == next.label,
              prev.label == "Typing" || prev.label == "Deleting",
              prev.parts.count == next.parts.count,
              let pT = prev.parts.last?.timestamp, let nT = next.parts.first?.timestamp,
              nT - pT <= Self.coalesceWindow else { return false }
        for (a, b) in zip(prev.parts, next.parts) {
            switch prev.label {
            case "Typing":   if b.range.lowerBound != a.insertedRange.upperBound { return false }
            case "Deleting": if b.range.upperBound != a.range.lowerBound { return false }
            default: return false
            }
        }
        return true
    }
}
```

**Acceptance check:** `UndoStackTests` —
- Typing `"hello"` as 5 pushes within the window collapses to **one** undo step; one undo removes
  all 5 chars; redo restores `"hello"`.
- A 700 ms pause between two characters yields **two** undo steps.
- Typing `\n` seals the run: chars on the next line are a separate step.
- A paste between two typed chars is its own step (3 steps total).

---

### Step 6 — EditSession: the orchestrator

**Goal:** Map UI intents → commands → buffer + undo + selection update, synchronously on main,
within the P3 budget; emit a deferred follow-up signal.

**Do:**
1. In `EditSession.swift` define `@MainActor final class EditSession`:
   - `let buffer: DocumentBuffer`, `let undo = UndoStack()`,
     `private(set) var selections: SelectionSet`, `private var selectionDirty = false`.
   - `var onApplied: ((CompoundCommand) -> Void)?` — the **seam** RenderKit/HighlightKit subscribe
     to (Step 8). Called after every apply/undo/redo with the change.
2. `func insertText(_ s: String)` — the typing hot path:
   - Encode `s` to `[UInt8]` once.
   - For each selection (build parts low→high): if selection is non-empty it's a
     **replace-by-typing** → that part removes the selected bytes (read them for `removedBytes`)
     and inserts `s`; mark the whole action `coalescable = false` (a replace is discrete). If all
     selections are carets → `coalescable = !selectionDirty`.
   - Read `removedBytes` per part via `await buffer.bytes(in:)` (empty for carets).
   - Build `CompoundCommand(label: "Typing", parts:…, selectionsBefore:…, selectionsAfter:…)`.
   - `await apply(cmd, to: buffer)`; `undo.push(cmd, coalescable:…)`.
   - Recompute `selections` = carets placed **after** each inserted run, via `shifted(by:)`.
   - Clear `selectionDirty`; call `onApplied?(cmd)`.
3. `func deleteBackward()` / `func deleteForward()`:
   - For carets: compute the grapheme boundary (Step 2) to get the byte range to remove; for
     non-empty selections: remove the selection (and that is **not** coalescable — it's a discrete
     delete-selection; only empty-caret deletes coalesce with label `"Deleting"`).
   - Build/apply/push exactly like `insertText` but with `insertedBytes = []`.
4. `func setSelections(_ set: SelectionSet, userInitiated: Bool)` — called by RenderKit on click /
   arrow / select-all. Sets `selectionDirty = userInitiated` (breaks the coalescing run).
5. `func undoLast()` / `func redoLast()`: pop from `UndoStack`, `await undo/apply` against buffer,
   restore `selectionsBefore`/`selectionsAfter`, call `onApplied?`.
6. `func paste(_ s: String)` — like `insertText` but always `coalescable: false`, label `"Paste"`.
7. `func applyCompound(_ parts: [EditCommand], label: String, finalSelections: [Selection])` —
   the **PRP-06 / PRP-07 seam**: push N pre-built splices as **one** non-coalescable step.

**Code sketch:**
```swift
@MainActor final class EditSession {
    func insertText(_ s: String) async {
        let ins = Array(s.utf8)
        let before = selections.items
        var parts: [EditCommand] = []
        let now = ContinuousClock.now
        var coalescable = !selectionDirty
        for sel in selections.items {                       // low→high
            let r = sel.range
            let removed = r.isEmpty ? [] : await buffer.bytes(in: r)
            if !r.isEmpty { coalescable = false }           // replace-by-typing is discrete
            parts.append(.init(range: r, removedBytes: removed, insertedBytes: ins, timestamp: now))
        }
        let after = newCarets(after: parts)                 // caret right after each insertion
        let cmd = CompoundCommand(parts: parts, label: "Typing",
                                  selectionsBefore: before, selectionsAfter: after)
        await apply(cmd, to: buffer)
        undo.push(cmd, coalescable: coalescable)
        selections = SelectionSet(after); selectionDirty = false
        onApplied?(cmd)
    }
}
```

**Acceptance check:** `EditSessionTests` —
- Type into an empty buffer → buffer holds the text, caret after it; undo empties it; redo restores.
- Select a word, type a char → word replaced by char, single undo step restores the word.
- Two carets, type "x" → both positions get "x", both carets advance, one undo removes both.

---

### Step 7 — Multiple cursors

**Goal:** Build the N-cursor model: add above/below, add-next-occurrence, column/block selection.

**Do:**
1. In `MultiCursor.swift` add (on `EditSession` via extension):
   - `func addCaretBelow()` / `func addCaretAbove()` — for each existing caret, find the same
     **visual column** on the adjacent line (column = grapheme count from line start, computed via
     line index + grapheme stepping), add a caret there, `normalize()`.
   - `func addNextOccurrence()` — take the primary selection's text; scan forward from the last
     selection's end for the next literal match (use `buffer.bytes` over a bounded forward window,
     growing until found or EOF); add it as a new selection; primary becomes the new one. Wraps to
     start if none ahead.
   - `func selectColumn(fromLine: Int, toLine: Int, fromColumn: Int, toColumn: Int)` — produce one
     selection per line spanning the column range (block selection). Lines shorter than `toColumn`
     get a caret clamped to line end.
   - `func clearSecondaryCarets()` — collapse to the primary caret (Esc).
2. All of these only build a new `SelectionSet`; editing then flows through Step 6 unchanged
   (type/delete already operate on all selections).
3. Column-range math uses grapheme columns (Step 2), not bytes, so block selection is correct
   across multi-byte chars.

**Code sketch:**
```swift
extension EditSession {
    func addNextOccurrence() async {
        guard let primary = selections.items.last, !primary.isCaret else { return }
        let needle = await buffer.bytes(in: primary.range)
        if let hit = await findForward(needle, from: primary.range.upperBound) {
            var items = selections.items
            items.append(Selection(anchor: hit.lowerBound, head: hit.upperBound))
            selections = SelectionSet(items)              // normalize merges dupes
        }
    }
    func addCaretBelow() async {
        var items = selections.items
        for sel in selections.items where sel.isCaret {
            let line = await buffer.lineIndex(ofByteOffset: sel.caret)
            let col  = await graphemeColumn(of: sel.caret, onLine: line)
            if let off = await byteOffset(line: line + 1, column: col) {
                items.append(Selection(anchor: off, head: off))
            }
        }
        selections = SelectionSet(items)
    }
}
```

**Acceptance check:** `MultiCursorTests` —
- `addCaretBelow` on column 3 lands at column 3 of the next line (and clamps if shorter).
- `addNextOccurrence` selecting `"foo"` adds the next `"foo"`; typing replaces both; one undo step.
- Block selection lines 2–5, cols 4–8, then type → all four lines edited at the column range.

---

### Step 8 — Deferred follow-up seam (never block; PRP-05/PRP-07)

**Goal:** Keep the hot path synchronous; push highlight/reflow off the keystroke.

**Do:**
1. `EditSession.onApplied` already fires per edit (Step 6). Document that EditKit itself does **no**
   highlighting or reflow — it only mutates buffer + selections and notifies.
2. Provide a small `EditDebouncer` helper (in `EditSession.swift`): coalesces rapid `onApplied`
   calls and, after an idle gap (e.g. 30 ms), invokes a `heavyFollowUp: (Range<Int>) -> Void`
   closure with the union of changed ranges. RenderKit/HighlightKit supply that closure.
3. The keystroke path must **not** await any highlight/reflow work — only `buffer.splice` (O(log n))
   and undo push (O(1)). This is what protects **P3**.
4. Leave a documented `// SEAM(PRP-05): incremental re-highlight of changed range` and
   `// SEAM(PRP-07): debounced reflow/wrap recompute` comment at the debouncer call site.

**Code sketch:**
```swift
final class EditDebouncer {
    private var pending: Range<Int>?
    private var task: Task<Void, Never>?
    var heavyFollowUp: ((Range<Int>) -> Void)?
    func note(_ r: Range<Int>) {
        pending = pending.map { $0.lowerBound.. ..<.. } ?? r   // union (sketch)
        task?.cancel()
        task = Task { try? await Task.sleep(for: .milliseconds(30))
                      if let r = pending { heavyFollowUp?(r); pending = nil } }
    }
}
```

**Acceptance check:** A test that drives 100 rapid `insertText` calls asserts `heavyFollowUp` is
invoked **once** (or a small number), and that each `insertText` returned without awaiting it.

---

### Step 9 — Wire the SPM target

**Goal:** `EditKit` builds and tests run.

**Do:**
1. Edit `Editor/Package.swift`: add `.target(name: "EditKit", dependencies: ["BufferKit"])` and
   `.testTarget(name: "EditKitTests", dependencies: ["EditKit", "BufferKit"])`.
2. Ensure strict concurrency is on (PRP-00 §2): `swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]`
   or the Swift 6 language mode already set in PRP-01.

**Acceptance check:** `swift build` and `swift test --filter EditKitTests` succeed.

---

## 7. Tests

All under `Editor/Tests/EditKitTests/`. One `XCTestCase` per type (PRP-00 §6).

| File | Cases |
|---|---|
| `SelectionSetTests.swift` | normalize merges overlaps; touching carets dedupe; `shifted(by:)` correctness. |
| `GraphemeTests.swift` | prev/next boundary over combining accent, flag emoji, ZWJ family; no-op at bounds. |
| `EditCommandTests.swift` | `inverse(inverse(c)) == c`; `byteDelta` for insert/delete/replace. |
| `ApplyTests.swift` | 3-part compound apply→undo→redo is byte-identical at each stage. |
| `UndoStackTests.swift` | typed-run coalescing (one step); 700 ms pause → two steps; `\n` seals; paste between typed chars → 3 steps; redo exact. |
| `EditSessionTests.swift` | insert/undo/redo; replace-by-typing single step; multi-caret insert one step; delete back over grapheme. |
| `MultiCursorTests.swift` | add caret above/below with column clamp; add-next-occurrence + replace-all-cursors one step; block selection edit. |
| `DebounceTests.swift` | 100 rapid inserts → `heavyFollowUp` coalesced; hot path doesn't await it. |
| `PerfTypingTests.swift` | **P3:** load `million.txt` into a `DocumentBuffer`, place caret mid-file, measure `insertText("x")` — assert **< 8 ms** average over 1,000 keystrokes (`measure {}` / `ContinuousClock`). |

Perf test detail (P3): use the PRP-00 §8 corpus `million.txt`. Warm the line index, then loop
1,000 single-char inserts at a mid-file caret; assert mean wall time per keystroke `< 8 ms` and no
single keystroke `> 16 ms` (one frame). The heavy follow-up closure must be a no-op in this test so
it measures only the edit path.

---

## 8. Definition of done

- [ ] `Selection` / `SelectionSet` with sorted, non-overlapping, deduped invariants + `shifted(by:)`.
- [ ] Grapheme boundary helpers (bounded-window) pass combining/emoji/ZWJ cases.
- [ ] `EditCommand` stores `range`, `removedBytes`, `insertedBytes`, `timestamp`; `inverse` is exact.
- [ ] `CompoundCommand` applies high→low and undoes to byte-identical original; redo exact.
- [ ] `UndoStack` coalescing predicate matches Step 5 (time 600 ms + per-cursor contiguity +
      same-label + selection identity + `\n` seal); unlimited history; redo invalidated on new edit.
- [ ] `EditSession`: insertText / deleteBackward / deleteForward / paste / undoLast / redoLast /
      `applyCompound` (PRP-06/07 seam) work; replace-by-typing and multi-caret edits are one step.
- [ ] Multiple cursors: add above/below, add-next-occurrence, column/block selection,
      clear-secondary; type/delete operate at all cursors simultaneously.
- [ ] `onApplied` seam + `EditDebouncer`; EditKit does no highlight/reflow itself (PRP-05/07 seams
      documented).
- [ ] **P3 met:** `PerfTypingTests` asserts < 8 ms/keystroke at 1,000,000 lines, no frame > 16 ms.
- [ ] `swift build` + `swift test --filter EditKitTests` green; strict concurrency clean (no
      data-race warnings).

---

## 9. Manual verification

Run from `Editor/`:

```sh
# Build the module + tests
swift build

# All EditKit tests
swift test --filter EditKitTests

# Just the P3 typing-latency assertion (needs corpus from PRP-01)
swift test --filter EditKitTests.PerfTypingTests
```

**What proves success:**
- `swift test --filter EditKitTests` reports all cases passing, including `UndoStackTests`
  (coalescing) and `ApplyTests` (byte-identical undo/redo).
- `PerfTypingTests` prints a per-keystroke mean and the assertion passes at **< 8 ms** on
  `million.txt` — this is the P3 proof. If it fails, the regression is on the edit path (a
  full-buffer scan slipped in, or highlight/reflow was awaited on the keystroke).
- A quick interactive smoke (once RenderKit/AppShell exist, PRP-02/PRP-08): open `million.txt`,
  hold a key — caret keeps up, no beachball; ⌘Z removes the whole typed run in one step; ⌘⇧Z
  restores it exactly; ⌥-drag makes a block selection and typing edits every line at once.
```
