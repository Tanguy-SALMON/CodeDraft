# PRP P19 — One-Button Run

**Section:** Open, run & convert  ·  **CoreNG status:** PARTIAL (difficulty 2/5)

---

## 1. What it is (user-facing)

One button runs your script with the right interpreter found for you, or reopens an office doc in its own app — always saving first.

- Play button (⌘R) in the toolbar
- Shebang → extension → syntax-name → LaunchServices routing
- Saves the file / archives the untitled scratch first, then runs
- Shows a brief in-window toast confirming what was launched

---

## 2. Legacy (v1) implementation

**Core router** — `CodeDraft/Sources/Document/SmartRunner.swift`
- `enum FileAction` — `.run(command:)` / `.openExternally(URL)` / `.revealInFinder(URL, reason:)`
- `enum ScriptCatalog` — `commands: [String:String]` (ext → cmd) + `commandsBySyntaxName: [String:String]` + `hasShebang(_:)`
- `enum SmartRunner.resolveAction(url:firstLine:defaultAppIsSelf:syntaxName:)` — pure, testable

**Script catalog** — hardcoded in `SmartRunner.swift` (`ScriptCatalog`); 16 languages; bare interpreter names resolved via login-shell PATH

**Terminal launch** — `DocumentWindowController.smartRun` calls `SmartRunner.resolveAction`, then the window controller spawns a `.command` wrapper script (self-cleaning temp file), opens it with `NSWorkspace.open(url:)`. This avoids the quoting/escaping problems of AppleScript for long paths.

**Untitled scratch run** — `Document.draftRunURL()` returns the archived draft URL; `DocumentWindowController.prepareAndAct` saves the draft then calls `resolveAction`.

**Office-extracted original routing** — `SmartRunner.originalURL(forExtractedURL:)` walks up from any URL inside a `.extracted/` folder to recover the original archive URL, so pressing play on an extracted doc reopens the source file externally.

**HUD feedback** — `RunnerHUD.show(in:symbol:message:isError:)` in `CodeDraft/Sources/Document Window/RunnerHUD.swift`; theme-tinted frosted capsule, spring animation, self-dismissing.

**Named-runner catalog / user presets** — v1 had a `RunnerConfig` / `seedStarterRunners` mechanism (per-runner name + command pairs stored in defaults); the UI was `RunnerSettingsView.swift`. This let the user add custom runners or rename them.

---

## 3. Current state in CoreNG

**Ported (working):**
- `Features/Runner/NGSmartRunner.swift` — `enum NGFileAction` + `NGSmartRunner.resolveAction(url:firstLine:defaultAppIsSelf:syntaxName:)` — 1:1 with v1
- `Features/Runner/NGScriptCatalog.swift` — `commandsByExtension` + `commandsBySyntaxName` + `hasShebang(_:)` — 16 languages, identical coverage
- `Features/Runner/RunnerFeature.swift` — `AppFeature`, registers `Command(id: "run.play")` via `CommandRegistry`; resolves front-document URL; shows inline `RunnerBannerView` toast
- `Features/Runner/RunService.swift` — `execute(_:settings:feedback:)` routes `.run` → AppleScript-based terminal launch (Terminal / iTerm / Ghostty); `.openExternally` via `NSWorkspace.open`; `.revealInFinder` via `activateFileViewerSelecting`
- `Features/Runner/RunnerSettings.swift` — `TerminalChoice` enum + `RunnerSettings` (UserDefaults-backed, `.automatic` resolves first-installed)
- `Features/Runner/ScratchRunProviding.swift` — protocol seam; `AppShell/EditorWindowController` must conform and implement `runnableURL()` (bridge for untitled-scratch archiving)

**Missing / gaps:**
1. **Named-runner catalog / user presets** — `NGScriptCatalog` is a hardcoded enum, no user-editable runner entries (`RunnerConfig.starterRunners` / `seedStarterRunners` not ported). `RunnerSettingsView.swift` equivalent does not exist in CoreNG.
2. **Office-extracted original routing** — `SmartRunner.originalURL(forExtractedURL:)` not present in `NGSmartRunner`. When play is pressed on a file inside a `.extracted/` folder, CoreNG tries to run it as a script instead of reopening the original archive externally.
3. **Stronger terminal launch** — v1 used a self-cleaning `.command` wrapper file opened via `NSWorkspace.open(url:)` to avoid AppleScript quoting issues. CoreNG uses AppleScript (`osascript -e`), which breaks on paths with single quotes / special chars.
4. **`ScratchRunProviding` conformance in AppShell** — `EditorWindowController` in `AppShell/EditorWindowController.swift` must implement `runnableURL()` (currently unconfirmed from source search).

---

## 4. Implementation plan to parity

### Step 1 — Verify `ScratchRunProviding` conformance in AppShell

Check `AppShell/EditorWindowController.swift` for conformance to `ScratchRunProviding`. If missing, add:

```swift
extension EditorWindowController: ScratchRunProviding {
    func runnableURL() async -> URL? {
        // If backed by a file, return fileURL.
        if let url = fileURL { return url }
        // Untitled scratch: archive to a draft, adopt as backing, return draft URL.
        // Wire to DraftsFeature.shared.flush(document:) or equivalent.
        return await draftStore.archiveAndFlush(window: self)
    }
}
```

### Step 2 — Add `originalURL(forExtractedURL:)` to `NGSmartRunner`

Port from `SmartRunner.originalURL(forExtractedURL:)` in v1. In `NGSmartRunner.swift` add:

```swift
public static func originalURL(forExtractedURL url: URL) -> URL? {
    var folder = url
    while folder.pathExtension != "extracted" {
        let parent = folder.deletingLastPathComponent()
        guard parent.pathComponents.count < folder.pathComponents.count else { return nil }
        folder = parent
    }
    let original = folder.deletingPathExtension()
    return FileManager.default.fileExists(atPath: original.path) ? original : nil
}
```

Then in `RunnerFeature.runFrontDocument(services:)`, before `NGSmartRunner.resolveAction`, check:

```swift
let effectiveURL: URL
if let original = NGSmartRunner.originalURL(forExtractedURL: url) {
    // Play on an extracted view → reopen the original file in its default app.
    RunService.execute(.openExternally(original), settings: settings, feedback: { msg in self.showBanner(msg) })
    return
}
effectiveURL = url
```

### Step 3 — Replace AppleScript terminal launch with `.command` wrapper

In `RunService.swift`, replace `openInTerminal(command:terminal:)` for the Terminal.app case with a self-cleaning wrapper:

```swift
private static func launchViaCommandFile(command: String) async -> String {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("codedraft-run-\(UUID().uuidString).command")
    let script = "#!/bin/bash\nrm -f \"\(tmp.path)\"\n\(command)\n"
    guard (try? script.write(to: tmp, atomically: true, encoding: .utf8)) != nil else { return "Failed to create run script" }
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
    NSWorkspace.shared.open(tmp)
    return "Launched in Terminal"
}
```

Keep the AppleScript path for iTerm and Ghostty (they don't support `.command` opening directly). Only Terminal.app uses the wrapper.

### Step 4 — Named-runner catalog (user presets)

Create `Features/Runner/RunnerCatalog.swift`:

- `struct RunnerEntry: Codable, Identifiable` — `name: String`, `command: String` (with `$FILE`)
- `class RunnerCatalog: ObservableObject` — `UserDefaults`-backed array of entries; `seedStarterRunners()` called on first launch to populate defaults
- Starter runners match `NGScriptCatalog.commandsByExtension` entries, giving them human-readable names ("Python 3", "Node.js", etc.)

Add a preferences pane (SwiftUI `RunnerSettingsView`) accessible from `Settings → Runner`.

> Note: This is a nice-to-have for parity. The core routing works without it; the catalog only affects the per-language display name in the banner.

---

## 5. Test scenarios

1. **Script file (backed)** — open `hello.py`, press ⌘R → Terminal opens, Python runs, banner reads "Launched in Terminal"
2. **Shebang** — file with `#!/usr/bin/env node`, press ⌘R → runs directly via `chmod +x && execute`
3. **Untitled scratch (Python content)** — new window, paste Python code, press ⌘R → draft archived, Python runs
4. **Office doc play** — open `report.docx`, ⌘R → Word / Pages opens the original file (not the extracted text)
5. **Extracted view play** — open `report.docx.extracted/document.txt`, press ⌘R → original `report.docx` reopens in its default app
6. **Extension-less draft with syntax** — file with no extension but syntax detected as "Swift", press ⌘R → `swift $FILE` runs
7. **Unrunnable file** — `image.png`, press ⌘R → `revealInFinder` if CodeDraft is default, else `openExternally`
8. **Path with spaces / special chars** — file at `My Scripts/hello world.py`, press ⌘R → runs correctly (quoting test)
9. **Terminal choice** — set preference to iTerm, press ⌘R → iTerm opens (AppleScript path)
