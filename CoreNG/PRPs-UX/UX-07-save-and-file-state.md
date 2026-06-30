# UX-07 — Save, Unsaved Changes, External Change & Read-Only

> Inherits everything in **[UX-00](./UX-00-design-system.md)** — principles, tokens, the shared
> component vocabulary (Inline Banner, Sheet, Status Strip), and the §4 template. Read UX-00 first.

---

## 1. Header

| Field | Value |
|---|---|
| **ID** | UX-07 |
| **Surface** | Save & file-state honesty: title-bar edited dot, Save / Save As / Duplicate, read-only marking, external-change awareness, unsaved-changes-on-close/quit |
| **Appears when** | Always present (the edited dot + Status Strip ride along every document window); the Inline Banners and Sheets appear only on the specific conditions below |
| **Binds to APIs** | **FileKit** (PRP-04): `FileService.save` / `encodedBytesForSave` / `AtomicWriter` (atomic save, encoding + EOL restore), `OpenMetadata.isReadOnly` (writability), `FileService.reopen` (Reload), `FileWatcher.watch` → `FileChange` (external change), `lossyEncodingRefused` (encode-loss guard). **AppShell** (PRP-08): `EditorWindowController` `window.isDocumentEdited` (the native dot), `saveDocument:` / Save As routing, `applicationShouldTerminate` + `presentSaveReview()` (graceful quit), crash-safe autosave. Dirty flag originates in **EditKit** (PRP-03). |
| **Status** | Draft |

---

## 2. The feature

The person wants two guarantees and one quiet truth:

1. **Never lose work.** Save is fast and safe; closing or quitting with unsaved edits always asks
   first; a crash or hard kill recovers what was typed.
2. **Never be surprised.** What is on disk and what is in the window stay honest with each other:
   if the file is read-only, they know before they try to overwrite it; if it changed underneath
   them, they are told and offered a choice.
3. **Never be nagged.** All of the above is delivered as *ambient status* (the native edited dot,
   the Status Strip, a thin Inline Banner) and escalates to a blocking **Sheet** only at the exact
   moment a real, document-altering decision must be made.

The Apple intent: the **native document model** already expresses "edited" and "read-only" — we
use it, we don't reinvent it. Honesty is the product; nagging is the anti-product.

---

## 3. Design — Think Apple

**Honesty without nagging.** macOS has a built-in grammar for document state, and a Mac user
already reads it fluently: the close-button **dot** means "unsaved," a **dimmed proxy icon** /
title means "can't write here," the title-bar **proxy icon** is the document's identity. We bind
to that grammar (`window.isDocumentEdited`, `window.representedURL`) instead of painting our own
badges. Inventing a custom "unsaved!" pill would be louder *and* less native — a double failure.

**Ambient status vs. decision Sheets — the dividing line.** UX-00 §5 ("Tell, don't trap")
governs every choice here:

- *Telling* (no decision required) → **Inline Banner** or **Status Strip**. "This file is
  read-only." "This file changed on disk." These never steal focus, never block typing, and the
  document stays fully interactive behind them.
- *Trapping* (a real, irreversible-ish decision tied to this document) → **Sheet**. "Save changes
  before closing?" "Overwrite the read-only file?" "Saving will lose characters in this encoding."
  A Sheet slides from the title bar, is document-modal (not app-modal — other windows keep
  working), and its rightmost button is the default.

The test we apply to every state: *can the user keep working and decide later?* If yes → Banner.
If acting wrong would silently destroy data or work → Sheet.

**Materials, type, symbols, motion.**
- Edited dot: the **system-drawn** close-button dot — we set the flag, AppKit draws it. No custom
  color (it is `controlAccent*`-neutral by system design).
- Inline Banner: `.underWindowBackground` material, one SF Symbol, one `labelColor` line, at most
  two trailing text-style buttons (UX-00 §3). Read-only uses `lock.fill`; external change uses
  `arrow.triangle.2.circlepath`.
- Read-only lock badge in the title area: a small `lock.fill` SF Symbol in `secondaryLabelColor`,
  weight-matched to the title text, beside the proxy icon — reinforcing the natively-dimmed title.
- Sheets: standard `NSAlert`/sheet — system buttons, system corner radius, system slide-in.
  Destructive choices ("Don't Save," "Overwrite") carry the **destructive** button role.
- Motion: only the system's. Banners fade in/out (`NSAnimationContext`, honoring Reduce Motion);
  sheets use the native slide. **No** spinner during a normal save — P11 keeps it sub-perceptual,
  so a save shows *nothing* (success is the absence of the dot). A progress affordance appears
  only if a save somehow crosses a visible threshold (see §6 threading).

**What we deliberately DON'T add.**
- No "Saving…" toast or HUD on every ⌘S — invisible-and-instant is the goal (P11).
- No auto-save-on-every-keystroke *over the user's file* (that would defeat "never silently
  overwrite" and surprise read-only users); the only background write is the **separate** crash
  autosave/journal (PRP-08 Step 8), never the document itself.
- No modal for read-only or external-change *notice* — those are ambient; only the *act* of
  overwriting/reloading is gated.
- No custom dirty badge, no custom "locked" overlay, no bespoke colors. Native or nothing.

---

## 4. Layout

Three distinct moments share one window. Wireframes fix placement/hierarchy, not pixels (UX-00 §4).

### 4a. The window's persistent state — edited dot + read-only lock + Status Strip

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ⦿  🔒 ▸ notes.txt                                                    — ☐ ✕     │  ← title bar
│ ▲     ▲   ▲ title (dimmed if read-only)            window controls ▲           │
│ edited proxy+lock badge                            (✕ shows system edited dot) │
├──────────────────────────────────────────────────────────────────────────────┤
│                                                                                │
│   the document text — always fully interactive                                 │
│                                                                                │
│                                                                                │
├──────────────────────────────────────────────────────────────────────────────┤
│  Ln 12, Col 4      UTF-8      LF      Swift          🔒 Read-only    ● Edited   │  ← Status Strip
└──────────────────────────────────────────────────────────────────────────────┘
        ▲ line:col        ▲enc  ▲eol  ▲lang            ▲ lock chip   ▲ dirty chip
```

- **Edited dot (title bar / close button).** The *native* document-edited indicator. AppKit draws
  the dot in the red close button and may dot the title; we only flip `window.isDocumentEdited`.
- **Proxy icon + read-only lock badge** (title leading). Native `representedURL` proxy icon; when
  read-only, the title text is system-dimmed and a small `lock.fill` sits beside the proxy.
- **Status Strip** (bottom, UX-00 §3). Mirrors the same truths textually for clarity and VoiceOver:
  encoding, EOL, language, a **🔒 Read-only** chip (only when locked), and an **● Edited** chip
  (only when dirty). These are *labels*, not buttons — pure ambient status.

### 4b. The read-only Inline Banner

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ 🔒  This file is read-only.                              Make Writable   Save As… │  ← Inline Banner
├──────────────────────────────────────────────────────────────────────────────┤
│   document text (fully editable in memory — only saving over the file is gated) │
```

Docked below the title bar. Appears when the opened file is not writable. Non-modal: the user can
still edit freely (edits live in the buffer); the banner just sets expectations and offers the two
honest exits — **Make Writable** (attempt to clear the read-only attribute) or **Save As…** (write
a new file). Trailing buttons are text-style (UX-00 §3).

### 4c. The external-change Inline Banner

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ 🔄  This file changed on disk.                              Reload    Keep Mine │  ← Inline Banner
├──────────────────────────────────────────────────────────────────────────────┤
│   document text (still editable; nothing is overwritten or reloaded yet)       │
```

Appears when `FileWatcher` reports the open file changed underneath us. Ambient, not modal —
nothing is lost, nothing is reloaded, until the user picks:
- **Reload** — discard the in-memory copy and re-open from disk (if the buffer is *also* dirty,
  Reload first escalates to the unsaved-changes Sheet, see 4d, because reloading would destroy
  unsaved edits — that is a real decision).
- **Keep Mine** — dismiss the banner; the next Save will overwrite the on-disk version (and, if the
  file is now read-only or changed type, the appropriate guard Sheet still applies).

### 4d. The unsaved-changes Sheet (close / quit)

```
        ┌───────────────────────────────────────────────┐
        │  Do you want to save the changes you made to   │
        │  “notes.txt”?                                  │
        │                                                │
        │  Your changes will be lost if you don’t save   │
        │  them.                                         │
        │                                                │
        │     [ Don’t Save ]        [ Cancel ]  [ Save ] │  ← Save is default (rightmost)
        └───────────────────────────────────────────────┘
                     ▲ destructive role        ▲ default
```

Slides from the title bar of the affected window (document-modal). **Save** is the default
(rightmost, Return); **Cancel** (Esc) aborts the close/quit; **Don't Save** is destructive. On
quit with several dirty windows, each is reviewed in turn (PRP-08 `presentSaveReview()`); Cancel at
any point aborts the whole quit and leaves every window untouched.

### 4e. The overwrite-read-only Sheet (only on the *act* of saving over a locked file)

```
        ┌───────────────────────────────────────────────┐
        │  “config.cfg” is read-only.                    │
        │  Do you want to overwrite it?                  │
        │                                                │
        │  [ Overwrite ]   [ Save As… ]      [ Cancel ]  │  ← Cancel default; Overwrite destructive
        └───────────────────────────────────────────────┘
```

Triggered only if the user presses ⌘S on a read-only document (the banner already warned; this Sheet
is the gate so we *never silently overwrite*). **Save As…** is the safe escape; **Overwrite** is
destructive and attempts to clear the lock then atomically write; **Cancel** is the default.

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module · intent) |
|---|---|---|
| **Edited dot** (title) | Clean ↔ dirty as the buffer changes; clears on successful save | EditKit (PRP-03) publishes dirty → AppShell `EditorWindowController` sets `window.isDocumentEdited = true/false` (PRP-08 Step 6). AppKit draws the dot. |
| **● Edited / 🔒 Read-only chips** (Status Strip) | Mirror dirty + writability; labels only | Same dirty flag; `OpenMetadata.isReadOnly` (FileKit PRP-04 Step 6) → chip visibility. |
| **Save (⌘S)** | Invisible & instant on success; on read-only → overwrite Sheet; on encode-loss → encoding-loss Sheet; on I/O failure → error Sheet | `saveDocument:` → AppShell controller → FileKit `FileService.save` → `FileSaver.encodedBytesForSave` (encoding + original EOL restore, PRP-04 Step 10) → `AtomicWriter.writeAtomically` (temp+fsync+`rename(2)`, PRP-04 Step 11). Clears dirty on success. |
| **Save As… (⇧⌘S) / Duplicate** | `NSSavePanel` for a new path; result becomes the document's URL (Save As) or a new untitled window (Duplicate); writes a fresh, writable file | AppShell routes new URL → FileKit `FileService.save` to the chosen path (atomic). Updates `window.representedURL`/title; Duplicate opens a new `EditorWindowController`. |
| **Read-only Inline Banner** | Shown when file not writable; **Make Writable** / **Save As…** | Writability from `OpenMetadata.isReadOnly` (FileKit PRP-04). Make Writable → attempt to clear the POSIX read-only/`immutable` attribute via FileKit, then re-check `isWritableFile`. Save As… → as above. |
| **Overwrite-read-only Sheet** | Only on ⌘S over a locked file; **Overwrite** / **Save As…** / **Cancel** | The read-only guard in `AtomicWriter` (`FileKitError.readOnly`, PRP-04 Step 11) — the Sheet is the UI for that thrown value. Overwrite → clear-lock + retry save; Save As… → new path. |
| **External-change Inline Banner** | Shown on `FileChange` for the open file; **Reload** / **Keep Mine** | FileKit `FileWatcher.watch` → `FileChange.modified/.deleted/.renamed` (PRP-04 Step 12), self-saves suppressed. Reload → `FileService.reopen`/re-open from disk (PRP-04 Step 9 path). Keep Mine → dismiss; subsequent Save overwrites. |
| **Reload-over-dirty escalation** | If Reload chosen while buffer is dirty → unsaved-changes Sheet first | Dirty flag (EditKit) gates whether Reload is a destructive decision → present Sheet before `FileService.reopen`. |
| **Encoding-loss Sheet** | On Save when the chosen/original encoding can't represent the edited text | FileKit `encodedBytesForSave` throws `FileKitError.lossyEncodingRefused` (PRP-04 Step 10) → Sheet offering "Save As UTF-8" / "Cancel"; never silently drops characters. |
| **Unsaved-changes Sheet (close/quit)** | On ⌘W / window close / ⌘Q with dirty docs; **Save** / **Don't Save** / **Cancel** | AppShell `windowWillClose` + `applicationShouldTerminate` → `presentSaveReview()` (PRP-08 Steps 6, 8). Save → FileKit async atomic save; Cancel aborts terminate via `reply(toApplicationShouldTerminate: false)`. |
| **Graceful-quit flush** | Multiple dirty windows reviewed in turn; never hangs; crash autosave recovers a hard kill | `applicationShouldTerminate` → `.terminateLater` + async review; all saves off-main via FileKit actor; crash-safe autosave/journal + launch-time recovery (PRP-08 Step 8). |

---

## 6. Building the API (no code)

Each item below is plain-language build guidance for the engineer/AI; the owning engineering PRP is
named. **No code.** All disk work happens off the main thread (UX-00 §5 "never a blank freeze").

**1. Dirty tracking → native edited dot (EditKit PRP-03 → AppShell PRP-08).**
EditKit must expose a single source of truth for "the buffer differs from the last-saved state" — a
boolean the window observes. The window controller mirrors it to `window.isDocumentEdited` (which
draws the dot) and to the Status Strip's **● Edited** chip and VoiceOver state. Flip to clean only
on a *confirmed successful* save (after `rename(2)` returns), never optimistically. Edge cases:
undoing back to the saved state should report clean again (EditKit tracks a save-point in the undo
history); an external Reload sets a new save-point and clears dirty.

**2. Atomic save preserving encoding + EOL (FileKit PRP-04, Steps 10–11).**
The save path takes the canonical UTF-8/LF buffer, restores the file's **original line-ending
style** (identity for LF), re-encodes to the file's **original encoding** unless the user explicitly
changed it, re-emits the BOM if the original had one, then writes via temp-file → `fsync` →
`rename(2)` **in the same directory** (so the replace is atomic on one volume) while copying the
source file's POSIX permissions onto the temp. Inputs: buffer + `OpenMetadata` (+ optional override
encoding). Output: success, or a typed error value (never a crash). Errors as values: read-only,
lossy-encode, and POSIX I/O failures all surface as `FileKitError` cases the UI maps to Sheets.
Threading: runs on FileKit's `actor`, off the main thread; the UI awaits it. **P11 budget: a
100 MB save completes < 500 ms** — fast enough that the UI shows nothing.

**3. Read-only detection + overwrite guard (FileKit PRP-04, Steps 6, 11).**
On open, FileKit records `isReadOnly` via `FileManager.isWritableFile` (+ `immutable`/`uappnd`
attributes). The UI reads it for the lock badge, the Status-Strip chip, and the read-only Inline
Banner — **without preventing in-memory editing**. The hard guarantee lives in `AtomicWriter`: it
checks writability **before touching anything** and throws `FileKitError.readOnly` if the target is
locked. The UI never bypasses this — the overwrite Sheet is the *only* way past it, and choosing
Overwrite asks FileKit to clear the attribute and retry. This is the "never silently overwritten"
contract (PRP.md §3) realized as: detect → tell ambiently → gate the act with a Sheet.

**4. FS-watch event → external-change Banner (FileKit PRP-04, Step 12).**
FileKit watches the open file (DispatchSource fd monitor with FSEvents parent-dir re-arm for the
atomic-replace case) and emits `FileChange` values, comparing on-disk modification date to the
open snapshot and **suppressing our own saves** so a self-save never raises a false alarm. The UI
subscribes to this stream on the window; on a real change it shows the external-change Inline Banner
(ambient — nothing reloaded yet). Reload re-runs the open pipeline from disk; Keep Mine dismisses.
Threading: event-driven (kqueue/FSEvents), dormant when nothing changes — no polling (protects P10
idle, PRP-08).

**5. Unsaved-changes-on-close/quit decision (AppShell PRP-08, Steps 6, 8).**
Window close consults the dirty flag; if dirty, present the unsaved-changes Sheet and only proceed
to close on Save (await the async atomic save) or Don't Save, and abort on Cancel. Quit uses
`applicationShouldTerminate` → return `.terminateLater`, then review each dirty window in a
structured async task, calling `reply(toApplicationShouldTerminate:)` exactly once at the end
(true unless any window was Cancelled). Inputs: the set of dirty controllers. Output: a single
terminate reply. Edge: a save failing during review keeps the app alive and surfaces the error
rather than losing the work or hanging.

**6. Graceful-quit flush without hang + crash safety (AppShell PRP-08, Step 8).**
**Never block the main thread on disk I/O** during quit — every save is the FileKit async atomic
save; the review sheets are non-blocking; the terminate reply is guaranteed to fire once even on
save failure. Independently, FileKit/AppShell writes a small **crash-safe autosave/journal** beside
the doc (or in app support) on edit — debounced and *event-driven, not polled* — so a `kill -9` or
power loss loses nothing; on next launch the app detects orphaned autosaves and offers recovery.
This is what makes "graceful quit never loses unsaved work and never hangs" (PRP.md §6) true even
under hard failure.

**7. Felt-performance of save (FileKit PRP-04 · P11).**
Because P11 keeps a 100 MB save under 500 ms and typical files far under that, the normal-success UI
is *silence* — the dot simply clears. A visible progress affordance (a subtle indeterminate
indicator in the Status Strip, never a beachball, never a blocking sheet) is allowed **only** if a
save exceeds a small threshold (e.g. > ~1 frame of perceptible delay on an unusually large or slow
volume), satisfying UX-00 §5 "never a blank freeze" without nagging on the common case.

---

## 7. Tests to validate

### UX acceptance (look / feel / HIG / keyboard / light-dark / VoiceOver)
- **Edited dot correctness.** Typing sets the native close-button dot and the Status-Strip ●
  Edited chip; a successful ⌘S clears both; undoing back to the saved state clears both again.
  VoiceOver announces "edited" / "saved" state.
- **Banners are non-modal.** With the read-only banner *and* the external-change banner showing,
  the document still accepts typing, caret moves, scrolling, find — focus is never stolen, Esc
  does not dismiss the document. The banners use `.underWindowBackground`, one symbol, ≤ two
  text-style buttons (UX-00 §3 conformance).
- **Sheets only for decisions.** Confirm a Sheet appears *only* for: unsaved-changes on
  close/quit, overwrite read-only, reload-over-dirty, and encoding-loss — and **never** merely to
  *report* read-only or an external change. Each Sheet's rightmost button is the default,
  destructive choices carry the destructive role, Esc = Cancel, Return = default.
- **Keyboard-only.** ⌘S, ⇧⌘S, ⌘W, ⌘Q reach every behavior; every Sheet and Banner button is
  reachable and operable without the mouse.
- **Light & dark.** Edited dot, lock badge, banners, chips, and sheets adapt automatically via
  system colors/materials and `NSAppearance` — verified by toggling system appearance with each
  surface visible. Reduce Motion honored (banner fades / sheet slides suppressed).

### Functional (does the block do the right thing against the API)
- **Atomic save, no half-files.** Save → assert no leftover `.tmp`, target is whole; simulate a
  failed `rename`/interrupt → original file is intact (FileKit AtomicSaveTests binding).
- **Encoding + EOL preserved.** Open a CRLF / UTF-16 / BOM file, save unchanged → bytes are
  byte-identical (original EOL + encoding + BOM restored).
- **Read-only never silently overwritten.** ⌘S on a `chmod 0444` file → `FileKitError.readOnly`
  surfaces as the overwrite Sheet; Cancel leaves the file untouched; Save As… writes a new file;
  Overwrite only writes after the lock is cleared.
- **Encoding-loss refused.** Type an emoji into a Latin-1 doc, ⌘S → `lossyEncodingRefused`
  surfaces as the encoding-loss Sheet; no characters are silently dropped.
- **External change offers reload/keep.** Modify the open file on disk (plain append *and* atomic
  replace) → the external-change banner appears (re-arm works); Reload pulls disk content; Keep
  Mine then ⌘S overwrites; a self-save raises **no** banner (suppression works).
- **Reload-over-dirty escalates.** Reload while the buffer is dirty → unsaved-changes Sheet shows
  first; Cancel keeps the in-memory edits.
- **Quit never loses work.** Edit, ⌘Q → Sheet; Cancel keeps the app running and the doc untouched;
  Save then quit writes everything; with multiple dirty windows each is reviewed and Cancel aborts
  the whole quit. `applicationShouldTerminate` returns `.terminateLater` and replies exactly once
  (PRP-08 LifecycleTests binding).
- **Crash recovery.** `kill -9` mid-edit, relaunch → recovery of the unsaved edit is offered.

### Felt-performance (the user-experienced P-target)
- **P11 — 100 MB save < 500 ms.** A ⌘S on a 100 MB document completes with **no visible jank**
  and no spinner: the edited dot clears within the same interaction, the window never beachballs,
  and typing remains responsive throughout (save is off-main). The progress affordance does **not**
  appear for an in-budget save; it appears only when a save crosses the perceptible threshold.
- **No-hang quit.** Quitting with a large dirty document flushes via the async atomic save and the
  app terminates promptly — never an indefinite spinner, never a blocked main thread.
