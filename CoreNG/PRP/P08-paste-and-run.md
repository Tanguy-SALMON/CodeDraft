# PRP 08 — Paste & Run

**Section:** Draft features  ·  **CoreNG status:** PORTED (difficulty 2/5)

## 1. What it is (user-facing)

Paste a snippet, the app spots its language, names it, saves it — ready to run in one click.

## 2. Legacy (v1) implementation

**Detection — `CodeDraft/Sources/Document Window/Content View/EditorTextViewController.swift`**

`textView(_:shouldChangeTextIn:replacementString:) -> Bool` (line ~447):
- Guards: `fileURL == nil`, `replacementString.count >= 40 || (contains "\n" && count > 2)`, and existing text is empty or all-whitespace
- Defers one runloop hop: `DispatchQueue.main.async { self.document?.captureSnippetIfNeeded() }`
- On success calls `confirmSnippetCapture(_:)` to show toast

**Capture — `CodeDraft/Sources/Document/Document.swift`**

`captureSnippetIfNeeded() -> SnippetCapture?`:
- Re-checks content length, checks `fileURL == nil`, hash-gates
- Calls `SyntaxManager.shared.settingName(documentName:content:)` then `DraftLanguageGuesser.guess(content:)` for language
- Calls `setSyntax(name:)` to apply highlighting immediately
- Calls `flushDraftNow()` to write archive synchronously
- Returns `struct SnippetCapture { var slug: String; var languageName: String? }`

**Toast — `confirmSnippetCapture`:** `RunnerHUD.show(in:symbol:"doc.text.badge.plus", message:)` — brief frosted overlay

**Run — `DocumentWindowController.smartRun` → `prepareAndAct`:**
- Calls `Document.draftRunURL()` which calls `flushDraftNow()` and returns `draftArchiveURL`
- Passes `syntaxName` to `SmartRunner.resolveAction(url:firstLine:defaultAppIsSelf:syntaxName:)`

## 3. Current state in CoreNG

**Files:**
- `CoreNG/Editor/Sources/Features/PasteToDraft/PasteToDraftFeature.swift`
- `CoreNG/Editor/Sources/Features/PasteToDraft/SnippetCapture.swift`
- `CoreNG/Editor/Sources/Features/PasteToDraft/DraftLanguageGuesser.swift`
- `CoreNG/Editor/Sources/Features/Runner/ScratchRunProviding.swift`
- `CoreNG/Editor/Sources/Features/Runner/RunnerFeature.swift`
- `CoreNG/Editor/Sources/Runner/NGSmartRunner.swift`

**Capture (`PasteToDraftFeature`):**
- `PasteObserver` observes `ctx.changes.stream` for `.user` inserts
- Reads full buffer (≤256 KB), passes to `SnippetCaptureDecision.decide(existingText: "", insertedText: fullText)`
- `minLength = 40`, gate: `existingText.allSatisfy(\.isWhitespace)` + (count ≥ 40 OR contains newline)
- Calls `DraftLanguageGuesser.guess(content:)` + `DraftNaming.slug(fromContent:)`
- Writes via `DraftStore.shared.allocateURL(title:)` + `DraftStore.shared.write`
- Shows banner via `ctx.surfaces.mountRaw(in: .inlineBanner)` → `PasteToDraftBannerView`

**Run (`RunnerFeature` + `ScratchRunProviding`):**
- `runnableURL()` on `EditorWindowController`: reads buffer, guesses language, slugs, writes to `DraftStore`, calls `adoptBackingURL(_:displayName:languageName:)` — sets `fileURL`, `window.representedURL`, `window.title`, applies syntax
- `RunnerFeature.runFrontDocument`: resolves URL from `representedURL` or `ScratchRunProviding.runnableURL()`, calls `NGSmartRunner.resolveAction`, substitutes `$FILE`, calls `RunService.execute`

**Known gap:**
`PasteToDraftFeature` always passes `existingText: ""` to `SnippetCaptureDecision.decide()`. The decision's `existingText.allSatisfy(\.isWhitespace)` check thus always passes — any non-empty buffer triggers the capture gate, not just pastes into a blank scratch. This can cause false-positive captures when pasting into an already-populated untitled buffer.

## 4. Implementation plan to parity

The feature is functionally complete end-to-end. One correctness fix and two polish items:

**Step 1 — Fix `existingText` in `PasteToDraftFeature`**
In `PasteObserver.handlePotentialPaste()`, before calling `SnippetCaptureDecision.decide`, read the buffer content *before* the paste (the pre-insert state). The `TextChangeStream` event should carry the pre-change buffer snapshot or byte range. If not available, read from `ctx.buffer` at the start of the observation handler before the insert is applied, and pass that as `existingText`. This matches v1's check of the actual prior content.

**Step 2 — Syntax highlighting on paste capture**
After `DraftLanguageGuesser.guess(content:)` returns a language name, wire it to the syntax-highlight engine via the appropriate `StatusContributions` or `ThemeProvider` seam so the buffer highlights immediately (v1 calls `setSyntax(name:)` synchronously). Currently the banner shows the language name but the editor may not re-highlight.

**Step 3 — Verify banner display**
Confirm `PasteToDraftBannerView` is actually rendered when `ctx.surfaces.mountRaw(in: .inlineBanner)` is called. If `AppShell` does not yet handle `.inlineBanner` surface mounting, implement a fallback `NSUserNotification` / `NSAlert`-free HUD similar to v1's `RunnerHUD`.

**HostKit seams used:** `TextChangeStream` (insert observation + pre-paste buffer read), `WindowSurfaces` (inline banner), `CommandRegistry` (⌘R for run, already registered), `OpenRouter` (none).

## 5. Test scenarios

- Open a new untitled scratch, paste 40+ chars of Python → banner appears, file written to Drafts, syntax highlighted as Python.
- Paste a shell script → language detected as Shell Script, `.sh` extension (post P04 language-extension fix).
- Paste into an already-populated scratch → no capture triggered (post existingText fix).
- After paste capture, press ⌘R → script runs in terminal without any additional "save" prompt.
- Paste < 40 chars, single line → no capture triggered.
- Paste into a file-backed document → no capture triggered (fileURL is non-nil).
- Paste code with a shebang as the first line → shebang not used as the slug; second non-blank line used instead (post P04 shebang fix).
