# PRP 09 — Title-Bar Rename

**Section:** Draft features  ·  **CoreNG status:** MISSING (difficulty 4/5)

## 1. What it is (user-facing)

Rename a draft from the title bar and the file on disk follows. Title, Recents, and editor update together.

## 2. Legacy (v1) implementation

**File:** `CodeDraft/Sources/Document/Document.swift`

V1 is an `NSDocument` subclass. macOS provides a built-in title-bar popover (via `NSWindowController` + `NSDocument`) when `window.representedURL` is set: clicking the title opens a rename field. `NSDocument` intercepts the rename via `rename(to:)` or `move(to:)` and handles the atomic file-system move, `NSDocumentController` Recents update, and window title refresh.

Key methods and state:
- `displayName` — `NSDocument` computed property; tracks `fileURL.lastPathComponent` minus extension when `displayName` is not overridden
- `windowControllerDidLoadNib(_:)` — sets `window.representedURL = fileURL` which enables the title-bar proxy icon + rename popover
- `rename(to newName: String)` / `move(to newURL: URL)` — `NSDocument` API; handles atomic `FileManager.moveItem`, updates `fileURL`, triggers `NSDocumentController.noteNewRecentDocumentURL`
- After rename, `NSTextView.window?.title` updates automatically because it is bound to `window.representedURL`

PRP 18 (v1) tracks this feature with status PENDING VALIDATION; branch `feat/18`.

## 3. Current state in CoreNG

**File:** `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`

CoreNG is **not** `NSDocument`-based. `EditorWindowController: NSWindowController` manages a plain `NSWindow`.

- `window?.representedURL` is set to the file URL in `make()` and updated in `adoptBackingURL(_:displayName:languageName:)` — this gives a proxy icon in the title bar.
- macOS's **built-in title rename popover does not appear** for non-`NSDocument` windows with `representedURL` set on macOS 15+. The popover is an `NSDocument` feature, not an `NSWindow` feature.
- `saveAs()` in `EditorWindowController` shows `NSSavePanel` for Save-As, updates `fileURL` and window state — this is the closest existing analog but requires a full panel interaction.
- `window.title` is set to `url.lastPathComponent` in `make()` and to the slug in `adoptBackingURL`.
- No rename-specific UI, no `FileManager.moveItem` call path, no Recents update.

**What needs to be built from scratch:**
- A title-bar accessory rename control (click-to-edit the window title)
- `FileManager.moveItem` rename + conflict detection
- `window.representedURL` + `window.title` update
- `NSDocumentController.shared.noteNewRecentDocumentURL` call for Recents
- Syntax / status strip language name refresh if extension changes
- Graceful handling of file-locked or permission-denied cases

## 4. Implementation plan to parity

**Step 1 — Title-bar click-to-edit control**
Add a custom `NSTextField` (or `NSTitlebarAccessoryViewController`) overlaid on the window title area. On single-click of the title label, swap it for an inline `NSTextField` in edit mode. On `Return` / focus-loss: commit the rename. On `Escape`: cancel. Style to match the window chrome (transparent background, system font, size matching `NSWindow.title` display).

Use `NSTitlebarAccessoryViewController` with `.aboveContent` placement and a zero-height accessory view that contains only the rename field — this keeps the proxy icon and traffic lights intact.

Alternatively, subclass `NSWindow` and override `mouseDown(with:)` on the title area to trigger rename mode. The accessory approach is cleaner.

**Step 2 — Validate new name**
Before committing:
- Strip leading/trailing whitespace
- Ensure non-empty
- If the new name has no extension and the old name had one, preserve the old extension (or prompt if the user explicitly changed it)
- Check for a file with the same name in the same directory; if conflict, append `-2`, `-3`, etc.

**Step 3 — Atomic rename on disk**
```swift
let newURL = fileURL.deletingLastPathComponent().appendingPathComponent(newName)
try FileManager.default.moveItem(at: fileURL, to: newURL)
```
Do this on a background thread; switch back to main on success.

On failure (permissions, locked file): show an inline error badge on the rename field (red border + tooltip); revert the field to the old name.

**Step 4 — Update window state**
On success:
```swift
window?.representedURL = newURL
window?.title = newURL.lastPathComponent
fileURL = newURL
```
Call `adoptBackingURL(newURL, displayName: newURL.deletingPathExtension().lastPathComponent, languageName: currentLanguageName)` to trigger status strip refresh.

**Step 5 — Update Recents**
```swift
NSDocumentController.shared.noteNewRecentDocumentURL(newURL)
```
This replaces the old Recents entry with the new URL on macOS 13+.

**Step 6 — Syntax refresh if extension changed**
If `newURL.pathExtension != fileURL.pathExtension`, re-run `DraftLanguageGuesser.guess(content:)` and re-apply syntax highlighting via `StatusContributions` / the syntax seam. This mirrors `adoptBackingURL`'s existing language-name path.

**Step 7 — Expose via `CommandRegistry`**
Register a `"file.rename"` command (no default shortcut; accessible via ⌘⇧S → "Rename…" menu item under File). The command focuses the title rename field. This gives keyboard-only access.

**HostKit seams used:** `WindowSurfaces` (title accessory view), `CommandRegistry` (`file.rename` command), `StatusContributions` (syntax/language refresh on extension change), `OpenRouter` (none — pure local file-system operation).

## 5. Test scenarios

- Click the window title of a file-backed draft → rename field appears in place of the title.
- Type a new name, press Return → file renamed on disk, window title updated, Recents updated.
- Rename to the same name → no-op, no disk write.
- Rename to a name that already exists in the same folder → `-2` suffix appended automatically.
- Press Escape during rename → field dismissed, original name restored, no disk change.
- Rename a `.draft` file to a `.py` name → syntax re-detected, highlighting updates.
- Rename a file in a read-only directory → error badge shown, rename field reverts.
- Rename a `.draft` scratch (untitled) — not applicable (no `fileURL`); rename field should not appear for untitled scratches.
- Rapid rename twice in succession → second rename operates on the already-renamed URL, not the original.
- Rename then immediately close → new filename persists; no stale reference.
