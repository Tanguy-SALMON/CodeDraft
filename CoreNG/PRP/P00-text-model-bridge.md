# P00 — Text-Model Bridge (the keystone)

**Status:** Proposed — awaiting review
**Type:** Foundation / architecture fix (not a feature)
**Why P00:** Every one of P01–P27 silently assumes this exists. It doesn't. This is the
disconnect that makes "code is ported but nothing works."

---

## 1. The one-paragraph truth

CoreNG's shipping editor is a **real NSTextView** (`CodeEditorView` / `RichTextSurface`).
You type into it, it saves, shortcuts fire, focus works. But **every feature reads from a
different, dead text model** — the `DocumentBuffer` piece-table held in `DocumentContext`,
which is a *frozen snapshot* taken at file-open (and `.empty()` for a new scratch). Nothing
ever copies your keystrokes from the NSTextView into that buffer, and the change-notification
seam (`TextChangeStream`) never fires. So the features aren't buggy — **they're wired to a
ghost.** This PRP builds the missing wire.

**Evidence (read these):**
- `AppShell/CodeEditorView.swift:358-362` — `textDidChange` only calls `onTextChanged?()` + re-highlights. Never touches the buffer or change stream.
- `AppShell/EditorWindowController.swift:197-199` — `sf.onTextChange = { w?.isDocumentEdited = true }`. That is the *entire* edit-notification path today.
- `AppShell/EditorWindowController.swift:273` — `let buffer = openResult?.buffer ?? DocumentBuffer.empty()`. Frozen at open; `.empty()` for scratches.
- `Features/Drafts/DraftsFeature.swift:75-76` — archiver reads `ctx.buffer.byteLength`; for a scratch that's `0` → `guard length > 0` fails → **nothing is ever archived.** This is exactly the symptom from the failed manual attempt.

---

## 2. What you'll feel when it's fixed (UX proof)

The feature everyone can see is **Drafts** — the test case that failed before.

1. Launch CodeDraft (CoreNG). A blank untitled scratch opens.
2. Type a few lines of anything.
3. Within the autosave tick (or on window close), a file **silently appears** in the draft
   archive (`~/.local/CodeDraft/Drafts/…`), auto-named from the content (`quick-sort.swift`,
   `todo-list.md`, …) — no dialog, no friction. Reopen it later from ⌘⇧K.

No new UI. No animation. **The win is that a feature that did nothing yesterday now just
works** — and it proves the wire is live for *all* the read/observe features at once, not
just Drafts.

---

## 3. The architecture decision this locks in

> **The NSTextView is the single source of truth for the edited document.**
> `DocumentContext.buffer` becomes a **live read-mirror** of it, kept in sync on every edit,
> and `DocumentContext.changes` (`TextChangeStream`) fires on every edit.

This is the decision the CoreNG project kept dodging — it built two models and never picked
one. We pick the NSTextView, because:
- It already works (typing, IME, undo, selection, save, find-bar, accessibility — all free).
- It's the surface for normal-sized files anyway (the piece-table viewport is only the
  huge-file fallback, routed by the profiler).
- **AI codes NSTextView correctly** far more often than a bespoke buffer/renderer — which is
  the whole "core optimized by AI" goal.

The bespoke `DocumentBuffer`/RenderKit path stays exactly where it is (huge-file viewport).
It is **not** deleted and **not** the editing surface. This PRP does not touch it.

---

## 4. Scope — one direction only

This bridge is deliberately **half** of the full wire, and that's the point of a reviewable proof:

| Direction | This PRP? | What it unlocks |
|---|---|---|
| **READ + NOTIFY** — NSTextView → `ctx.buffer` mirror + `ctx.changes` fires | ✅ **YES** | Drafts, PasteToDraft, ChangeMarkers (observe), Minimap, SemanticMemory, DraftSearch indexing, status line |
| **WRITE-BACK** — a feature edits via `EditSession` → reflected in the NSTextView | ❌ later (P00b) | Find-replace apply, Reformat apply, multi-cursor edits |

Every feature that only *reads/observes* the document lights up with this one bridge.
Features that *mutate* the document programmatically wait for the write-back bridge (P00b) —
scoped separately so this proof stays small and verifiable.

Also fixed here (small, same root area, needed for shortcuts/panels to actually appear):
- **B3** — `WindowSurfaces.mount` builds an `NSHostingView` but never adds it to the window
  (`HostKit/Surfaces.swift`; the mounted view is stored + alpha-animated, never `addSubview`'d).
- **B4** — `CommandRegistry` is never turned into `NSMenu` items; shortcuts only work where a
  feature also hand-rolled a local key monitor.

> B3/B4 are **listed** here for context but each ships as its own reviewable step in the PLAN.
> Bridge #1 (the read-mirror) is the proof; do it, review it, then continue.

---

## 5. How the blocks connect (the seam contract, already good — keep it)

The seam *shapes* are fine; only the *implementations* were disconnected. Reuse them as-is:

- **`TextChangeStream.yield(_:)`** — `HostKit/TextChange.swift:28`. O(1), coalesced, off-main
  flush at `.utility`. Call this once per edit. Signature:
  `TextChange(range: Range<Int>, insertedLength: Int, provenance: Provenance)`.
- **`DocumentBuffer`** — `BufferKit/DocumentBuffer.swift`, an `actor` with
  `applyBatch(_ edits: [Edit])`, `insert`, `delete`, `read`, `readString`, `byteLength`.
  Mirror = one `applyBatch([Edit(range: 0..<oldLen, replacement: newBytes)])` (full replace,
  fine because the NSTextView path is only ever small/normal files).
- **`DocumentContext`** — `HostKit/DocumentContext.swift`; `buffer`, `changes`, `lifecycle`
  are the three the read features consume.
- **`AppFeature.wireDocument(_:info:)`** — `Features/FeatureBootstrap.swift`; unchanged. Features
  already subscribe correctly (`DraftsFeature` on `ctx.lifecycle`, PasteToDraft/ChangeMarkers/
  Minimap on `ctx.changes.stream`). They just never received data.

---

## 6. Tests to validate (the bottom of every PRP)

**Unit (fast, `swift test` on the Features/AppShell targets):**
1. `bufferMirrorReflectsLiveText` — drive the sync entrypoint with a string; assert
   `ctx.buffer.readString(0..<byteLength)` equals it, and `byteLength == utf8.count`.
2. `changeStreamFiresOnEdit` — subscribe to `ctx.changes.stream`, perform an edit, assert one
   `TextChange` arrives with `provenance == .user`.
3. `draftArchivesAfterTyping` — untitled scratch + typed text + `.autosaveTick` →
   `DraftArchiver.archiveIfNeeded` writes a file (assert store received a write). This is the
   regression lock for the exact bug.

**Manual (the felt proof):**
4. `make app`, launch, type in the blank scratch, trigger autosave / close the window →
   a correctly-named file exists in the draft archive dir; ⌘⇧K finds it.

**Non-regression:**
5. Typing latency unchanged (sync is debounced + off-main; the piece-table rebuild never runs
   on the keystroke thread).
6. Huge-file path (ViewportSurface) untouched — open a large file, confirm it still routes to
   the viewport and behaves exactly as before.

---

## 7. Explicitly out of scope

- Write-back (EditSession → NSTextView) — that's **P00b**.
- The bespoke CoreText/RenderKit editing surface — stays as the huge-file viewport only.
- Precise per-edit ranges for ChangeMarkers — Bridge #1 emits a coarse whole-document change;
  precise ranges (via `NSTextStorageDelegate.didProcessEditing` range+delta) are a fast-follow
  inside this same bridge (see PLAN Step 2), not a blocker for the proof.
