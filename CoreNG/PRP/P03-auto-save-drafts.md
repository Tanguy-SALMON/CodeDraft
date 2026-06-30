# PRP 03 — Auto-Save to Drafts

**Section:** Draft features  ·  **CoreNG status:** PORTED (difficulty 2/5)

## 1. What it is (user-facing)

Whatever you type saves itself to your drafts folder as you go. Never asked to save, never lose work.

## 2. Legacy (v1) implementation

**File:** `CodeDraft/Sources/Document/Document.swift`

- `draftAutosaveTimer: Timer?` — 60-second repeating timer on `.common` runloop mode
- `startDraftAutosavingIfNeeded()` — wired from `applyContentToWindow()` after each file read
- `isDraftDocument: Bool` — `true` when `fileURL == nil` OR `DraftManager.shared.isDraftURL(fileURL!)`
- `autosaveDraftIfNeeded()` — hash-gated async write via `DraftManager.shared.updateDraft(at:content:title:fileExtension:)`; reuses `draftArchiveURL` across sessions
- `flushDraftNow()` — synchronous variant via `DraftManager.shared.updateDraftSynchronously(...)` for system-sleep/shutdown
- `lastDraftSavedHash: Int?` — content hash stored to skip no-op disk writes

**File:** `CodeDraft/Sources/Models/DraftManager.swift`

- `updateDraft(at:content:title:fileExtension:) async -> URL?` — reuses `existingURL` if provided; otherwise finds or creates `<timestamp>_<slug>.<ext>` in `~/.local/CodeDraft/Drafts/`
- `updateDraftSynchronously(...)` — sync variant for shutdown

## 3. Current state in CoreNG

**Files:**
- `CoreNG/Editor/Sources/Features/Drafts/DraftsFeature.swift`
- `CoreNG/Editor/Sources/Features/Drafts/DraftStore.swift`

`DraftsFeature` wires a `DraftArchiver` per document. Lifecycle events observed: `.willClose`, `.willSave`, `.didSave`, `.autosaveTick` — all call `archiveIfNeeded()`.

`archiveIfNeeded()` guards on `isUntitledScratch`, checks `ctx.buffer.byteLength ≤ maxScratchBytes` (256 KB), reads content via `ctx.buffer.readString(byteRange:)`, hash-checks via `lastHash`, computes slug via `DraftNaming.slug(fromContent:)`, allocates `DraftStore.shared.allocateURL(title:)`, writes atomically via `DraftStore.shared.write(_:to:)`.

`DraftStore.allocateURL(title:) -> URL` always returns `<slug>.draft` (collision-suffix `-2`, `-3`…).

**Gaps vs v1:**
- No `flushDraftNow()` / synchronous path for system-sleep or shutdown
- `DraftStore.list()` filters `pathExtension == "draft"` only — misses any v1 drafts stored with language extensions (`.py`, `.sh`, etc.)
- V1 uses `yyyy-MM-dd_HH-mm-ss_<slug>` filename format; CoreNG uses plain `<slug>.draft` — co-existing in the same Drafts dir is safe (mtime sort is unaffected) but CoreNG will show v1 timestamped names verbatim in the title

## 4. Implementation plan to parity

The core loop is working. Remaining polish:

1. **System-sleep / shutdown flush** — add a `NSWorkspace.willSleepNotification` observer in `DraftsFeature.wireApp` (or `AppDelegate`) that calls a synchronous `DraftStore.write` for each open `DraftArchiver`. Mirror v1's `flushDraftNow()` pattern.
2. **V1 draft compatibility** — update `DraftStore.list()` to also enumerate files with known language extensions (`.py`, `.sh`, `.js`, `.ts`, `.swift`, `.rb`, `.go`, `.md`, `.txt`) so migrating users' existing drafts appear in search.
3. **Verify autosave cadence** — confirm `autosaveTick` fires at ~60 s intervals in `EditorWindowController`; if the interval differs from v1's 60 s `.common` runloop timer, align it.
4. **Smoke-test the full path** — open an untitled scratch, type ≥ 40 chars, wait for tick, confirm `~/.local/CodeDraft/Drafts/<slug>.draft` exists with correct content and hash-skip on subsequent unchanged ticks.

**HostKit seams used:** `DocumentLifecycle` (lifecycle events), `TextChangeStream` (buffer reads), `OpenRouter` (none — pure storage).

## 5. Test scenarios

- Type in a new untitled scratch → file appears in `~/.local/CodeDraft/Drafts/` within ~60 s.
- Edit the same scratch → same `.draft` file updated in place, not a duplicate.
- Type identical content twice (no change) → no extra disk write (hash-skip).
- Quit the app mid-edit without saving → reopen → draft content is present in search results.
- Sleep the Mac during editing → wake, check draft file is up to date (post system-sleep flush fix).
- Open a v1 `.py` draft from the Drafts folder → appears in CoreNG's draft list.
