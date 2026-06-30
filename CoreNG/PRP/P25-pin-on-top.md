# PRP 25 — Pin on Top

**Section:** Workspace & looks  ·  **CoreNG status:** MISSING (difficulty 2/5)

---

## 1. What it is (user-facing)

Float a small editor window above every other app — handy to paste a command, copy a value, or fix something small in a loop without losing your place in the main app.

---

## 2. Legacy (v1) implementation

No standalone "pin on top" feature exists in v1's source under `CodeDraft/Sources/`. The feature exists in the **website description** as a promised capability but was never shipped in the legacy CotEditor-derived codebase. No `NSWindow.Level`, `.floating`, `alwaysOnTop`, or equivalent pattern is present in the legacy Swift sources (confirmed by grep).

This is a **net-new feature** for CoreNG.

---

## 3. Current state in CoreNG

No code for pin-on-top exists anywhere in `CoreNG/Editor/Sources/`. Grepping for `NSWindow.Level`, `.floating`, `alwaysOnTop`, `pinOnTop`, `windowLevel` returns nothing. The `EditorWindowController.makeWindow(title:)` creates a plain `NSWindow` with `level` left at the default (`.normal`).

---

## 4. Implementation plan to parity

### Step 1 — Add a `pinOnTop` command in `FeatureBootstrap` or a new `PinOnTopFeature`

Create `CoreNG/Editor/Sources/Features/PinOnTop/PinOnTopFeature.swift`:

```swift
import AppKit
import HostKit

@MainActor
final class PinOnTopFeature: AppFeature {
    func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "window.pinOnTop",
                title: "Pin Window on Top",
                subtitle: "Float the editor above all other apps",
                symbolName: "pin.fill",
                shortcut: KeyShortcut(key: "t", modifiers: Int(
                    NSEvent.ModifierFlags([.command, .shift]).rawValue)),
                run: { PinOnTopFeature.toggle() }
            )
        ])
    }

    static func toggle() {
        guard let w = NSApp.keyWindow else { return }
        w.level = (w.level == .floating) ? .normal : .floating
    }
}
```

Register it in `FeatureBootstrap.registerAppFeatures`.

### Step 2 — Visual feedback

When pinned, add a tinted toolbar border or update the window title suffix `" [Pinned]"` so it is obvious the window is floating. On un-pin, restore.

Minimal approach: toggle a `"📌"` prefix in `window.title` — no new views needed. Preferred: contribute a `StatusStripChip(id: "pin.chip", label: "Pinned", symbolName: "pin.fill")` to `app.status` when pinned and remove it when un-pinned.

### Step 3 — Menu item in `MainMenuBuilder`

In `AppShell/MainMenuBuilder.swift`, add a "Pin Window on Top" item to the Window menu with the same keyboard shortcut. Its `state` (checked / unchecked) should reflect `NSApp.keyWindow?.level == .floating`.

Bind via `app.commands.run("window.pinOnTop")`.

### Step 4 — Persist per-window (optional, difficulty +1)

If the user pins a window and then closes and re-opens the same file, re-apply the pinned level. Store a `Set<URL>` of pinned file URLs in `UserDefaults`. On `EditorWindowController.loadContent`, check the set and call `window?.level = .floating` if the URL is in it.

This step is optional for parity; the website copy only mentions the immediate "float above" behavior, not persistence.

---

## 5. Test scenarios

1. Open two editor windows + Safari. Run "Pin Window on Top" (`⌘⇧T`) on the first editor. Click Safari → first editor stays visible on top. ✓
2. Run the command again → window returns to normal level. ✓
3. Status strip shows a "Pinned" chip while floating; chip disappears when un-pinned. ✓
4. Command appears in the command palette under "Pin Window on Top". ✓
5. The second editor window is NOT affected — pinning is per-window. ✓
