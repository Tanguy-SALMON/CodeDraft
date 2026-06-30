# PRP 24 — Twelve Dark Themes

**Section:** Workspace & looks  ·  **CoreNG status:** PARTIAL (difficulty 2/5)

---

## 1. What it is (user-facing)

Twelve calm dark looks. The whole window tints to the color of the theme you pick — not just the syntax tokens but the titlebar, toolbar, and controls.

---

## 2. Legacy (v1) implementation

- **`ThemeManager`** (`CodeDraft/Sources/Setting Managers/ThemeManager.swift`) — loads `.cottheme` JSON bundles from `Resources/Themes/`. Each cottheme carries a background color + token colors + an `effectiveAccentColor`.
- **`DocumentWindow.contentBackgroundColor`** (`CodeDraft/Sources/Document Window/DocumentWindow.swift`) — `NSWindow` subclass whose `backgroundColor` is set to the theme's `background.color`; it also accepts a `frameColor` that tints the titlebar via a `CALayer` overlay or vibrancy tint.
- **`EditorTextView`** (`CodeDraft/Sources/Document Window/Text View/EditorTextView.swift`) — on every theme change writes `(window as? DocumentWindow).contentBackgroundColor = theme.background.color` so the window chrome picks up the dark background.
- **`NSColor.setThemeAccentColor(_:)`** (`CodeDraft/Sources/Utilities/AppKit/NSColor+ThemeAccent.swift`) — method-swizzles `controlAccentColor` and `selectedContentBackgroundColor` so every AppKit control, focus ring, and selection uses the active theme's accent. Called once per theme switch.
- **`ThemeAccentTint`** modifier (`CodeDraft/Sources/Views/SwiftUI/ThemeAccentTint.swift`) — SwiftUI `.tint()` modifier backed by `@AppStorage(.theme)` so SwiftUI controls auto-follow the theme.

End result: the full window — background, controls, titlebar — all tint to the chosen theme.

---

## 3. Current state in CoreNG

**What exists:**

- **`ThemeStore`** (`CoreNG/Editor/Sources/Features/Themes/ThemeStore.swift`) — all 12 immersive-dark variants hardcoded as `ThemeVariant` values with correct hex colors from the `.cottheme` files. No file-loading needed.
- **`ThemesFeature`** (`CoreNG/Editor/Sources/Features/Themes/ThemesFeature.swift`) — `AppFeature` that registers one `Command` per variant plus a `theme.cycle` command; applies via `app.theme.set(variant.theme)`; sets the first theme on launch; contributes a `StatusStripChip("themes.chip")`.
- **`ThemeProvider`** (`CoreNG/Editor/Sources/HostKit/ThemeProvider.swift`) — `AsyncStream<Theme>` broadcast; `ThemeProviding.current` and `.changes`; `ThemeProvider.set(_:)` is the only write path.
- **`EditorWindowController`** (`CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`) — subscribes to `appCtx.theme.changes` in `themeTask` and calls `sf.setSyntax(language:dark:)` on every emission.

**What is missing — the whole-window tint:**

`Theme` in CoreNG (`HighlightKit/Theme.swift`) stores only **token colors** (`[HighlightToken: ThemeColor]`); it has no `background` field and no `accentColor` field. `ThemeVariant` doesn't expose a background or accent either. When `setSyntax(language:dark:)` is called, `ViewportSurface` passes a boolean `dark` flag and uses only `Theme.defaultDark` / `Theme.defaultLight` (ignoring the variant's token colors entirely for background). The window's `backgroundColor` is never updated on theme switch, so the window stays at the system default. There is no equivalent of `NSColor.setThemeAccentColor` or `ThemeAccentTint`.

---

## 4. Implementation plan to parity

### Step 1 — Add `background` and `accent` to `Theme`

In `HighlightKit/Theme.swift`, add two optional fields:

```swift
public var background: ThemeColor?   // editor + window bg
public var accent: ThemeColor?       // control accent override
```

Add a convenience accessor: `public var backgroundNSColor: NSColor { ... }`.

Keep both optional so `defaultLight` / `defaultDark` continue to work without them.

### Step 2 — Populate them in `ThemeStore`

Each `Theme.make(...)` call in `ThemeStore.swift` should pass:
- `background`: the `.cottheme` `background.color` value for that variant (all 12 are near-black: `#121212`–`#181818` range).
- `accent`: the `keyword` color of that variant (the brightest, most distinctive token; legacy used `effectiveAccentColor` which is the highest-chroma key color).

### Step 3 — Wire window background in `EditorWindowController`

In `themeTask` where `sf.setSyntax(language:dark:)` is already called, also update the window:

```swift
if let bg = newTheme.background {
    let nsColor = NSColor(red: bg.r, green: bg.g, blue: bg.b, alpha: bg.a)
    window?.backgroundColor = nsColor
    window?.isOpaque = true
}
```

This mirrors the legacy `DocumentWindow.contentBackgroundColor` path without needing a custom `NSWindow` subclass.

### Step 4 — Wire control accent via method swizzle

Port `NSColor+ThemeAccent.swift` verbatim into `AppShell/` (no Defaults dependency). Call `NSColor.setThemeAccentColor(nsAccent)` from the same `themeTask` loop, after updating the window background. This re-uses the proven swizzle-IMP approach from v1.

### Step 5 — Apply to `ViewportSurface.setSyntax`

`ViewportSurface.setSyntax(language:dark:)` currently ignores the theme's token colors. Pass the full `Theme` object from the `AppContext` (via `appCtx.theme.current`) so `DocumentRenderView.applyTheme(_:)` receives the variant's actual colors, not just `defaultDark`.

Change `EditingSurface.setSyntax` signature to accept `theme: Theme` alongside `language`.

---

## 5. Test scenarios

1. Launch the app → first theme ("Black Magic Forest — Deep Undergrowth") applies; window background is near-black; toolbar merges visually; control accent is `#3dde90`.
2. Open command palette → type "Synthwave" → select → window background, tokens, accent all change to the Future Neon — Synthwave palette. No flicker.
3. Run `theme.cycle` command six times → cycles through 6 variants; window background updates each time.
4. Open a second editor window while a theme is active → new window opens with the current theme already applied (ThemeProvider.current is read on init).
5. Relaunch → first theme re-applies on launch (ThemesFeature applies `store.variants.first` in `registerApp`).
