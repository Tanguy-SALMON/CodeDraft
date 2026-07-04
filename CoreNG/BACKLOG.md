# CoreNG Backlog

> CoreNG is the clean-room editor core (`CoreNG/Editor/`, SwiftPM). This backlog tracks
> issues and features specific to the CoreNG app shell and feature layer.
> Legacy-app backlog lives at `../BACKLOG.md`.

---

## Session request log (2026-07-03) — everything asked, with status

A full accounting of every request from the 2026-07-03 session, so nothing gets lost. ✅ =
done and verified (build + tests + live check); 🔲 = filed below as an open backlog item;
❌ = attempted then reverted (see note). Commit hashes are on `main`.

| # | Request | Status | Note |
|---|---------|--------|------|
| 1 | Menu-bar status icon disappears between launches | ✅ Done | `statusItem.autosaveName` pins its slot (`5db2c5a`) |
| 2 | Viewport text unreadable — dark text on dark background | ✅ Done | Luminance-based high-contrast text; later hardened against nil-background themes and made a pure clip-origin mapping (`1413b55`, `ddc3c58`) |
| 3 | Selection highlight nearly invisible against theme bg | ✅ Done | Theme-derived `selectionColor`, darkens bright accents so text stays legible (`30850ed`) |
| 4 | My builds were slow/buggy vs. the reliable `make install` script | ✅ Fixed (process) | Stopped parallel `swift build`/`swift test` invocations; always check `ps`/load before starting one — see `[[coreng-build-lock-contention]]` memory |
| 5 | Backlog: route database files to Myd1.app / SQLAgent.app on Run | 🔲 Backlog | See "Smart Run: route database files…" below |
| 6 | Backlog: menu-bar reorg (Format→Font elsewhere, drop unused Find menu) + Merge-All-Windows toolbar button | 🔲 Backlog | See "Menu-bar reorganization…" below |
| 7 | Backlog: status-item menu says "TextCore" not "CodeDraft" | 🔲 Backlog | See "Status-item menu says…" below — trivial 2-line fix, not yet applied |
| 8 | Backlog: status-item "Add to Favorites" + Favorites above History | 🔲 Backlog | See "Status-item menu: Add to Favorites…" below |
| 9 | Explain `Policy.swift` lines 44–47 (fast-vs-rich size gate) | ✅ Answered | No code change requested |
| 10 | Raise the fast/rich size gate to 500MB so a 221MB SQL dump opens "fully decorated" | ❌ Reverted | Broke silently: rich tier does an unbounded full-file read into one Swift `String`. A 221MB file loaded that way faulted with no error and no window ever appeared. Reverted to 50MB; documented the invariant at the `.sqlDump` call site so it isn't loosened again without also fixing the rich-tier open path (`d469ffb`) |
| 11 | Investigate + fix huge-file viewport rendering trouble ("component looks buggy"); recode/optimize the renderer | ✅ Done | Rewrote viewport geometry as a pure function of the live clip origin (no stored anchor) — text/gutter/selection/caret/decorations/IME all read one mapping, so a frame can never mix anchors (`ddc3c58`) |
| 12 | Selection colorization unreadable again + left/right scroll misalignment, lines cut mid-glyph | ✅ Done | Root cause was AppKit's responsive-scrolling overdraw pre-rendering tiles at a stale clip origin, plus a `queue: .main` notification that deferred a runloop late; disabled overdraw + `queue: nil` for a same-transaction repaint (`46d6763`) |
| 13 | Explain where file size decides which editor component is used | ✅ Answered | `ProfileKit/Policy.swift:16` `resolvePolicy`, `AppShell/SurfaceRouter.swift`, wired in `EditorWindowController.swift:145-181` |
| 14 | Add version number to the status bar | ✅ Done | Reads `CFBundleShortVersionString`/`CFBundleVersion` live from the bundle (`ab02cef`) |
| 15 | Center the status island | ✅ Done | Was leading-edge pinned; now `centerXAnchor` with a leading floor (`025fc93`) |
| 16 | On resize, keep version visible longer / hide "character information" (encoding, line-ending) first; Runner/Themes chips aren't useful | ✅ Done | Reordered hide-priority; removed the two chips entirely — both had no `action` closure, so they were permanently unclickable dead labels (`a19e8e7`) |
| 17 | Dropping a file on an empty window should load into that window, not open a new one | ✅ Done | The drop handler already avoided pasting the path but unconditionally called `coordinator.open(url:)`, which always makes a new window; now reuses the current window via the existing navigator in-place-load path when it's empty and unedited (`f578a4f`) |
| 18 | Is there a minimum window width? | ✅ Answered | `680 × 460`, hard `NSWindow.minSize` (`EditorWindowController.swift:122`) |
| 19 | Status bar shows Ln/Col — don't care, want character count + "real" word count | ✅ Done | Character + whitespace-delimited word count, live-updated; shows "— chars, — words" for the huge-file viewport tier (never reads a multi-GB buffer whole) (`0cd4e06`) |
| 20 | Hide the status island so I can test resizing without it | ✅ Done (temporary, reverted after) | No net change — user found no difference, moved on |
| 21 | Add per-operation timing (open/save/etc.) to the status bar — "I already asked" | ✅ Already done | Pre-existing (`showTiming`, wired for Open/Save + a generic feature seam); was just hidden by #20, re-shown (`2134f1a`) |
| 22 | Remove "UTF-8" from the status bar | ✅ Done | Encoding label removed entirely, not just hidden (`da0daba`) |

---

## Drop-to-open in empty window — ✅ DONE (`f578a4f`, 2026-07-03)

When the user drags a file onto an **empty CoreNG window** (no text, no file loaded), the
window now opens that file in place instead of spawning a new window.

**What shipped, vs. the original plan below:** the drag-interception mechanism
(`DropOpenTextView` / `onOpenFileURLs`) already existed and already avoided pasting the
dropped path as text — the actual bug was that the handler unconditionally called
`coordinator.open(url:)`, and `OpenCoordinator.open` has no notion of "which window was this
dropped on," so it always built a new `EditorWindowController`. Fixed by routing the first
dropped URL through `openFromNavigator` (the same in-place-load path used when switching
files from the sidebar — office/archive/binary interceptors still apply) when the target
window has no file yet and no unsaved edits. Extra files, or drops on a non-empty window,
still open as new windows so a drop can never clobber unsaved work.

<details>
<summary>Original backlog text (for reference)</summary>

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

</details>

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

## Settings modal (macOS-standard preferences window) — PARTIALLY DONE

`SettingsWindowController.swift` (AppShell) ships a standard macOS Settings window (⌘,),
wired via `AppDelegate.swift`, hosting a tabbed SwiftUI `TabView`. Three of the four
planned panes exist; one is still missing.

| Pane | Planned | Actual |
|------|---------|--------|
| **General** | Font family + size, tab width, line height | ✅ Font family + size (`GeneralPane`, `EditorFontStore`) — ❌ tab width, line height not exposed |
| **Appearance** | Theme picker, minimap on/off, grid on/off, line numbers | ✅ Appearance mode (System/Light/Dark), minimap toggle, grid toggle, plus bonus Navigator (hidden files, icon style) — ❌ no line-numbers toggle |
| **Runner** | Terminal choice (Terminal / iTerm / Ghostty / Automatic) | ✅ Done (`RunnerPane` → `RunnerSettings.shared.terminalChoice`) |
| **Editor** | Soft-wrap, indentation guides, scroll past end | ❌ Missing — no Editor pane/tab exists at all |

**Still open:**
- Add an **Editor** pane/tab: soft-wrap toggle, indentation-guides toggle, scroll-past-end toggle.
- Add **tab width** + **line height** controls to the General pane.
- Add a **line-numbers** toggle to the Appearance pane.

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

## Per-window timing metrics in the status bar — PARTIALLY DONE

**Original problem is fixed:** each window already tracks its own stopwatch
(`EditorWindowController.openStart`) and shows real per-document Open/Save timings, not an
app-level clock — confirmed live 2026-07-03 ("Opened in 80 ms" on the actual window that was
opened, not a shared/stale value).

**Still open — not every operation reports:**

| Metric | Trigger | Display | Status |
|--------|---------|---------|--------|
| **Open** | file loaded and first render complete | `Opened in 0.34 s` | ✅ Done (`EditorWindowController.swift:629`) |
| **Save** | `⌘S` write-to-disk completes | `Saved in 12 ms` | ✅ Done (`EditorWindowController.swift:859`) |
| **Reformat** | reformat command finishes | `Reformatted in 0.8 s` | ✅ Done (`ReformatFeature.swift:153`, via the `ctx.surfaces.reportTiming` seam) |
| **Paste / large insert** | paste of > ~500 chars | `Pasted 2 400 chars in 4 ms` | 🔲 Not wired |
| **Find / replace-all** | replace-all completes | `Replaced 47 occurrences in 6 ms` | 🔲 Not wired |
| **Extraction** | archive or office extraction done | `Extracted in 1.2 s` | 🔲 Not wired |

The `reportTiming` seam (`ctx.surfaces.reportTiming?(label, duration)`) already exists and is
proven working (Reformat uses it) — the remaining rows are just a matter of each feature
calling it at the end of its operation, same one-liner as Reformat's.

**Display rules — all done except the popover:**
- ✅ Only the most recent metric is shown; it fades out after **4 s** (`StatusStripView.showTiming`).
- ✅ Metrics that take < 5 ms are suppressed (noise) — `guard ms >= 5`.
- ✅ All measurements use `CFAbsoluteTimeGetCurrent` (wall-clock, not CPU time).
- 🔲 **Not built:** tapping the metric area to open a **Timing log** popover listing the last
  ~20 ops for the current document (op name, duration, timestamp). Would need a small ring
  buffer of recent `(label, duration, Date)` per window plus a popover view.

**Still to wire (only the 3 unwired ops from the table above):**
- Paste feature — call `ctx.surfaces.reportTiming?("Pasted N chars", duration)` after a
  paste of > ~500 chars.
- Find/replace-all — call it with the occurrence count in the label after replace-all completes.
- Extraction feature — call it after archive/office extraction finishes.
- (The seam itself, `HostKit/Surfaces.swift`'s `reportTiming`, and its `StatusStripView`
  wiring are done — just add the call site in each of these three features, same as
  `ReformatFeature.swift:153`.)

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

## Move CodeEditorView syntax highlighting off the main thread

`CodeEditorView.swift`'s `applyHighlight()` (Sources/AppShell/CodeEditorView.swift) does 
full-document synchronous tokenization + NSTextStorage attribute application on @MainActor 
on every text change (120ms debounced), re-scanning the whole file every time even though 
an existing background `HighlightController`/`HighlightEngine` actor already supports 
incremental, visible-range-only highlighting (used elsewhere). This was fine after a 
2026-07 fix made the byte→UTF16 conversion O(n) instead of O(n²), but a large single-file 
bundle (e.g. 2–5 MB minified JS) could still cause a main-thread hitch on every edit. 
Recommend routing this rich-tier surface through the existing incremental engine instead.

**Status:** not started, low priority follow-up.

---

## Minimap background doesn't extend to window bottom

The minimap's background view stops short of the bottom of the editor window, leaving an
empty gap roughly equal to the height of the status island (the bottom "îlot" bar /
StatusStripView). The main editor content area extends full-height behind the status island
(the island floats on top), but the minimap's background does not — it should also extend
all the way to the bottom of the window, matching the editor's full-height background, with
the status island floating on top of it the same way it floats on top of the editor.

**Likely area to look:** wherever the minimap view's frame/height is computed relative to
its containing scroll view or window (Features/Minimap in CoreNG/Editor/Sources/Features/Minimap/ —
check MinimapView or its NSView container's frame/autoresizing setup vs. how the main editor's
background view is sized).

**Status:** done, fixed 2026-07-04 (`ffc6741`) — `strip` pulled out of the vertical
`NSStackView` into a plain overlay subview pinned to leading/trailing/bottom only.

---

## Detect HTML/JS/CSS content and highlight with the right syntax

When a file's content is clearly HTML, JavaScript, or CSS but the extension doesn't say so
(no extension, wrong/generic extension, a draft, a paste, a temp file, etc.), the editor
should sniff the content and apply the matching language's syntax colorization instead of
falling back to plain/no highlighting.

**Likely area:** `Language.forFileName`/`forExtension`/`forShebang` in
`HighlightKit/Language.swift` only match by filename/extension/shebang today — no content
sniff fallback. `Features/PasteToDraft/DraftLanguageGuesser.swift` already has a working
content-based guesser (HTML/JS/TS/CSS among ~17 languages) but it's only wired into the
paste-to-draft capture path, not into the general file-open path
(`EditorWindowController.loadContent(url:)`, `Sources/AppShell/EditorWindowController.swift`).
Likely fix: when extension/shebang lookup returns nil, fall back to
`DraftLanguageGuesser.guess(content:)` on the loaded text before building the rich surface.

**Status:** not started, reported 2026-07-04.

---

## (Deferred) Viewport-mode text render quality

The `ViewportSurface` (RenderKit's `DocumentRenderView`) uses CoreText for line layout but
has visible rendering artefacts on sub-pixel text at small font sizes (< 12 pt). Once the
Settings modal is in place and users can choose font size, audit sub-pixel anti-aliasing
settings and ensure `wantsLayer = true` + correct `contentsScale` on every layer.
