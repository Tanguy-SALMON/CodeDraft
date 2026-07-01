# P00 — Text-Model Bridge — Implementation PLAN

Companion to `P00-text-model-bridge.md`. This is the surgical checklist: exact files,
functions, order, and how each step is verified. **Bridge #1 (Steps 0–3) is the proof** —
stop and review after Step 3 before doing anything else.

Branch: `feat/coreng-textmodel-bridge` (already created off `main`).
Build/verify: `cd CoreNG && make app` (launch) and `swift test` from `CoreNG/Editor`.
⚠️ Don't leave a background `swift test`/build running on CoreNG's shared `.build` — it
blocks manual `make app` ("Another instance of SwiftPM is already running").

---

## Bridge #1 — the read-mirror + change stream (the proof)

### Step 0 — Add a synchronous live-text accessor to the surface
**File:** `AppShell/EditingSurface.swift` (protocol) + `RichTextSurface.swift` + `ViewportSurface.swift`
- Add to the `EditingSurface` protocol: `var liveText: String? { get }`.
- `RichTextSurface`: return the NSTextView's `string` (via `CodeEditorView.string`). Synchronous, main-actor — cheap.
- `ViewportSurface`: return `nil` (huge-file path is not mirrored; it already owns its buffer).
- **Why:** the mirror needs the current text synchronously on the main actor without an `await`
  round-trip through `saveSnapshot()`.

### Step 1 — The mirror sync function (NSTextView → ctx.buffer, coarse)
**File:** `AppShell/EditorWindowController.swift`, right after `ctx` is built (~line 277).
- Add a private debounced task property: `private var mirrorTask: Task<Void, Never>?`.
- Add `@MainActor private func syncBufferMirror(_ ctx: DocumentContext, text: String)`:
  1. Snapshot `let newBytes = Array(text.utf8)`.
  2. `mirrorTask?.cancel()`; assign `mirrorTask = Task { … }` (debounce ~80–120 ms, matching the
     existing highlight debounce in `CodeEditorView.scheduleHighlight`).
  3. Inside the task, on the buffer actor:
     `let oldLen = await ctx.buffer.byteLength`
     `try? await ctx.buffer.applyBatch([Edit(range: 0..<oldLen, replacement: newBytes)])`
  4. After the buffer update, emit the change on the main actor:
     `ctx.changes.yield(TextChange(range: 0..<oldLen, insertedLength: newBytes.count, provenance: .user))`
- **Coarse on purpose:** whole-document replace + one whole-document change event. Correct and
  trivially reviewable. `applyBatch` on a ≤256 KB scratch is microseconds; it never runs on the
  keystroke thread (debounced + actor-hopped).
- **Safety note to verify while coding:** `EditSession`/`SearchSession` share this buffer
  (`EditorWindowController.swift:274-275`) but on the RichText path they never *edit* it (typing
  goes through NSTextView's own undo), so mutating the buffer as a mirror does not desync them —
  their reads stay live. Confirm no EditSession-authored edits exist on the RichText path before
  finalizing.

### Step 2 — Wire textDidChange → the mirror
**File:** `AppShell/EditorWindowController.swift`
- The current `sf.onTextChange` is set at **:197-199** (before `ctx` exists) and only flips
  `isDocumentEdited`. **Re-assign it after `ctx` is created** (inside the `if let appCtx` block,
  ~after :318) so the closure can capture `ctx`:
  ```
  sf.onTextChange = { [weak self, weak w] in
      w?.isDocumentEdited = true
      guard let self, let text = self.surface?.liveText else { return }
      self.syncBufferMirror(ctx, text: text)
  }
  ```
- Do an initial sync once at open too (so a reopened file's mirror matches immediately), unless
  `openResult?.buffer` already carries the file's bytes (it does for opened files — only scratches
  start `.empty()`; still safe to sync-once for consistency).
- **No change needed in `CodeEditorView.swift`** — `textDidChange` already calls `onTextChanged?()`
  (:359), which is what fires `sf.onTextChange`. Verify the RichTextSurface plumbs
  `CodeEditorView.onTextChanged` → `onTextChange`.

### Step 3 — Verify the proof
- `swift test` (Features/AppShell): add the three unit tests from PRP §6
  (`bufferMirrorReflectsLiveText`, `changeStreamFiresOnEdit`, `draftArchivesAfterTyping`).
- `make app`: type in the blank scratch → trigger autosave tick / close window → confirm a
  correctly-named file lands in `~/.local/CodeDraft/Drafts/`; ⌘⇧K finds it.
- Confirm typing feels identical (no added latency) and a large file still opens via the viewport.

**➡️ STOP HERE. Review Bridge #1 before continuing.** If a draft archives after typing, the
thesis is proven and the remaining steps are mechanical.

---

## Fast-follow (same bridge) — precise ranges ✅ DONE (commit 591cf4f)

### Step 4 — Precise per-edit ranges via NSTextStorageDelegate ✅
**Files:** `AppShell/CodeEditorView.swift`, `RichTextSurface.swift`,
`AppShell/EditorWindowController.swift`, `HostKit/TextChange.swift`
- `CodeEditorView` sets `textStorage.delegate` and implements
  `textStorage(_:didProcessEditing:range:changeInLength:)`, ignoring attribute-only passes
  (syntax highlighting) and programmatic loads (`suppressEditEvents`); reports precise byte
  metrics via a new `onEdit` seam.
- `TextChange.fromEditedRange(...)` (HostKit, unit-tested) converts a UTF-16 edited range +
  previous byte length → UTF-8 byte offsets (surrogate-safe), deriving removed bytes from the
  net delta.
- The controller accumulates precise changes and flushes them **after** the buffer mirror
  updates (consistent read state), replacing the coarse whole-document event.
- **Why it mattered:** the coarse event made PasteToDraft treat every keystroke as a giant
  paste. Now typing never trips a capture; a real paste still does.

---

## Adjacent fixes (separate reviewable steps — NOT part of the proof)

### B3 — Make WindowSurfaces.mount actually appear ❌ NOT NEEDED (verified)
**Finding:** `mount` doesn't `addSubview`, but every *live* consumer already works around it by
grabbing `mountedView(for:)` and adding it to `window.contentView` themselves —
`FindFeature.swift:105-115` and `FindResultsFeature.swift:84-93`. So the missing `addSubview`
breaks nothing today, and "fixing" `mount` centrally would **double-add** those views.
Chat was the only consumer that might have relied on it, and Chat is parked. Revisit only if we
later want mount to own placement — and then remove the per-feature workarounds in the same pass.

### B4 — Bridge CommandRegistry → NSMenu
**File:** `AppShell/MainMenuBuilder.swift` (+ `HostKit/Command.swift`)
- Today `MainMenuBuilder` is hand-written static and `CommandRegistry` feeds only the palette.
- Generate `NSMenuItem`s (with key equivalents) from registered `Command`s so ⌘P/⌘K/find/etc.
  fire through the standard main-menu path; then delete the per-feature `addLocalMonitorForEvents`
  hacks (`AppDelegate.swift:259-273`, `DraftSearchFeature.swift:40-53`) once confirmed redundant.
- Verify every feature command is reachable by its shortcut with no local monitor.

---

## Commit plan (per project convention, only when asked)
- Step 0–3: `fix(coreng): text-model bridge #1 — NSTextView drives ctx.buffer + change stream (P00)`
- Step 4: `feat(coreng): precise per-edit ranges via NSTextStorageDelegate (P00)`
- B3: `fix(coreng): WindowSurfaces.mount adds views to the window (P00)`
- B4: `feat(coreng): generate main menu from CommandRegistry (P00)`

## Risk / rollback
- Smallest possible surface: Steps 0–2 touch ~3 files, ~40 lines, all additive. If typing
  regresses or drafts still don't archive, revert is one commit. The huge-file viewport path and
  the bespoke buffer/renderer are never touched.
