# PRP 07 — Silent Close

**Section:** Draft features  ·  **CoreNG status:** PORTED (difficulty 1/5)

## 1. What it is (user-facing)

Close a draft and it is already saved. No "Save changes?" pop-up ever.

## 2. Legacy (v1) implementation

**File:** `CodeDraft/Sources/Document/Document.swift`

`canClose(withDelegate:shouldClose:contextInfo:)` (line ~846):
- Guards `isDocumentEdited && isDraftDocument`
- Captures current content synchronously
- Calls `DraftManager.shared.updateDraft(at:content:title:fileExtension:)` async in a detached task
- Calls `autosave(withImplicitCancellability: false)` for the NSDocument layer
- Returns `true` immediately — the Save-changes sheet never appears
- For non-draft (file-backed) documents, falls through to standard NSDocument behavior (no change)

## 3. Current state in CoreNG

**File:** `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`

`windowShouldClose(_:) -> Bool`:
- For untitled scratches (`representedURL == nil` and not document-edited): returns `true` immediately
- For dirty file-backed docs: calls `saveDocument()` silently (no panel), returns `true`
- Never shows the "Do you want to save?" sheet for any document type

**File:** `CoreNG/Editor/Sources/Features/Drafts/DraftsFeature.swift`

`DraftArchiver` observes `.willClose` lifecycle event → calls `archiveIfNeeded()` synchronously before the window closes. The `DraftsFeature` is registered first in `FeatureBootstrap.makeFeatures` so its `.willClose` handler runs before other features tear down.

**What works:**
- Untitled scratch: archived by `DraftArchiver` on `.willClose`, window closes without modal
- File-backed draft (`.draft` file): saved silently by `windowShouldClose`
- No `NSSavePanel` or `NSAlert` is ever shown

**Minor gap:**
`archiveIfNeeded()` guards on `isUntitledScratch`. A file-backed `.draft` document that has been edited is saved via `saveDocument()` in `windowShouldClose` — this is correct behavior. Verify the save completes before the window fully closes (async save vs window teardown race).

## 4. Implementation plan to parity

The feature is functionally complete. Two polish items:

1. **Async-save race check** — in `windowShouldClose`, confirm that `saveDocument()` for file-backed drafts is synchronous or that `windowWillClose` does not run until the save task settles. If there is a race, adopt the v1 pattern: return `false` from `windowShouldClose`, kick off the async save, and call `close()` from the save completion handler.

2. **Edge case: 0-byte scratch** — `archiveIfNeeded()` has a `byteLength > 0` guard. Confirm closing an empty untitled scratch does not leave a 0-byte orphan `.draft` file and does not show any modal.

3. **Smoke-test with in-progress autosave** — close a scratch while `autosaveTick` is mid-flight; verify no double-write or hash corruption.

**HostKit seams used:** `DocumentLifecycle` (`.willClose` event), `TextChangeStream` (buffer read in `archiveIfNeeded`).

## 5. Test scenarios

- Open new scratch, type text, click the red close button → window closes instantly, no modal.
- Open existing `.draft` file, edit it, close → saved silently, no modal.
- Open existing `.draft` file, make no changes, close → closes instantly.
- Open scratch, type nothing, close → no `.draft` file created, no modal.
- Open scratch, type, immediately close before autosave tick fires → content present in Drafts folder.
- Close 10 drafts in rapid succession → no crash, all archived correctly.
