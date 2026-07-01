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

## (Deferred) Viewport-mode text render quality

The `ViewportSurface` (RenderKit's `DocumentRenderView`) uses CoreText for line layout but
has visible rendering artefacts on sub-pixel text at small font sizes (< 12 pt). Once the
Settings modal is in place and users can choose font size, audit sub-pixel anti-aliasing
settings and ensure `wantsLayer = true` + correct `contentsScale` on every layer.
