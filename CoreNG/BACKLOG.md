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

## Grid: reduce color intensity + align rules to text baselines — DONE

`EditorGridFeature.swift:114-127` replaced the old `blended(1/16, .black)` approach with a
luminance-based hairline at `alpha 0.055` (fainter than even the originally-requested `1/32`,
and adapts to light/dark). Rules start at `metrics.topInset + vSpacing` (`:207`) — already
offset by the text inset, not `y=0`. Only the top-of-file comment block (lines 10-18)
describes the old approach and should be refreshed, but the actual behavior is fixed.

**Difficulty (if picked up):** 1/5 — doc-comment cleanup only.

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

**Still open (re-verified 2026-07-04, unchanged):**
- Add an **Editor** pane/tab: soft-wrap toggle, indentation-guides toggle, scroll-past-end toggle.
- Add **tab width** + **line height** controls to the General pane.
- Add a **line-numbers** toggle to the Appearance pane.

**Difficulty:** 3/5 — several new AppStorage-bound controls across a new pane + two existing
panes, and each one needs to actually be read by the editor surfaces, not just cosmetic.

---

## Default monospace font — bundle and load at startup — PREMISE STALE, LOW PRIORITY

Re-verified 2026-07-04: the underlying bug this was filed against doesn't exist — the
default (`EditorFontStore.swift:6,17-23`, family `"SF Mono"`) already resolves to
`NSFont.monospacedSystemFont`, never a proportional font. No bundled `.ttf`/`Resources/Fonts`
folder exists, so the original "bundle JetBrains Mono specifically" plan is still undone —
but now that `FontInstaller.swift` (added 2026-07-04) lets users download more monospace
families on demand from inside the app, bundling one by default is a nice-to-have, not a
correctness fix. Re-prioritize or drop at your call.

**Difficulty (if picked up):** 2/5 — just font files + one `CTFontManagerRegisterFontsForURL`
call, but touches build/bundle-resources config which can be fiddly to verify.

**Original plan (kept for reference):**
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

## App icon — set in title bar and dock — DONE

Re-verified 2026-07-04: `CoreNG/CodeDraft.app/Contents/Resources/CodeDraft.icns` (real icon,
1.1 MB) and `CoreNG/Resources/app-icon.png` both exist; `Info.plist.in:16` sets
`CFBundleIconFile = CodeDraft`. Title bar: `representedURL` is only set when a real file URL
exists (`EditorWindowController.swift:92,115,935,988,1288`) — untitled windows naturally get
no proxy icon, which is correct default AppKit behavior, not a bug.

**Difficulty:** 1/5 — nothing left; at most a quick visual re-check after a fresh build.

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

**Still to wire (only the 3 unwired ops from the table above; re-verified 2026-07-04 — still
unwired, `reportTiming` calls exist only in `ReformatFeature.swift:153`):**
- Paste feature — call `ctx.surfaces.reportTiming?("Pasted N chars", duration)` after a
  paste of > ~500 chars.
- Find/replace-all — call it with the occurrence count in the label after replace-all completes.
- Extraction feature — call it after archive/office extraction finishes.
- (The seam itself, `HostKit/Surfaces.swift`'s `reportTiming`, and its `StatusStripView`
  wiring are done — just add the call site in each of these three features, same as
  `ReformatFeature.swift:153`.)

**Difficulty:** 2/5 — mechanical one-liner per feature, same pattern as Reformat; just 3
separate call sites to locate the right "operation complete" point in each.

---

## Menu-bar reorganization + "Merge All Windows" toolbar button — PARTIALLY DONE

Personal-fit tidying of the main menu bar (`CoreNG/Editor/Sources/AppShell/MainMenuBuilder.swift`,
`MainMenuBuilder.build` builds the top-level order) plus a window-merge affordance in the title bar.

- ✅ **Move Format → Font elsewhere** — done 2026-07-04 (`1fb377f`): no `formatMenu()` exists
  anymore; `Font` is built by `fontMenu(_:)` and lives inside the **View** menu.
- 🔲 **Drop the Find menu** — still open. `main.addItem(findMenu())` (`MainMenuBuilder.swift:10`)
  and `findMenu()` (`:75-81`) both still exist, unchanged.
- 🔲 **Merge All Windows toolbar button** — still open. `grep -rn "mergeAllWindows"` across all
  of `Editor/Sources/` returns zero hits — no toolbar item, no wiring.

**Difficulty:** 3/5 for the two remaining sub-parts combined — dropping `findMenu()` is
trivial (delete a function + its call site, verify ⌘F still routes via the responder chain),
but the toolbar button needs real toolbar-API wiring + enable/hide-when-one-window logic +
multi-window testing.

---

## Status-item menu says "TextCore" instead of "CodeDraft"

The menu-bar status-item dropdown shows **"About TextCore"** and **"Quit TextCore"** — `TextCore`
is the SwiftPM *executable product* name leaking into user-facing strings. The main menu bar
already says the right thing ("About CodeDraft" / "Quit CodeDraft").

**Fix (trivial, user-facing only; re-verified 2026-07-04, still unfixed):**
- `CoreNG/Editor/Sources/AppShell/StatusItemController.swift:107` — `"About TextCore"` → `"About CodeDraft"`
- `CoreNG/Editor/Sources/AppShell/StatusItemController.swift:109` — `"Quit TextCore"` → `"Quit CodeDraft"`
  (matches `MainMenuBuilder.swift`, which is already correct.)

**Difficulty:** 1/5 — literal 2-string replacement, exactly as described above.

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

**Where to wire — re-verified 2026-07-04:**
- ✅ **#2 (ordering) already holds** — `StatusItemController.swift buildMenu()`: Favorites
  section (`:46-61`) is built strictly before Recent Files (`:64-81`). Nothing to do here.
- 🔲 **#1 (Add to Favorites action) still missing** — no such menu item exists anywhere in the
  file. Add an item near the top that resolves the front window's document URL and calls the
  shared `FavoritesStore` toggle (same path the ⌘B command uses), with a dynamic
  "Add"/"Remove from Favorites" label.

**Difficulty:** 2/5 — contained to one file, but needs cross-window state lookup (front
`EditorWindowController`'s backing URL) plus dynamic label/state.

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

**Status:** still fully open (re-verified 2026-07-04) — `NGFileAction` has only `.run`/
`.openExternally`/`.revealInFinder`; `NGScriptCatalog.swift` has zero database entries.

**Difficulty:** 4/5 — new `NGFileAction` case, extension-classification table, bundle-ID
resolution/fallback via `NSWorkspace`, plus confirming real Myd1/SQLAgent bundle IDs and
testing the hand-off; genuinely new cross-cutting behavior, not additive.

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

**Status:** not started, low priority follow-up (re-verified 2026-07-04 — `applyHighlight()`
is still a plain synchronous full-document scan on @MainActor, unchanged).

**Difficulty:** 4/5 — routing an existing rich-tier surface through a different incremental
engine is a real architectural change (attribute-application semantics, cursor/selection
interplay, debounce timing) needing careful before/after perf + correctness testing.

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

**Status:** not started, reported 2026-07-04 (re-verified same day — `loadContent(url:)` still
only does filename/extension/shebang lookup, no content-sniff fallback).

**Difficulty:** 2/5 — the guesser already exists and works (used by paste-to-draft); this is
one more `if lang == nil { lang = DraftLanguageGuesser.guess(content: text) }` at the same
spot the shebang fallback already sits, reusing tested code.

---

## Status island: background overflows its own rounded corners + overlaps the horizontal scrollbar

Two visual bugs in the bottom status "îlot" (`AppShell/StatusStripView.swift`), reported
2026-07-04 with a screenshot:

**1. Square corners bleeding past the rounded silhouette.** The island's border/shadow are
visibly rounded, but its translucent background fill shows square corners poking out past
the rounded edge. Likely cause: `island.layer?.cornerRadius = 13` is set (`StatusStripView.swift:47`)
but `island.layer?.masksToBounds` is never set to `true` — an `NSVisualEffectView`'s own
material/vibrancy content isn't clipped by `cornerRadius` alone without `masksToBounds`
(or an explicit mask), so the backing fill overflows the rounded rect while the border
stroke (drawn separately) correctly follows it.

**2. Island overlaps the horizontal scrollbar on wide/long-line documents.** When a document
is wide enough to show a horizontal scroller (e.g. a long unwrapped SQL/log line), the
scrollbar and the status island's floating overlay occupy the same bottom strip and draw on
top of each other. The island is mounted as a plain overlay subview pinned to
leading/trailing/bottom of `centerContainer` with no bottom inset reserved for a horizontal
scroller (`EditorWindowController.swift`, the `strip` overlay-constraint block added when the
minimap-background gap was fixed, see `ffc6741`) — needs either a bottom margin that grows
when a horizontal scroller is visible, or the scroller inset to stop short of the island.

**Status:** not started, reported 2026-07-04.

**Difficulty:** 2/5 for #1 (single missing `masksToBounds = true`, low risk) — 3/5 for #2
(needs to detect horizontal-scroller visibility live and adjust either the island's bottom
inset or the scroller's frame accordingly, across both the rich and viewport tiers).

---

## (Deferred) Viewport-mode text render quality

The `ViewportSurface` (RenderKit's `DocumentRenderView`) uses CoreText for line layout but
has visible rendering artefacts on sub-pixel text at small font sizes (< 12 pt). Once the
Settings modal is in place and users can choose font size, audit sub-pixel anti-aliasing
settings and ensure `wantsLayer = true` + correct `contentsScale` on every layer.

---

## v1 → v2 parity backlog (2026-07-04) — before deleting the legacy app

Context: goal is to **delete the v1 CotEditor fork** once v2 reaches parity (see repo-root
`V1-RETIREMENT.md`). Owner decisions trimmed the gap to the items below; **none are
showstoppers**. Explicitly dropped: AI chat, deep settings/keybinding-editor/modes. Already
present in v2 (not gaps): folder/project navigator, favorites, drafts, runners, extraction.

### Edit-menu commands to port (LOW–MED priority)
v2's Edit menu is currently Undo/Redo/Cut/Copy/Paste/Select-All only. Port from v1:
- **Commenting** — toggle line comment / block comment (per-language comment tokens).
- **Line ops** — delete / duplicate / move up-down / join / sort / trim trailing whitespace.
- **Indentation** — shift left/right, convert tabs↔spaces, tab-width (2/4/8/custom). *(Owner:
  "could be important… but not that important" — MINOR.)*
- **Surround selection**, **Go to Line…**, **completion**, **snippets**.

### Encoding / line-ending policy (LOW priority — a SIMPLIFICATION, not a port)
Do **not** rebuild v1's Encoding/Line-Ending menus. Instead fix a single policy: **always
UTF-8, always LF** — auto-convert CRLF→LF (and lone CR) on open, always write LF on save.
macOS/Linux mode everywhere; no user-facing control needed.

### Syntax depth (LOW priority — easy, incremental)
Language *recognition* is a one-line table row in `HighlightKit/Language.swift` (baseline
strings/comments/numbers is automatic). Widen the table to cover more file types, then deepen
per-language keyword coloring where it matters (reuse `CLexer`/`GenericLexer`, add keyword
sets, or adopt tree-sitter per PRP 17). **UPDATE (2026-07-04): recognition + keyword coverage
shipped** — 79 languages / 306 extensions + 15 curly-brace keyword sets (`8078056`). Remaining
is only deeper per-language grammars, still incremental. Not a blocker for deleting v1.

---

## Window sizing on open — size + centre to the screen (2026-07-04)

When a file is opened, resize the editor window to a comfortable fraction of the current
screen and centre it, instead of reusing the last frame / default size:
- **Height ≈ 70%** of the visible screen.
- **Width ≈ 60%** of the visible screen.
- **Centred** on that screen.

**Where to wire:** `AppShell/EditorWindowController.swift` — in the window build / file-open
path (around `makeWindow` / where `setFrameAutosaveName` is applied). Use the target
`NSScreen` (`window.screen ?? .main`), take its `visibleFrame` (excludes menu bar + Dock),
set the frame to `0.60 × width` by `0.70 × height`, then `window.center()` (or centre within
`visibleFrame`).

**Notes / decisions:**
- Clamp to the existing `minSize` (320×200) so tiny screens still work.
- Decide scope: apply on **every** open, or only to a **fresh/default-framed** window so a
  user who manually resized isn't overridden. Reconcile with the `EditorWindow` frame-autosave
  restore (they will otherwise fight).

**Difficulty:** 2/5.

---

## Native picture viewing — open images as pictures, not a hex dump; save back in their own format

Opening a picture file today (`.png`, `.jpg`/`.jpeg`, `.gif`, `.bmp`, `.tiff`/`.tif`, `.webp`,
`.heic`, …) does NOT render the image at all: `ProfileKit/DocumentProfile.sniff` maps
`isBinary == true` straight to `ContentKind.binary` (`DocumentProfile.swift:44`), and
`ProfileKit/Policy.swift:17-25`'s `p.isBinary` branch routes every binary file — pictures
included — to the generic **hex view** tier. So a picture opens as a raw byte dump instead of
a picture. There's already a proper image classifier
(`Features/Extraction/NGBinaryKind.swift:93-100,136-138` — magic-byte + extension detection
for PNG/JPEG/GIF/WEBP/BMP/TIFF, `.image` case), but it's only wired into the
archive/office-extraction interceptor path (`NGArchiveExtractor`/`OpenRouter`), not into the
main file-open policy/surface routing.

**Target behaviour:**
1. **Detect** a picture file the same way `NGBinaryKind`'s classifier already does (magic
   bytes preferred over extension, extension as fallback) — reuse that classifier rather than
   writing a second one.
2. **Render it as a picture**, not hex: a new `EditingSurface` conformer (e.g. `ImageSurface`)
   backed by a plain `NSImageView`/`NSImage(contentsOf:)`, mounted the same way `LargeTextSurface`
   plugs into the existing tier system, with a distinct `Policy`/`viewMode` (e.g. `.image`)
   instead of `.hex`.
3. **Preserve the picture's own encoding on save** — this tier should be read-view-only (no
   text edits possible on an image), so "save" for a picture is really just "don't corrupt the
   original bytes": confirm the existing `saveSnapshot()`/write-back path for a non-text
   surface writes the untouched original byte buffer straight through (mirrors how
   `LargeTextSurface.saveSnapshot()` already hands back the raw `DocumentBuffer` untouched for
   its read-only tier) — i.e. no text-encoding/line-ending normalization ever touches picture
   bytes, so a PNG stays byte-identical PNG, a JPEG stays byte-identical JPEG, etc.
4. **Handle all the common extensions** the existing classifier already recognizes (PNG, JPEG,
   GIF, WEBP, BMP, TIFF) plus HEIC (Apple's native format, common on this Mac) — `NSImage`
   natively decodes all of these via ImageIO, so no new decoding work needed, just wiring.

**Where to wire:**
- `ProfileKit/DocumentProfile.swift` — `sniff(...)` needs an image-aware `ContentKind` (or a
  new flag alongside `isBinary`) instead of collapsing every binary file into one bucket.
- `ProfileKit/Policy.swift` — a new branch before/instead of the generic `isBinary` hex-view
  branch, for `p.isImage` (or similar), returning a policy with `viewMode: .image`.
- `AppShell/SurfaceRouter.swift` + a new `AppShell/ImageSurface.swift` (mirrors
  `LargeTextSurface.swift`'s shape: read-only `EditingSurface`, `saveSnapshot()` returns the
  buffer untouched, no `setSyntax`/highlighting).
- `EditorWindowController.swift` — `loadContent(url:)`'s surface-building switch needs an
  `.image` case alongside `.rich`/`.hugeText`/viewport.

**Status:** not started, reported 2026-07-04.

**Difficulty:** 3/5 — no new image-decoding work (ImageIO/NSImage already handles every listed
format), but it's a genuinely new tier end-to-end: profile/policy classification, a new
surface type, window-controller wiring, and confirming the save path is truly a byte-exact
passthrough for every format.
