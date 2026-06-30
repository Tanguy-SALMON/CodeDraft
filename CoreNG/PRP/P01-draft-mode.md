# PRP P01 — Draft mode

**Section:** Two modes  ·  **CoreNG status:** PARTIAL (difficulty 2/5)

## 1. What it is (user-facing)

One clean page. A single page to write on — the normal mode for quick notes, snippets, and scratch code. All draft tools (auto-save, naming, tags, search) are on. Entered automatically: open the app and start typing.

Key behavioral contract from the website (source of truth):
- A fresh untitled window **is** a draft. No save dialog, no "Untitled 2" modal.
- Draft tools (silent auto-archive, content-based naming, auto-tags, draft search) run **only** while the document is an untitled scratch.
- The moment a document is backed by a real file on disk, draft tools go **OFF** — you're editing a real file, not a scratch. This is the explicit on/off distinction Project mode depends on (see P02).

## 2. Legacy (v1) implementation

The draft system is welded onto `Document` (NSDocument subclass) and a shared store.

- `CodeDraft/Sources/Document/Document.swift`
  - `isDraftDocument` (line ~337) — gates every draft path; returns `DraftManager.shared.isDraftURL(fileURL)`. A document is a draft when its `fileURL` lives under the draft archive.
  - `autosaveDraftIfNeeded()` (~355), `flushDraftNow()` (~384) — write the buffer to the archive; both early-`guard self.isDraftDocument`.
  - `draftTitle(for:)` (~409) — content → display title (delegates to slug naming).
  - `captureSnippetIfNeeded()` (~454) — Paste-to-Draft entry; binds an archive URL on first capture.
  - Save path (~921–937) `shouldArchive = self.isDraftDocument` — only drafts archive on save.
  - A scratch with an empty buffer is treated as a draft via `self.isDraft || self.fileURL == nil` (~854).
- `CodeDraft/Sources/Models/DraftManager.swift`
  - `static let shared`, `isDraftURL(_:)` (~156), `updateDraft(at:content:title:fileExtension:)` (~202), `updateDraftSynchronously(...)` (~230), `allDrafts()` (~323), `drafts(matching:)` (~340), plus the token/stem/trigram search index (~464+).
- `CodeDraft/Sources/Models/DraftNaming.swift` — `slug(fromContent:)` Unix-slug naming.

**v1 "mode" is implicit**: there is no Mode enum. "Draft" = "fileURL is inside the archive dir". An untitled scratch is auto-bound into the archive on first edit, so it satisfies `isDraftURL` and the tools turn on. A real file never lives in the archive, so the same guards turn the tools off. The mode is a *location predicate*, not a state flag.

## 3. Current state in CoreNG

Draft mode is the baseline of CoreNG and is mostly already wired through the HostKit seams — but with a cleaner model than v1.

- `CoreNG/Editor/Sources/Features/Drafts/DraftsFeature.swift` — `DraftsFeature` (registered in `FeatureBootstrap.makeFeatures` line 53). Pure GLUE: per-document `DraftArchiver` subscribes to `ctx.lifecycle.events` (`willSave`/`didSave`/`autosaveTick`/`willClose`) and archives via `ctx.buffer`. Reads small scratches only (`maxScratchBytes = 256 KB`), dedupes by hash.
- `CoreNG/Editor/Sources/Features/Drafts/DraftStore.swift` — `DraftStore.shared`, `allocateURL(title:)`, `write(_:to:)`.
- `CoreNG/Editor/Sources/Features/Drafts/DraftNaming.swift` — `DraftNaming.slug(fromContent:)`.
- `CoreNG/Editor/Sources/Features/FeatureBootstrap.swift`
  - `FeatureDocumentInfo` (line 7) carries `url`, `displayName`, and crucially `isUntitledScratch: Bool { url == nil }` (line 15). **This is CoreNG's mode predicate** — `url == nil` means "draft", any URL means "file-backed".
  - `wireDocument(_:info:)` injects a closure re-read on demand so the predicate is always current.
- Auto-tags + draft search are already ported: `SemanticFeature` (auto-tags), `DraftSearchFeature` (⌘⇧K panel), `DraftSearchEngine` — all keyed off `DraftStore.shared`.
- `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift` — `static empty(coordinator:)` (line 47) creates an untitled scratch (`url: nil`). `OpenCoordinator.newDocument()` calls it.

**What exists:** untitled-scratch creation, silent auto-archive, naming, auto-tags, draft search — all gated on `isUntitledScratch`.

**What's missing / weak vs. parity:**
- The gate is `url == nil` only. v1's predicate is "URL is *inside the archive dir*". A draft that has been archived once still has `url == nil` in CoreNG (the archive URL lives inside `DraftArchiver`, not on the window), so the predicate holds — good. But there is **no explicit Mode concept** that a future Project mode (P02) can flip. Today "not a draft" is silently inferred from `url != nil`; nothing announces the mode to other features, the status strip, or menus.
- `AutosaveTick`-driven archiving exists but there is no per-keystroke debounce equivalent to v1's `autosaveDraftIfNeeded` cadence — confirm the lifecycle emits `autosaveTick` frequently enough that an in-flight scratch survives a crash (v1 archived on a timer).
- `captureSnippetIfNeeded` parity lives in `PasteToDraftFeature`; verify it shares the same allocated draft URL as `DraftArchiver` so a pasted snippet and subsequent edits don't fork into two archive files.

## 4. Implementation plan to parity

Goal: make Draft mode an **explicit, observable mode** (not just `url == nil`), so P02 can turn it off cleanly, and close the small archiving gaps.

1. **Introduce an explicit mode on `FeatureDocumentInfo`** (`FeatureBootstrap.swift`). Add `enum DocumentMode { case draft, file, project }` and `var mode: DocumentMode`. Derive it once in AppShell when building the info closure (`url == nil` → `.draft`; URL → `.file`; P02 will set `.project` for tree-child docs). Keep `isUntitledScratch` as a computed shim (`mode == .draft`) so existing features compile unchanged.
   - Seam: this is a HostKit-adjacent contract change in `Features` — no AppShell logic beyond populating the new field in `EditorWindowController.make(...)`.
2. **Route the mode predicate through every draft feature.** Replace `info().isUntitledScratch` checks in `DraftsFeature`, `PasteToDraftFeature`, `SemanticFeature` (auto-tag), and any DraftSearch wiring with `info().mode == .draft`. Behavior is identical today but becomes correct when P02 adds `.project` (a tree child that happens to have `url == nil`, e.g. a new unsaved file in a project, must NOT archive as a draft).
3. **Publish the mode to StatusContributions.** Add a tiny status item ("Draft" / file name) via the `StatusContribution` seam so the user sees which mode is active. AppShell already renders the status strip (`StatusStripView`).
4. **Confirm crash-safe cadence.** Verify `ctx.lifecycle.events` emits `autosaveTick` on a timer (parity with v1's periodic `autosaveDraftIfNeeded`). If it only fires on explicit save, add a debounced tick driven by `ctx.textChanges` (TextChangeStream seam) so an unsaved scratch is recoverable.
5. **Unify the snippet/draft URL.** Ensure `PasteToDraftFeature` and `DraftArchiver` agree on one allocated `DraftStore` URL per window (e.g. allocate in `DraftStore` keyed by document identity, or have PasteToDraft hand its URL to the archiver) so paste + edit don't produce duplicate archive files.
6. **No-op for `.file` / `.project`.** Assert (and test) that every draft feature early-returns when `mode != .draft`. This is the explicit "draft features OFF for real files" contract the website promises and P02 relies on.

## 5. Test scenarios

1. Launch the app, start typing in the fresh window → no save dialog; after a few seconds a file appears under the draft archive (silent auto-archive).
2. Keep typing → the same archive file grows; a second file is NOT created (hash dedupe + single allocated URL).
3. Type a meaningful first line → the archived file name is a Unix slug of the content (naming on).
4. Open ⌘⇧K Draft Search → the just-written scratch is findable; its auto-tags appear (tags + search on).
5. Open a real file from disk → status shows the file name (not "Draft"); edit and save it → NO new draft archive file is created (draft tools OFF for file-backed docs).
6. Paste a >40-char snippet into an empty scratch → it captures once; the archive file count increases by exactly one, and subsequent edits update that same file.
7. Force-quit while a scratch has unsaved text, relaunch → the archived scratch is present in Draft Search (crash-safe cadence).
8. Quit a window with a non-empty scratch (no explicit save) → `willClose` archives it silently, no modal.
