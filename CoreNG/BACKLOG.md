# CoreNG Backlog

> CoreNG is the clean-room editor core (`CoreNG/Editor/`, SwiftPM). This backlog tracks
> issues and features specific to the CoreNG app shell and feature layer.
> Legacy-app backlog lives at `../BACKLOG.md`.

---

## Drop-to-open in empty window

When the user drags a file onto an **empty CoreNG window** (no text, no file loaded), the
window should open that file in place — same window, no new window opened.

**Current behaviour:** the drag is ignored (or dropped into a new window).

**Target behaviour:** if the front window's buffer is empty and unmodified, intercept the
drop, call `coordinator.open(url:)` with that window as the target, replace in-place.
If the window has content, fall back to the existing "open new window" behaviour.

**Where to wire:**
- `AppShell/EditorWindowController.swift` — implement `NSDraggingDestination`
  (`draggingEntered`, `performDragOperation`) on the window or its content view.
- Check `isDirty == false && buffer.isEmpty` before deciding to replace vs. open new.

---

## Grid: reduce color intensity + align rules to text baselines

Two separate sub-issues found after the P15 faithful port:

**1. Color too strong** — `bg.blended(withFraction: 1/16, of: .black)` is still visually
loud on light themes. Target: `1/32` (half the current intensity). This matches VS Code's
barely-visible graph-paper feel — the grid should be a hint, not a feature.

**2. Horizontal rules misaligned** — rules are drawn at uniform intervals starting from
`y = 0`, but actual text line origins are offset by `textContainerInset` (typically 8 pt)
plus the first line's baseline. Rules should start at the first text baseline and repeat
every `lineHeight` from there, so each rule sits under its line of text.

**Where to fix:**
- `CoreNG/Editor/Sources/Features/Grid/EditorGridFeature.swift`
- `GridOverlayView` or `GridNSView` — adjust `startY = textContainerInsetY + lineHeight`
  and reduce blend fraction to `1/32`.

---

## Settings modal (macOS-standard preferences window)

CoreNG has no preferences UI. The app needs a standard macOS **Settings window** (⌘,)
with tabbed panes — the same pattern used by every professional macOS app.

**Minimum viable panes:**
| Pane | Key settings |
|------|-------------|
| **General** | Default font family + size, tab width, line height |
| **Appearance** | Theme picker, minimap on/off, grid on/off, line numbers |
| **Editor** | Soft-wrap, indentation guides, scroll past end |
| **Runner** | Terminal choice (Terminal / iTerm / Ghostty / Automatic) |

**Implementation notes:**
- Use `NSWindowController` + SwiftUI `Form` per pane, or a single `TabView`.
- Settings values live in `UserDefaults`; expose them via `@AppStorage` in SwiftUI panes.
- Wire ⌘, to `AppDelegate.openSettings()` / `NSApp.sendAction(#selector(showPreferencesWindow:), …)`.
- On macOS 13+ prefer `Settings {}` scene in SwiftUI app lifecycle; for AppKit lifecycle
  (our case) use a dedicated `SettingsWindowController`.

---

## Default monospace font — bundle and load at startup

CoreNG currently falls back to the system default font (San Francisco or Helvetica), which
is proportional. A code editor must default to **monospace**.

**Plan:**
1. Bundle at least one monospace font in the `Resources/Fonts/` folder of the AppShell
   target — **JetBrains Mono** (OFL licence, well-hinted, wide language coverage) is the
   first choice. Add the `.ttf` files to the target's `Copy Bundle Resources` phase.
2. Register on launch: `CTFontManagerRegisterFontsForURL(fontURL, .process, nil)`.
3. Set the default `EditorFont` to `NSFont(name: "JetBrainsMono-Regular", size: 13)` —
   falling back to `NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)` if
   registration fails (e.g. sandboxed).
4. Expose the font choice in **Settings → General**.

**Files to touch:** `AppShell/AppDelegate.swift` (registration), `HostKit/Surfaces.swift`
or a new `FontProvider` service (default font query), each surface's init (consume default
font), Settings pane.

---

## App icon — set in title bar and dock

The CoreNG app ships without a proper icon: the title bar shows a generic document icon
and the Dock shows a blank square.

**Two things to fix:**

1. **Window title-bar icon** (`NSWindow.representedURL` / `NSWindow.setTitleWithRepresentedFilename`):
   already sets a file-proxy icon for saved documents. For unsaved/untitled windows, set
   `window.representedURL = nil` and assign `window.windowTitlebarAppearsTransparent = false`;
   optionally set a custom button image via `window.standardWindowButton(.documentIconButton)?.image`.

2. **Dock + app icon** (`AppIcon.appiconset`):
   The `CoreNG/Editor/Resources/Assets.xcassets/AppIcon.appiconset/` slot is empty (or
   missing PNGs). Copy the canonical brand PNGs from the root `CodeDraft/Resources/AppIcon.icon/`
   (or regenerate via `Tools/IconGen`) into the CoreNG asset catalog so the Dock, Finder,
   and Mission Control all show the correct halo logo.

   Required sizes: 16 16@2x 32 32@2x 128 128@2x 256 256@2x 512 512@2x.

---

## Per-window timing metrics in the status bar

**Current problem:** the bottom status strip shows the same launch time for every open
window — it reads the app-level clock, not the per-document open time. Opening a second
file shows the same timestamp as the first window.

**Target behaviour:** each window tracks its own stopwatch, and the status bar shows
real per-document timings. The strip should surface metrics that give the user genuine
signal about editor performance:

| Metric | Trigger | Display |
|--------|---------|---------|
| **Open** | file loaded and first render complete | `Opened in 0.34 s` |
| **Save** | `⌘S` write-to-disk completes | `Saved in 12 ms` |
| **Reformat** | reformat command finishes | `Reformatted in 0.8 s` |
| **Paste / large insert** | paste of > ~500 chars | `Pasted 2 400 chars in 4 ms` |
| **Find / replace-all** | replace-all completes | `Replaced 47 occurrences in 6 ms` |
| **Extraction** | archive or office extraction done | `Extracted in 1.2 s` |

**Display rules:**
- Only the most recent metric is shown; it fades out after **4 s** (spring fade, 0.3 s).
- Tapping the metric area opens a lightweight **Timing log** popover listing the last
  ~20 ops for the current document (op name, duration, timestamp).
- Metrics that take < 5 ms are suppressed (noise).
- All measurements use `clock_gettime(CLOCK_MONOTONIC_RAW)` or `CFAbsoluteTimeGetCurrent`
  — wall-clock milliseconds, not CPU time.

**Where to wire:**
- `HostKit/Surfaces.swift` — add `reportTiming(label: String, duration: TimeInterval)` to
  `WindowSurfaces`; AppShell fills it by forwarding to the `StatusStripView`.
- `AppShell/StatusStripView.swift` — add a `timingLabel` slot to the right side of the
  strip; animate in/out via `NSAnimationContext` or SwiftUI `.transition(.opacity)`.
- Each feature calls `ctx.surfaces.reportTiming?("Save", duration)` at the end of its
  timed operation — zero extra threading required.
- **Open time** is special: start the clock in `OpenCoordinator.open(url:)` before routing,
  stop it in `EditorWindowController` after `surface.focus()` returns.

---

## Menu-bar reorganization + "Merge All Windows" toolbar button

Personal-fit tidying of the main menu bar (`CoreNG/Editor/Sources/AppShell/MainMenuBuilder.swift`,
`MainMenuBuilder.build` builds the top-level order) plus a window-merge affordance in the title bar.

**Menu bar (left part) — reorganize:**
- **Move Format → Font elsewhere.** The whole `Format` menu currently exists only to hold the
  `Font` submenu (`formatMenu(_:)`: Bigger/Smaller/Default Size + the monospaced-family list). Fold
  it into a better home — either the **View** menu (near Appearance/Theme) or the **Settings**
  window (a "General → Font" pane, which the separate "Settings modal" backlog item already wants) —
  and drop the top-level `Format` item so the bar is shorter.
- **Drop the Find menu.** `findMenu()` (Find… / Find Next / Find Previous / Use Selection for Find /
  Find and Replace…) is never used from the menu — the in-editor find UI covers it. Remove the
  top-level `Find` item (keep the ⌘F etc. key equivalents working via the responder chain / the
  editor's own find, so shortcuts don't regress).
- General intent: a leaner left-hand menu set. Reassess whether every top-level menu earns its slot.

**Title-bar button — Merge All Windows:**
- macOS already provides "Merge All Windows" / "Move Tab to New Window" (window tabbing) and the
  user likes it — surface a one-click **merge icon in the window toolbar** so it doesn't require the
  Window menu. Wire a toolbar item (see `EditorWindowController.setupToolbar(_:)` and its
  `tbItem`/`pinItem`/`peekItem` builders) with a `rectangle.stack`/`square.on.square`-style SF
  Symbol whose action is `#selector(NSWindow.mergeAllWindows(_:)`) (the standard AppKit selector),
  routed through the responder chain so it targets the key window. Optionally validate/hide it when
  only one window is open.

---

## Status-item menu says "TextCore" instead of "CodeDraft"

The menu-bar status-item dropdown shows **"About TextCore"** and **"Quit TextCore"** — `TextCore`
is the SwiftPM *executable product* name leaking into user-facing strings. The main menu bar
already says the right thing ("About CodeDraft" / "Quit CodeDraft").

**Fix (trivial, user-facing only):**
- `CoreNG/Editor/Sources/AppShell/StatusItemController.swift:107` — `"About TextCore"` → `"About CodeDraft"`
- `CoreNG/Editor/Sources/AppShell/StatusItemController.swift:109` — `"Quit TextCore"` → `"Quit CodeDraft"`
  (matches `MainMenuBuilder.swift`, which is already correct.)

**Do NOT touch** the other `TextCore` occurrences — they are internal identifiers, not display
text, and renaming them breaks existing installs:
- `AutosaveStore.swift` — `"TextCore/Autosave"` autosave directory path (renaming orphans users'
  recovered autosaves).
- `AppDelegate.swift` — `"TextCoreAppearance"` UserDefaults key (renaming resets the saved
  light/dark preference).
- `build.sh` / `Makefile` — `EXEC_PRODUCT="TextCore"` is the real SwiftPM product name.

---

## Status-item menu: "Add to Favorites" action + Favorites above History

Two tweaks to the menu-bar (top-bar) status-item dropdown:

1. **Add an "Add to Favorites" item** for the current front document, so a file can be favorited
   straight from the top-bar menu without going through the editor. It should favorite the front
   window's file (disabled/hidden for an unsaved untitled scratch that has no URL yet), and ideally
   toggle to "Remove from Favorites" when the current file is already a favorite.

2. **Favorites must sit above Recent Files (history)** in the menu order.

**Where to wire:**
- `CoreNG/Editor/Sources/AppShell/StatusItemController.swift` — `buildMenu()`. Note: Favorites is
  *already* built before Recent Files here (favorites section, then recents section), so #2 may
  already hold in this menu — verify against the running build; if the perceived order is wrong it
  may be the main menu bar instead (`MainMenuBuilder.swift`), fix there too.
- For #1: add an item near the top (before the Favorites list) that resolves the front window's
  document URL (via the key `EditorWindowController` / its backing URL) and calls the favorites
  store toggle used by `FavoritesFeature` (`FavoritesStore` — same path the ⌘B / favorites command
  uses). Reuse that store so state stays consistent with the inline Favorites list already shown.

---

## Smart Run: route database files to Myd1.app / SQLAgent.app

Database-related files (SQL dumps, SQLite databases, connection/query files) currently have
no dedicated run action — the play button falls through `NGSmartRunner` to
`.openExternally`/`.revealInFinder`, whichever LaunchServices' default handler happens to be.
The user has separate client apps for this — **Myd1.app** and **SQLAgent.app** (MySQL,
SQLite, Postgres clients, "M1") — and wants the play button to open matching files there
directly, not via whatever the system default happens to be.

**Current behaviour:** `.sql`/`.sqlite`/`.db`/etc. files have no `NGScriptCatalog` entry, so
`NGSmartRunner.resolveAction` falls through to the LaunchServices default app (or reveal-in-
Finder if the editor itself is the default handler for that extension).

**Target behaviour:** clicking play on a database-related file opens it in Myd1.app or
SQLAgent.app (whichever is installed / the more specific match — e.g. a `.sql` dump vs. a
live connection file), bypassing LaunchServices' generic default-app resolution.

**Where to wire:**
- `CoreNG/Editor/Sources/Features/Runner/NGSmartRunner.swift` — `NGFileAction` needs a new
  case, e.g. `case openInApp(bundleID: String, url: URL)`, distinct from `.openExternally`
  (which hands off to whatever LaunchServices resolves, not a specific app). Add a check
  before the `.openExternally` fallback: if the extension is database-related, resolve to
  `.openInApp(...)` instead.
- `CoreNG/Editor/Sources/Features/Runner/NGScriptCatalog.swift` — add a
  `isDatabaseExtension(_:)` (or similar) covering `.sql`, `.sqlite`, `.sqlite3`, `.db`,
  `.psql`, `.pgsql`, `.mysql` (extend as needed — confirm the exact set Myd1/SQLAgent handle).
- `RunnerFeature.swift` (wherever `NGFileAction` cases are actually executed, e.g. the
  `.run`/`.openExternally` switch) — add the `.openInApp` case: resolve the app by bundle ID
  via `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)`, falling back to the
  other one (Myd1 ↔ SQLAgent) if the first isn't installed, and to the existing
  `.openExternally`/`.revealInFinder` behavior if neither is present. Confirm the real bundle
  IDs for Myd1.app and SQLAgent.app before wiring (`mdls -name kMDItemCFBundleIdentifier` on
  each `.app`, or `Contents/Info.plist`).
- Consider: should this only apply to files the editor didn't create as a draft (i.e. real
  on-disk `.sql` files), same "resolved, on-disk file" precondition `NGSmartRunner` already
  documents for its other cases?

---

## (Deferred) Viewport-mode text render quality

The `ViewportSurface` (RenderKit's `DocumentRenderView`) uses CoreText for line layout but
has visible rendering artefacts on sub-pixel text at small font sizes (< 12 pt). Once the
Settings modal is in place and users can choose font size, audit sub-pixel anti-aliasing
settings and ensure `wantsLayer = true` + correct `contentsScale` on every layer.
