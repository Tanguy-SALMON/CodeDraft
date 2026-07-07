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

**Status: DONE (2026-07-04).**
- ✅ **#2 (ordering)** — `StatusItemController.swift buildMenu()`: Favorites section is built
  strictly before Recent Files. Already held, no change needed.
- ✅ **#1 (Add to Favorites action)** — added a toggle item at the top of the Favorites block,
  resolving `NSApp.keyWindow?.representedURL` and calling `FavoritesStore.shared.toggle(url:)`
  (same store/path the main-menu ⌘B command uses), with a dynamic "Add"/"Remove from
  Favorites" label and disabled when the front window has no URL (untitled scratch).

**Difficulty:** 2/5 — contained to one file, cross-window state lookup + dynamic label/state,
same pattern already proven in `AppDelegate.rebuildFavoritesMenu`.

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

## Status island: background overflows its own rounded corners + overlaps the horizontal scrollbar — DONE (2026-07-04)

**1. Corners** — `StatusStripView.swift:47` (`island.layer?.cornerRadius = 13`) now also sets
`island.layer?.masksToBounds = true` right after it, clipping the `NSVisualEffectView`'s own
material/vibrancy fill to the rounded rect (previously only the separately-drawn border
stroke followed the rounded corners).

**2. Scrollbar overlap** — rather than detecting live scroller visibility and growing the
island's bottom inset (the originally-diagnosed approach), used `NSScrollView.scrollerInsets`
instead: it shifts *only where the scroller indicator itself is drawn*, not the content's
scrollable range, so it needed no live state at all. Applied a 40pt bottom
`scrollerInsets` to both scroll views that can show a horizontal scroller and sit behind the
island: `RenderKit/RenderHost.swift` (`DocumentRenderView`'s scroll view — the viewport/scan
tier used for long unwrapped lines) and `AppShell/ImageSurface.swift` (panning a
larger-than-viewport picture). The rich tier's own scroll view (`CodeEditorView.swift`) never
shows a horizontal scroller (`hasHorizontalScroller = false`, since it always soft-wraps), so
it didn't need the same treatment.

**Tested live:** opened a 300 000-char single-line file (forces the viewport tier) — no
crash, scroller draws clear of the island.

**Known duplication, accepted:** the 40pt footprint constant is duplicated in both files
(`RenderKit` can't import `AppShell` to reference `StatusStripView`'s real height) —
documented in a comment at each site; keep both in sync if the island is resized.

---

## Editor pane shifts horizontally on minimap click (gutter width flicker) — DONE (2026-07-04)

Reported: clicking the minimap made the text view translate a few tens of pixels to the
left (text could overflow the left edge); clicking back into the text view shifted it back
right.

**Root cause** (`AppShell/CodeEditorView.swift`'s `LineNumberRulerView.drawHashMarksAndLabels`):
the gutter width (`ruleThickness`) was recomputed from `lineNumber` — the line-fragment
number reached by the end of the *currently visible* glyph range — not from the document's
total line count. A minimap click jumps the scroll position by a large, arbitrary amount, so
it very often lands on a visible-line range with a different digit count than before (e.g.
scrolled near line "8" → jumps near line "1,530"). Every such jump changed `ruleThickness` by
`8.5pt` per extra/fewer digit, and because the text view's container width tracks the view
(`widthTracksTextView = true`), that gutter-width change directly translated the whole text
container's width/origin — i.e. the reported horizontal shift. Returning focus to the text
view "fixed" it because `textViewDidChangeSelection` re-invalidates the ruler against the
*caret's* line, which is usually back near the original digit count.

**Fix:** decoupled the gutter width from scroll position. `LineNumberRulerView` now caches
`documentLineCount` (the whole document's line count, computed once via
`enumerateSubstrings(options: .byLines)`) and sizes the gutter from that instead of the
visible-range's last line number. The cache is invalidated only on real text-content changes
(`invalidateLineCount()`, wired into `textDidChange`, the `string` setter's programmatic load,
and `applyProgrammaticFullText` for Reformat/Replace-All) — NOT on every
scroll/selection-change, so scrolling (via minimap or otherwise) can no longer change the
gutter width mid-session unless the document's actual line count crosses a digit boundary.

**Tested live:** opened a 3,000-line file (rich tier) — no crash, stable process. GUI clicking
itself wasn't automated per the standing no-GUI-automation policy; verified via direct code
reading of the fix's causal chain instead.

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

## Window sizing on open — size + centre to the screen — DONE (fixed for real 2026-07-04)

Initial check found `EditorWindowController.swift:98-106` already sizing every new window to
60% width × 70% height, centred — but the user then reported the window briefly flashed the
correct size and then snapped back to a narrow window right after opening.

**Root cause:** `buildUI()`'s first-build branch assigns `w.contentViewController = split` —
a window's FIRST `contentViewController` assignment makes AppKit resize the window to that
view controller's fitting size, silently undoing the 60/70 sizing applied moments earlier at
window creation.

**Fix:** extracted the sizing logic into `EditorWindowController.sizeAndCenter(_:)` and
re-applied it immediately after the `contentViewController` assignment, not just once at
window creation.

**Difficulty:** 2/5 — the actual fix, once root-caused via reading AppKit's documented
content-view-controller-assignment resize behavior.

---

## Native picture viewing — open images as pictures, not a hex dump; save back in their own format — DONE (2026-07-04)

Images now render as pictures instead of a hex dump, and save back byte-identical.

**What shipped:**
- `ProfileKit/DocumentProfile.swift` — new `ContentKind.image` case; `sniff(...)` checks a
  small `imageExts` set + `sniffImageMagic(_:)` (magic-byte probe) **before** the `isBinary`
  gate, independent of it — a small/short image can dodge whatever heuristic `BinaryProbe`
  uses to flag "binary," so detection can't depend on that flag. (Duplicates
  `Features/Extraction/NGBinaryKind.swift`'s classifier rather than sharing it — ProfileKit
  sits below Features in `Package.swift`'s dependency graph so it can't import it; documented
  in a comment at the call site.)
- `ProfileKit/Policy.swift` / `EditorEngine.swift` — new `ViewMode.image`; `resolvePolicy`
  returns it for `p.kind == .image`, checked before the generic `isBinary` hex-view branch.
- `AppShell/EditingSurface.swift` — new `SurfaceKind.image`; new `SaveSource.rawBytes(Data)`
  case for byte-exact save passthrough (see below).
- `AppShell/SurfaceRouter.swift` — routes `viewMode == .image` to `.image` before the
  tier-based switch.
- `AppShell/ImageSurface.swift` (new) — read-only `EditingSurface`: `NSImageView` as the
  `NSScrollView` documentView (scrolls when the image is larger than the viewport, no
  intermediate centering container). `setSyntax`/`setCaretColor` are no-ops beyond applying
  the theme background; `performFind`/`undo`/`redo` are no-ops.
- `EditorWindowController.swift`'s `loadContent(url:)` — new `surfKind == .image` branch:
  decodes `NSImage(data:)` off the main actor (`Task.detached`) since ImageIO decode of a large
  photo can take real time, then builds `ImageSurface`.
- **Byte-exact save, the tricky part:** `FileKit/FileService.open()` always runs binary
  content through a decode → LF-normalize → temp-file pipeline to build the `DocumentBuffer`
  (lossy for non-UTF8 bytes) — confirmed by testing a real PNG, which decoded as "36 chars" of
  garbage text before this fix. Reading image bytes through `r.buffer` would corrupt them, so
  `ImageSurface` instead carries `OpenResult.originalData` (FileKit's untouched mmap'd bytes)
  and `saveSnapshot()` returns `.rawBytes(originalBytes)`, written straight to disk on save —
  never re-decoded, re-encoded, or LF-normalized.

**Tested live:** real PNG (512×512) and JPEG derived from it both open as pictures (confirmed
via `EDITOR_OPEN_TRACE=1`, no crash); a malformed synthetic PNG correctly reports "decode
failed" rather than crashing.

**Known follow-up, not done:** no explicit size guard before decode — a very large image
(tens/hundreds of MB) still does a full ImageIO decode (off-main, so it won't block the UI,
but no thumbnail/deferred-decode path exists yet). Low priority; flagged during review, not
blocking for typical photo sizes.

---

## Find/search returns zero results in extracted document types (xlsx, csv)

Reported 2026-07-04: searching an already-open `.xlsx` (e.g. for a column header like
`gc_sizeName` in `sku_completeness_scorecard.xlsx`) or a `.csv` (e.g. for a raw row value like
`1096936001004,8` in `TEST.csv`) via the Find bar returns no matches at all, even though the
text is visibly present in the document.

**Not yet investigated** — filed as reported, not root-caused. Note this overlaps with two
things already in flight, worth checking first before assuming a new bug:
- The Find/Replace feature (P11, `Features/Find/FindFeature.swift`) is under active
  concurrent development on `feat/11-find-replace` as of 2026-07-04 — this may already be a
  known gap or mid-refactor, not a regression.
- `.xlsx`/`.csv` both go through PRP-15's office/extraction interceptor path
  (`Features/Extraction/`) before the editor ever sees them — worth confirming Find searches
  the *extracted, displayed* text buffer and not a stale/raw/binary buffer, and that CSV's
  column-view capability (`Capability.columnView`, `ProfileKit/Policy.swift`) doesn't
  reformat/tokenize the searchable text differently from what's drawn on screen.

**User quote:** "I like the actual design of the search box. However, I search something like
gc_sizeName in the file sku_completeness_scorecard.xlsx or 1096936001004,8 in TEST.csv — no
result aligned at all."

**Difficulty:** unscored — needs root-cause investigation first.

---

## MCP server — let an LLM (Claude Code, etc.) drive CodeDraft directly via MCP

Requested 2026-07-04: expose an MCP (Model Context Protocol) server from inside the app so an
external LLM agent can call editor capabilities directly — file manipulation and other
in-app features — as MCP tools, instead of an agent having to shell out to the filesystem or
CLI and reimplement what the app already knows how to do (draft archive, smart search,
runners, etc.).

**Possible shape (not designed yet):**
- An in-process MCP server (stdio or local socket transport) that AppShell starts alongside
  the app, exposing a small tool surface: read/write a draft or open document, run the
  existing Draft Smart Search (PRP 26/27) as a `search` tool, list favorites/recents, trigger
  Smart Run (PRP 23) on a file, etc. — i.e. wrap capabilities the app already has, not
  reimplement them.
- Natural home: alongside the existing AI Chat panel (PRP 20, `ClaudeService.swift`) — that
  feature already spawns and talks to a `claude` CLI subprocess, so the pattern of "AppShell
  hosts a process boundary to an LLM tool" already exists here, just in the other direction
  (this would be the app exposing tools *to* an external LLM/Claude Code session rather than
  hosting a chat client).
- Needs a decision on transport (local-only stdio subprocess vs. a socket another process can
  attach to), auth/scope (should an external agent be able to touch every open document, or
  only drafts?), and how it starts/stops (always-on background service vs. only while the app
  is running vs. a user-facing toggle).

**Status:** not started, feature request only — no design done yet.

**Difficulty:** unscored — this is a new subsystem (protocol server, tool schema design,
process/transport lifecycle), not a contained fix; needs its own design pass before scoring.

---

## Duplicate-line shortcut

Requested 2026-07-04: a keyboard shortcut to duplicate the current line (or, with a selection,
the selected lines) — e.g. ⇧⌘D or ⌘⌥↓ (VS Code convention), inserting a copy directly below
without needing to select-copy-paste manually.

**Overlaps with existing backlog:** this is one line item out of the bundled "Line ops" entry
already listed under [v1 → v2 parity backlog](#edit-menu-commands-to-port-lowmed-priority)
("delete / duplicate / move up-down / join / sort / trim trailing whitespace"). Filed here as
its own entry since it's the single most commonly reached-for line op, worth doing standalone
rather than waiting on the whole bundle.

**Where to wire:** `AppShell/CodeEditorView.swift`'s `DropOpenTextView` — same place ⌘D
(multi-caret add-next-occurrence) and Esc (collapse) were just added, so this is a natural
neighbor. Needs a distinct shortcut from plain ⌘D (already taken by multi-caret "add next
occurrence" — do not collide; VS Code's own ⇧⌘D / ⌘⌥↓ convention avoids this since plain ⌘D
there means something else too).

**Status:** not started.

**Difficulty:** 1/5 — read the current line's (or selection's multi-line) full range via
`NSString.lineRange(for:)`, insert a copy of that text + newline directly after it, move the
caret/selection to the new copy, one `shouldChangeText`/`didChangeText` pair so it's one undo.

---

## Remove the startup "Recover unsaved changes?" modal

Requested 2026-07-04: on launch, a modal alert sometimes asks to recover unsaved documents
from a previous session. Every opened file is already tracked in history/recents, so this
modal is redundant — remove it and the code behind it.

**Exact code to remove:**
- `AppShell/AppDelegate.swift:93` — the `checkAutosaveRecovery()` call site in `applicationDidFinishLaunching` (or equivalent init path).
- `AppShell/AppDelegate.swift:555-563` — `checkAutosaveRecovery()`: scans `AutosaveStore.directory` for stale `.autosave` files.
- `AppShell/AppDelegate.swift:565-576` — `offerRecovery(_:)`: builds and runs the `NSAlert` ("Recover unsaved changes?" / "Recover" / "Discard"), opening or deleting the stale files depending on the button pressed.

**Care needed before deleting outright:** confirm nothing else still writes/relies on
`AutosaveStore`'s `.autosave` files once this modal's read/cleanup path is gone — if the
autosave-writing side (separate from this recovery-modal code) is still active elsewhere,
stale `.autosave` files would just silently accumulate in `AutosaveStore.directory` forever
with nothing to ever clear them. Worth checking whether the underlying autosave-write
mechanism should also be reconsidered, or just left as an unread safety net.

**Status:** not started.

**Difficulty:** 1/5 for the modal removal itself (delete ~20 lines + the call site); re-check
the autosave-write side before calling it fully done, per the note above.

---

## Open a file or folder from the command line

Requested 2026-07-04: allow launching/opening CodeDraft straight from Terminal with a path
argument — e.g. `codedraft .` to open a folder as a project, or `codedraft file.txt` to open a
file — the same convenience VS Code's `code` / Sublime's `subl` CLI shims give.

**Current state:** the app already handles being handed a URL by the OS — Finder
double-click/"Open With", dock drops, and `open -a CodeDraft.app <path>` all route through
`AppDelegate.application(_:open:)` / `application(_:openFile:)` / `application(_:openFiles:)`
(`AppShell/AppDelegate.swift:69-82`), which forward to `openCoordinator.open(url:)` — folders
already open as a project via the existing navigator path, not just files. What's **missing**
is a plain `codedraft <path>` command actually resolving to something on `$PATH` — a `.app`
bundle isn't itself invokable that way from a shell.

**Likely shape:** a small CLI shim (shell script or a tiny Swift executable) installed to
somewhere on `$PATH` (e.g. `/usr/local/bin/codedraft` or `~/.local/bin/codedraft`, matching the
project's stated dislike of assuming Homebrew paths) that resolves the running/installed
`CodeDraft.app` and calls `open -a CodeDraft.app -- "$@"` (or `--new` when no window is running
and a fresh one is wanted), forwarding folders/files exactly like the existing `open:urls:`
path already handles them. Install step would need to be added to `make install`/`DEPLOY.md` so
the shim lands whenever the app itself is installed.

**Status:** not started, feature request only.

**Difficulty:** 2/5 — the app-side URL handling already works end-to-end; the only new work is
the CLI shim itself + wiring its install into the existing `make install`/notarize flow.

---

## Command Palette: commands aren't grouped/organized (shortcut display — DONE 2026-07-04)

Requested 2026-07-04, from: "please in the command palette, I need to see the great feature we
have with cmd + k. Now i dont see it? Do you understand why?"

**Part 1 (shortcut display) — DONE.** `HostKit/Command.swift` gained `KeyShortcut.displayString`
(menu-bar-glyph string, e.g. "⇧⌘M", fixed ⌃⌥⇧⌘ order); threaded through
`PaletteCommand`/`PaletteItem` and rendered as a trailing capsule badge on every command row in
`PaletteView.swift`. Every palette entry with a bound shortcut now shows it.

**Root cause (confirmed):** the ⌘K feature (`drafts.search` — "Search Drafts…", a Spotlight-style
archive search with live syntax-highlighted preview, `Features/DraftSearch/DraftSearchFeature.swift`)
is still there and still works — but the Command Palette **never shows a keyboard shortcut next
to any entry, for any command**, not just this one:
- `AppShell/Palette/PaletteCommand.swift` — the `init(_ cmd: HostKit.Command)` conversion drops
  `cmd.shortcut` entirely; the `PaletteCommand` struct has no shortcut field at all.
- `AppShell/Palette/PaletteView.swift` — zero code renders a shortcut hint anywhere in a row.

So "Search Drafts…" genuinely is in the palette list by title (`registry.all()` feeds it in,
confirmed in `PaletteModel.swift:81`) and ⌘K still opens it directly — there's just nothing in
the palette telling you it exists at ⌘K when scanning the list, which reads as "the feature is
gone" even though it isn't.

**Part 2 (grouping) — still open.** Currently `registry.all()` feeds the palette as one flat,
ungrouped list regardless of the command's feature area (e.g. Markdown Read Mode's two commands
aren't visually clustered with each other or separated from unrelated commands). Worth
introducing a lightweight category/section (a `group`/`section` field on `HostKit.Command`,
defaulting to something sensible) so related commands cluster instead of relying purely on
fuzzy search to find them.

**Status:** shortcut display done; grouping not started.

**Difficulty:** 3/5 for grouping — touches the palette's fuzzy-match/sort pipeline (need to sort
within-group before by score, or show a section header), not just the row view.

---

## Full v1→v2 parity audit (2026-07-04, second pass) — new gaps

5 parallel agents re-audited every v1 source directory + all 3 legacy packages against v2,
cross-checking existing docs first. Full write-up with file:line citations lives in
`V1-RETIREMENT.md`'s "Full parity audit (2026-07-04, second pass)" section — this entry is the
actionable index into that write-up, grouped by theme instead of repeating every citation here.

- ✅ **Sleep/power-off draft-flush hooks — DONE (2026-07-05).** `AppDelegate.flushDirtyDraftsNow()`
  fires on `NSWorkspace.willSleepNotification`/`willPowerOffNotification`, reusing the existing
  `.autosaveTick` flush path via `openCoordinator.dirtyControllers` — ~15 lines, no new plumbing.
- 🟠 **Project file-tree manipulation** (new file/folder, rename, move, copy, duplicate, trash)
  — biggest single gap found. Difficulty 4/5 — real file-tree feature, `NSFileCoordinator`
  wrapping, collision-safe naming, needs its own PRP rather than a one-line fix.
- 🟠 Editing-behavior gaps: matching-bracket/quote flash-highlight, double-click
  select-enclosing, clickable URL/link auto-detection (all ✅ shipped), Pattern Sort dialog
  depth (regex/CSV column key, descending) — still open, difficulty 2/5.
- 🟠 File/document-management gaps: per-window back/forward history + file lock (✅ shipped
  2026-07-05), Versions browser (scoped out — needs NSDocument architecture), QuickLook preview
  (dropped), per-open encoding/read-only override, title-bar rename (dropped), Finder metadata
  (perms/tags/owner/xattr).
- 🟡 Smaller: drag-drop file→template text insertion, `OptionalMenu` (Option-held alternate
  menu items). See also the dedicated "Share/copy-path/reveal-in-Finder" entry below.
- ⚪ Cosmetic, likely fine to drop with v1: quit-completely/system-quit detection,
  version-migration tracking, self-relaunch, issue-report template, license/acknowledgments
  viewer, portable settings export/import, generic Transferable share export, AppKit
  stepper/popup control styling (SwiftUI's native controls already cover this).

**Explicitly dropped (owner review — not worth the cost for how little they'd be used):**
outline/jump-to-symbol view, custom syntax import, live regex-syntax coloring in the Find
field, RTL/bidi scroll handling, title-bar rename, project file-tree manipulation (already have
a browse/open tree, not worth adding full CRUD to it), per-selection char/word count (shipped
instead — see done-log), line/column status display (standing decision, see backlog table #19),
invisible-character rendering depth, Keyboard Shortcuts cheat-sheet panel (Command Palette
already covers this), alias/symlink resolution, QuickLook preview. Don't re-propose any of
these without a new reason.

**Status:** sleep-flush done; rest not started, filed only.

**Difficulty:** unscored as a whole (spans 1/5 to 4/5 per item, see above) — triage per item
before picking any of these up; several are good candidates for the parallel-Sonnet-worker
pattern already used for the Commenting/LineOps/Snippets/SurroundSelection/GoToLine batch.

---

## Share / Copy Path / Reveal-in-Finder for the current document

Requested 2026-07-05, flagged for review ("not sure if that could be a great feature or not").

**What it is:** three small, standard macOS conveniences for the file you have *currently
open* (not the file-tree sidebar — that already has its own separate "Reveal in Finder" for
the project *root*, `FileTreeViewController.swift:185`, unrelated to this):
- **Share** — the system share sheet (AirDrop, Messages, Mail, etc.) for the open file, via
  `NSSharingServicePicker`, the same "Share" menu Finder/Preview/every Mac app has.
- **Copy Path** — puts the file's full filesystem path on the clipboard as plain text — for
  pasting into a terminal, a Slack message, another app's "open file at path" field, etc.
- **Reveal in Finder** — selects the currently open file in a new Finder window. (Distinct
  from the tree's version: this works for *any* open file, including ones opened directly, not
  just via the project sidebar.)

**Why it might be worth it:** these are near-zero-cost, standard "any real Mac app has this"
conveniences — the kind of thing that's invisible until the one time you need it (AirDropping a
file to your phone mid-edit, or pasting a path into a terminal command) and mildly annoying to
work around otherwise (switching to Finder manually, or typing the path from memory).

**Why it might not be:** if you already have muscle memory for dragging the file's title-bar
proxy icon (works today — any NSWindow with `representedURL` set supports drag-out and
⌘-click-hold path menu natively, no code needed) or just use Finder/Terminal directly, these
three add UI surface for something you may never reach for.

**Where it'd live:** a small "Document" or File-menu section, or a right-click menu on the
title bar / window proxy icon. All three are one-liners against existing AppKit APIs
(`NSSharingServicePicker(items:)`, `NSPasteboard.general.setString(path, forType: .string)`,
`NSWorkspace.shared.activateFileViewerSelecting([url])`) — the only "design" decision is where
they're exposed (menu item vs. a small toolbar button vs. both).

**Status:** flagged for review, not started.

**Difficulty:** 1/5 — ~20–30 lines total (3 menu commands, each a couple of lines calling a
stock AppKit API). The cost isn't implementation, it's deciding if it's worth the menu-bar
clutter for features already reachable another way (proxy-icon drag, manual Finder/Terminal).

---

## Inline color picker for CSS (and other color-literal) files

Requested 2026-07-05: "I need a total color control center — I use that many time."

**What it is:** every editor with real CSS/design support (VS Code, Xcode) shows a small color
swatch right next to a color value in the source (`#ff6600`, `rgb(255, 102, 0)`, `hsl(24, 100%,
50%)`) — click the swatch, macOS's native color panel opens, pick a new color, the source text
updates in place (`#ff6600` → `#3399ff`) as one undo. Not just CSS: the same literal-detection
approach applies to any language with color literals worth swatching (Swift `UIColor`/`NSColor`
calls, JSON design-token files, etc.) — CSS is the clear starting case since hex/rgb/hsl values
are unambiguous and common there.

**Why it's useful:** turns "read the hex code, mentally picture the color, maybe get it wrong"
into "see the actual color at a glance, click to change it" — genuinely saves round-trips for
anyone doing real CSS/theme work, which matches the "I use that many time" ask directly.

**Shape of the feature (3 parts):**
1. **Detection** — scan the visible text for color-literal patterns (`#[0-9a-f]{3,8}`,
   `rgb\(...\)`, `rgba\(...\)`, `hsl\(...\)`) per line, same kind of byte-range span work
   `HighlightKit`'s tokenizer already does — could plausibly piggyback on the existing
   tokenizer pass rather than a fully separate scan.
2. **Swatch rendering** — a small colored square drawn inline next to (or in place of) the
   matched text, via `NSLayoutManager` temporary attributes or an `NSTextAttachment` — same
   general mechanism `CodeEditorView.setSearchHighlights` already uses for painting overlays
   without touching the text storage/undo stack.
3. **Click → edit** — clicking a swatch opens `NSColorPanel` (the free system picker, matches
   the "total color control" framing directly), and on color change, replaces just that literal
   span with the new value in the matching format (hex stays hex, rgb stays rgb), as one
   `shouldChangeText`/`didChangeText` pair (same idiom already used for programmatic edits
   elsewhere in `CodeEditorView.swift`, e.g. `applyProgrammaticFullText`).

**Status:** not started.

**Difficulty:** 3/5 — each of the 3 parts individually is small/mechanical and reuses existing
patterns in the codebase (tokenizer-style scanning, temporary-attribute overlays, programmatic
text replacement), but wiring them together (detect → draw → click-hit-test → panel → write
back in the original format) is a real multi-step feature, not a one-line addition. Rough
estimate ~150–200 lines.

---

## SearchKit completeness audit (2026-07-06) — DONE (2026-07-06)

Asked: "Check if SearchKit really contains all the search features? Try to understand better
all that part."

**Verdict: essentially complete, well-organized, two real gaps found.** Literal search
(memmem / Boyer-Moore-Horspool), regex (`NSRegularExpression`, chunk-aware), case-sensitive
toggle, whole-word match, search-in-selection, capture-group replace (`$1`/`${1}`),
case-preserving replace, cancellable/async chunked search over huge files — all present in
`SearchKit`. Incremental search-as-you-type and search history are correctly layered in
`Features/Find*` instead, not missing — that's organization, not a gap.

**Gap 1 — Find-bar history is built but disconnected.** `FindHistoryStore` (in
`FindMultiFeature.swift`, UserDefaults-backed, capped at 50 entries) is only ever written to by
⌘D (add next match) / ⇧⌘L (select all). The plain ⌘F find bar (`FindFeature.swift`,
`FindBarModel`) never reads or writes it — no up/down-arrow recall, no dropdown — despite
PRP 19 claiming "history dropdown" as done. Looks unfinished/disconnected, not un-started.

**Gap 2 — dead/broken replace-all code path.** `SearchSession.fetchGroupBytes` (~line 190-198)
is a stub that always returns `[]`. It's only reachable through the older
`previewReplaceAll`/`applyReplaceAll` path — the buffer-aware path
(`previewReplaceAllWithBuffer`/`replacementBytes`) that the app actually uses works correctly.
If anything still calls the old path, `$1`-style replacements would silently produce empty
capture groups.

**Status:** DONE (2026-07-06) — Fix A (find-bar history: up/down recall) commit `fddea0e`;
Fix B (deleted dead `previewReplaceAll`/`fetchGroupBytes` path) commit `f72c0a9`.

**Difficulty:** Gap 1 (wire `FindHistoryStore` into the plain find bar, add up/down recall +
dropdown to `FindBarModel`/`FindBarController`) — 2/5, ~40-60 lines, no core touched. Gap 2
(delete the dead `previewReplaceAll`/`applyReplaceAll`/`fetchGroupBytes` path once confirmed
unreachable, or fix `fetchGroupBytes` if something still calls it) — 1/5 to delete, needs a
quick call-site check first.

---

## Editor grid: line-height drift on font resize + doesn't scroll with content (2026-07-06) — DONE (2026-07-06)

Reported: "Make the grid fit the text line height, even when we resize the font... when I
scroll down, the grid does not move." (Grid color in light theme is already good — no
complaint there.)

**Bug 1 — cell size mismatch, worse after resizing.** `GridState.liveMetrics` falls back to
`GridMetrics(fontSize:square:)`, which *guesses* line height as `round(fontSize * 1.30)`
instead of reading the real TextKit line height. The guess only coincidentally lines up at
some sizes and drifts further at others. Metrics only refresh on the
`"CodeDraft.editorFontChanged"` notification — worth confirming every zoom path (⌘+/⌘−, pinch)
actually posts it.
`CoreNG/Editor/Sources/Features/Grid/EditorGridFeature.swift` (`liveMetrics` ~L138-148,
fallback ~L312-323).

**Bug 2 — grid is static, doesn't track scroll.** `GridOverlayView.body`'s `Canvas` draws its
rules at fixed view-local coordinates (`y = metrics.topInset + vSpacing`, `originX = 15`) —
there's no read of scroll offset anywhere, no clip-view bounds observation. The overlay is
correctly pinned/sized to the container (`mountOverlay`, L188-212) but its *drawn content*
never shifts, so it visually detaches the instant you scroll.
`CoreNG/Editor/Sources/Features/Grid/EditorGridFeature.swift` (`GridOverlayView.body`
~L239-279).

**Status:** DONE (2026-07-06) — commit `6fdb823`.

**Difficulty:** Bug 1 — 1/5 if it's just a missing notification post on some zoom path; up to
2/5 (~40 lines) if the fallback formula itself needs to read real TextKit line-height metrics
instead of guessing. Bug 2 — 2/5 (~30-60 lines): needs a scroll-offset seam (either a
`boundsDidChangeNotification` subscription on the clip view, or a new `HostKit` surfaces
accessor) threaded into the `Canvas` draw origin, redrawn on scroll.

---

## Minimap click/drag resets horizontal scroll to zero (2026-07-06) — DONE (2026-07-06)

Reported: "When I click on the minimap, the text translates left — happens even with few
lines," ruling out the previously-suspected theory that it was about line-count-dependent
gutter/column width.

**Root cause confirmed, nothing to do with line count.** Both `scrollToFraction` closures in
`CoreNG/Editor/Sources/AppShell/EditorWindowController.swift` (viewport tier ~L749-756,
rich-text tier ~L779-786) build a fresh `CGPoint(x: 0, y: newY)` and call
`sv.contentView.scroll(to:)` — `NSClipView.scroll(to:)` sets `bounds.origin` wholesale, so any
existing horizontal scroll offset (e.g. from scrolling right on a long line) gets unconditionally
zeroed on every minimap click/drag, regardless of file size.

**Fix:** read `sv.contentView.bounds.origin.x` and preserve it instead of hardcoding `x: 0`, in
both closures.

**Status:** DONE (2026-07-06) — commit `e575663`.

**Difficulty:** 1/5 — one-line change × 2 call sites.

---

## Legacy CotEditor removal: scoping check (2026-07-06)

Asked: "The goal now is to remove all the last part of CotEditor, and clean the build folder.
Ideally, test the usefulness of every folder by moving it to a temp directory and seeing if v2
still compiles, then trash the temp folder."

**The move-to-/tmp compile test doesn't work — the two trees are already fully independent.**
Confirmed via grep: `CoreNG/Package.swift` has no path dependency on `../CodeDraft` or
`../Packages`, no file under `CoreNG/` imports `CotEditor`, `build_app.sh` never references
`CoreNG`, and `CodeDraft.xcodeproj` has zero hits for "CoreNG". `cd CoreNG && make app` will
succeed identically whether or not legacy `CodeDraft/`/`Packages/` exist on disk — moving a
legacy folder to `/tmp` and rebuilding CoreNG proves nothing, since it isn't testing a real
dependency edge.

**What to check instead:** this isn't a compile-graph question, it's a feature-parity
question — v1 and v2 are separate codebases by design. The real gate is
`V1-RETIREMENT.md`'s open checklist (bracket-flash highlight, double-click select-enclosing,
Pattern Sort dialog, per-open-panel encoding override, Finder-metadata subsystem, drag-drop
file→template insertion, native share picker, `OptionalMenu`, ~6 missing Reformat formatters,
minimap per-token color) triaged item-by-item to port-or-drop, then a check for *runtime*
coupling (shared `~/.local/CodeDraft/Drafts/` on-disk format, shared bundle id, which
`/Applications/CodeDraft.app` LaunchServices actually opens) — that's the one place the two
apps could actually collide, not the build graph.

**Build folder cleanup — this part is real and safe right now.** `./build/` (legacy xcodebuild
output) is **4.7 GB** and stale — safe to `rm -rf build/` immediately, unrelated to the parity
question. `./CodeDraft.app` is 62 MB, `./CoreNG/CodeDraft.app` is 9.1 MB, no stray Xcode
DerivedData or `CoreNG/.build` found.

**Status:** build cleanup DONE (2026-07-06, `rm -rf build/`, 4.7 GB reclaimed) / parity triage
not started.

**Difficulty:** build cleanup — trivial, one command. Parity triage — ongoing, item-by-item
(see `V1-RETIREMENT.md`), no single "difficulty" number applies.

---

## Legacy `.xls`/`.ppt` extraction failure — not a CoreNG regression (2026-07-06) — PARTIAL (2026-07-06)

Reported: opening `WP_Contact List 02072026.xls` fails to extract in CoreNG; "was well working
on v1."

**Investigated and could not reproduce** — the referenced file doesn't currently exist on disk
to test against. But the code comparison rules out a real regression:

- CoreNG's `.xls`/`.doc`/`.ppt` path (`OfficeExtractor.extractLegacyOffice`,
  `Features/Extraction/OfficeExtractor.swift` ~L249) is a near line-for-line port of v1's
  `OfficeDocumentReader.readLegacy` — both shell to `/usr/bin/textutil -convert txt`, both
  gated by the same extension set, both explicitly branch legacy OLE2 formats off before any
  zip logic (correctly — `.xls` is not a zip, unlike `.xlsx`).
- **Ruled out:** path-quoting bug from spaces/digits in the filename — both apps pass
  `Process.arguments` as a Swift array straight to `execve`, never through a shell string.
- **Real bug found, but symmetric in both apps (not new in CoreNG):** `textutil -convert txt`
  against a file it can't convert prints its error to **stdout** but returns **exit code 0**.
  Both `ProcessRunner`/`ExtractionProcessRunner` only capture `stderr`, so a soft failure (a
  known, already-commented limitation: "xls and ppt may not be supported by textutil on this
  system version") produces a confusing empty `Error:` note instead of a clear message — in
  both v1 and CoreNG equally.

**Most likely explanation:** this specific `.xls` is genuine old BIFF format that
`/usr/bin/textutil` can't convert on the current macOS version — the "it worked in v1" memory
may need re-checking (maybe it was opened via Finder/Excel directly, or the file used back then
was actually `.xlsx`, not legacy `.xls`).

**REPRO'D + PARTIALLY FIXED (2026-07-06) — commit `56020e4`.** The file was re-supplied
(`Composite Document File V2`, NPOI-generated OLE2/CFBF — genuine legacy BIFF). Ran the exact
extraction path: `textutil -convert txt` returns **exit 0** and writes ~250 KB of *valid-UTF-8
but binary-garbage* output (the OLE2 container leaked as "text" — 57% control characters, format
codes like `"$"#,##0`/`dd/mm/yyyy` and a stray name fragment, but none of the actual contact
rows). The old guard only checked exit-code + non-empty UTF-8, so it **passed** and the app dumped
all 250 KB of noise straight into the editor — that's the "just does not work" the user saw.

- **Confirmed NOT a v1 regression:** `textutil` simply can't parse legacy BIFF `.xls` — same
  limitation in both apps. "Worked in v1" was misremembered (likely a different/`.xlsx` file, or
  the same garbage went unnoticed). No system converter is available to do it properly:
  no LibreOffice/`soffice`/`ssconvert`, `openpyxl` is `.xlsx`-only, `xlrd` absent.
- **Fix shipped:** added `OfficeExtractor.looksLikeText()` — a control-char ratio check (>10% on
  a leading 8 KB sample = not real text) so garbage output falls through to the existing clean
  "Could not extract from … (Excel 97-2003 (.xls)). … export as .docx/.xlsx/.pptx." message
  instead of being shown. Matches the owner's "just show a message, no heavy library" steer.

**Still open (deferred, low priority):** actually *extracting* legacy `.xls`/`.doc`/`.ppt`
content would need a spreadsheet-capable converter — a bundled `soffice --headless --convert-to
csv` call when LibreOffice happens to be installed, or a native BIFF parser. Not worth a heavy
dependency for a small editor; the graceful message is the accepted behavior for now.

---

## Picture/hex view: wrong default + noise glitch on toggle (2026-07-06)

Reported: "I'd prefer hex shown first, then picture. When I toggle, I see noise before it
settles."

**Bug 1 — picture is hardcoded first, hex is never the base for real images.**
`ProfileKit/Policy.swift` (~L17-26) hardcodes `viewMode: .image` for any file with
`kind == .image`, and `SurfaceRouter` checks that *before* anything else, so
`EditorWindowController` builds a plain `ImageSurface` (`NSImageView`, no hex at all) as the
base surface for real images. Meanwhile `HexImageFeature` is already architected the way the
user wants — its own doc comment says images should open as hex with a picture *overlay*, hex
being the default (`showingImage=false`) — but that logic only ever engages for non-image
binaries, because the image-first branch short-circuits it away for actual pictures.

**Bug 2 — visible noise on toggle.** `ImageDecoder.decode()` intentionally renders raw bytes as
an RGBA "TV static" grid when it can't produce a real image (meant for genuinely corrupt
files). `HexImageController.toggle()` reveals the overlay immediately but only *schedules* the
redecode 150ms later (`scheduleDecode`), so the fade-in briefly shows whatever stale/nil/static
frame was last published before the real image lands — the classic "flash of wrong content"
bug, not a rendering bug per se.

**Status:** DONE (2026-07-06) — commit `e1ea9c4`. First attempt stopped (blockers below); on
a second pass with the owner's go-ahead the real fix shipped: added a read-only `originalData`
accessor to the `HostKit` `DocumentContext` seam (populated from `OpenResult.originalData`),
routed `.image` files through the hex/viewport tier so hex shows first, pointed
`HexImageFeature`'s decode at `originalData` (true bytes, no static), and preserved byte-exact
save by threading `originalData` into `ViewportSurface.saveSnapshot()` as `.rawBytes` for image
docs — so ⌘S writes the untouched original, no corruption. Also reordered `toggle()` to decode
before revealing (fixes the noise flash). Hex edits to an image aren't repacked on save (safely
ignored) — repack is a separate future task, not a regression. Original blocker analysis kept
below for the record.

**Real difficulty (revised after attempting it): 3/5, multi-file, touches HostKit + save
path — NOT the 2/5 routing tweak first estimated.** Two blockers found when tracing the actual
open/save pipeline:
1. **The overlay would show permanent static, not the real image.** `HexImageFeature` decodes
   from `ctx.buffer` — but for any binary/image file, `FileService.open` builds that buffer via
   a lossy Latin-1 → UTF-8 → LF-normalize pipeline (`FileService.swift` ~L79-89), which mangles
   raw image bytes (e.g. a PNG's `0x89` signature byte becomes `0xC2 0x89`). `ImageDecoder`
   would fail on that mangled buffer and permanently fall back to its "TV static" placeholder —
   not just during the toggle race, but always. This is *why* `EditorWindowController` deliberately
   decodes real images from `r.originalData`, not `r.buffer` (`EditorWindowController.swift`
   ~L261-272) — a seam `HexImageFeature` doesn't have access to today (`DocumentContext` only
   exposes `buffer`).
2. **⌘S would corrupt the image file on disk.** `ImageSurface.saveSnapshot()` returns
   `.rawBytes(originalBytes)` — a deliberate byte-exact passthrough so saving a picture never
   re-encodes it. Rerouting images through the viewport/hex tier makes `saveSnapshot()` return
   `.buffer(buf)` instead, which would write the mangled Latin-1/UTF-8/LF buffer back to disk,
   destroying the image on save.

**What a real fix needs:** plumb `originalData` (already present on `OpenResult`) through a new
`HostKit` seam so (a) `HexImageFeature` can decode the picture overlay from real bytes, and
(b) the viewport save path gets a `.rawBytes` passthrough for `.image` files — only then can
`Policy`/`SurfaceRouter` safely route `.image` through hex-first, and only then does the Bug 2
decode-before-reveal reorder become meaningful (right now it'd be inert, since the overlay
never shows a real picture through this pipeline). Treat Bug 1 and Bug 2 as one change, not two
— don't ship the Bug 2 reorder alone, it's unverifiable until Bug 1's seam exists.

---

## Manual Save/Save As doesn't reuse the auto-detected extension (2026-07-06) — DONE (2026-07-06)

Reported: "Is there a way to set an extension automatically when I save a draft manually? The
app should already know the extension it picked for auto-save — I should just type a name and
keep it."

**Confirmed gap.** Auto-archive already detects the language and its extension
(`DraftLanguageGuesser` + a language→extension table), but that result is cached in a private
property of `DraftArchiver` (`Features/Drafts/DraftsFeature.swift`) — invisible to
`EditorWindowController.saveAs()`. Manual save's panel just prefills `"Untitled"` with no
extension and no `allowedContentTypes`, so the two save paths are fully decoupled today: the
user has to retype the whole name and extension by hand, and could pick a different one than
auto-save already chose.

**Status:** DONE (2026-07-06) — commit `5d2d39d`.

**Difficulty:** 2/5, ~30-40 lines, no core touched (`AppShell` + `Features/Drafts` glue only):
promote the extension-mapping helper out of `DraftArchiver` so both call sites can use it,
read the buffer's first few KB at save time to run the same guesser, then have `saveAs()` set
`panel.allowedContentTypes` to the detected extension and prefill just a bare name (no
extension) so the panel appends/enforces it automatically.

---

## Cmd+F should seed from selection, then clipboard, replacing the old query (2026-07-06) — DONE (2026-07-06)

Reported: "When I search something, and want to search a second thing, Cmd+F should search the
selected text first, or the last clipboard item if nothing's selected — replacing the previous
query in that case."

**Current behavior confirmed.** `FindBarController.seedFromSelectionAndSearch()`
(`Features/Find/FindFeature.swift` ~L166-175) already prefills from the editor selection when
one exists (non-empty, single-line) and searches immediately. But when there's no selection, it
just `return`s early — the field keeps whatever query was already there. There's no clipboard
fallback at all today.

**Status:** DONE (2026-07-06) — commit `f2298b0`.

**Difficulty:** 1/5, ~8-12 lines — in `seedFromSelectionAndSearch()`, when the selection check
fails, fall back to `NSPasteboard.general.string(forType: .string)` before giving up, and only
skip re-seeding if both selection and pasteboard are empty/nil. No other call sites need
changes since `show(replace:)` already calls this on every Cmd+F.

---

## DOCUMENTATION.html: remove "personal fork of CotEditor" footer credit (2026-07-06) — DONE (2026-07-06)

Reported: "Remove that from the footer" (the `CodeDraft — a personal fork of CotEditor. ·
Back to home · Feature reference` line).

**Trivial, no investigation needed.** One line in `DOCUMENTATION.html`'s `<footer>` — drop the
"a personal fork of CotEditor" clause, keep the nav links (Back to home / Feature reference).
Same line likely also exists in `index.html`'s footer — check both.

**Status:** DONE (2026-07-06) — commit `ce20b01`.

**Difficulty:** 1/5 — single-line HTML edit, no CSS/logic impact.

---

## DOCUMENTATION.html: pair "Writing & editing" cards by text length (2026-07-06) — DONE (2026-07-06)

Reported: "In Writing & editing of DOCUMENTATION, try to pair block by text size."

**What's meant:** the `.feat-grid` in that section is a 2-column CSS grid — cards with very
short text (e.g. "Editor grid") currently sit next to cards with much longer text (e.g. the
newly-expanded "Ligatures" or "Clickable links" cards), so row heights look uneven since each
row is only as tall as its tallest card padded around a much shorter neighbor. Reordering the
card markup so a short card pairs with another short card (and long with long) would make each
row's two cards closer in height, reading cleaner.

**Status:** DONE (2026-07-06) — commit `ce20b01`.

**Difficulty:** 1/5 — pure reordering of existing `<div class="feat">` blocks within the
section, no new CSS/markup needed (could also consider `align-items: start` +
`grid-auto-rows` if a masonry-style layout is wanted instead of reordering, but reordering is
the simpler fix that matches what was asked).

---

## Where CodeDraft actually sits: positioning analysis (2026-07-06)

Requested: score CodeDraft on two spectrums — text editor↔IDE, and note app↔code editor —
against big reference apps (IntelliJ, VS Code, Notes/Obsidian, CotEditor). Honest self-assessment
based on what's actually built (not aspirational), for context when scoping future features.

### Spectrum 1 — Text Editor ↔ IDE (1 = dumb text box, 10 = full IDE)

| Score | App | Why |
|---|---|---|
| 1 | TextEdit / Notepad | No syntax color, no language awareness at all. |
| 3 | CotEditor (legacy, v1) / BBEdit | Syntax highlighting, find/replace, but no run/build integration, no LSP. |
| **4** | **CodeDraft (CoreNG, today)** | Syntax highlighting (79 languages), multi-cursor, byte-level find/replace, project file tree (view-only — no new/rename/move yet), one-button Run (interpreter/shebang routing), Reformat, minimap with outline labels, hex/binary view. **No LSP/autocomplete, no debugger, no refactoring tools, no build-system integration, no git integration, no project-wide rename.** |
| 5 | Sublime Text | Similar ceiling to CodeDraft today, but has a mature plugin ecosystem and project-wide search/replace across many files (CodeDraft's search is currently single-document + Draft Search, not project-wide grep). |
| 7 | VS Code | LSP-based autocomplete/go-to-definition/hover-docs for most languages, integrated debugger, git panel, huge extension ecosystem, integrated terminal, build-task runner. |
| 9 | Xcode | Full IDE for Apple platforms — compiler diagnostics inline, debugger, Interface Builder, profiling (Instruments), simulator integration. |
| 10 | IntelliJ IDEA | Deepest static-analysis/refactoring of any mainstream editor (rename-across-project, extract-method, safe-delete), integrated debugger, build-tool + VCS + test-runner integration, structural search/replace. |

**Verdict:** CodeDraft is a fast, code-aware text editor — clearly past "dumb text box," clearly
short of "IDE." Its real ceiling right now is Sublime Text's tier: excellent single-file/single-
project editing ergonomics, zero language-server intelligence. Closing the gap to VS Code would
require the biggest lift in the codebase — an LSP client is a different scale of work than
anything shipped so far (a new subsystem, not a feature).

### Spectrum 2 — Note App ↔ Code Editor (1 = pure notes, 10 = pure code editor)

| Score | App | Why |
|---|---|---|
| 1 | Apple Notes / Bear | Freeform writing, no files-on-disk concept, no code awareness. |
| 3 | Obsidian | Markdown notes with a vault-of-files model and some code-block rendering, but not built to *edit and run* source files — code blocks are content, not files. |
| 3 | Notion | Similar — documents first, code blocks are an embedded content type, not an edit surface. |
| **5–6** | **CodeDraft — Draft mode** | This is CodeDraft's real differentiator: **draft mode applies note-app UX to actual source files.** Auto-save (no save prompts), auto-naming from content, auto-tagging, silent close, and ⌘K's typo-tolerant/semantic ensemble search are *note-app* conveniences — but every draft is a real file with real syntax highlighting, one-button Run, and Reformat. No other app on this list sits at this exact midpoint. |
| 9 | Sublime Text / VS Code (opening a loose file) | Can open a scratch file with no project, but there's no auto-save/auto-name/auto-tag/semantic-search layer — you're still managing files yourself. |
| 10 | CotEditor (legacy v1) / IntelliJ / Xcode | Fully file-and-project-oriented; no concept of a "draft" at all. |

**Verdict:** on this axis CodeDraft isn't trying to be a better VS Code *or* a better Obsidian —
it's the only thing actually sitting in the 5–6 zone: code files with note-app ergonomics. This
lines up with why ⌘K Search Drafts was already called out as the flagship feature (see the
"⌘K — Search Drafts" section of `DOCUMENTATION.html`) — the ensemble/semantic search only earns
its keep *because* drafts have no folders or chosen names, which is a note-app problem, not a
code-editor one.

### Net positioning statement

CodeDraft is not competing on the Text-Editor↔IDE axis (it will lose to VS Code/IntelliJ there
by design — no LSP, no debugger, that's out of scope for "a small text editor," per standing
direction). Its actual competitive space is the **Note↔Code midpoint**, where literally nothing
else sits: Obsidian/Notion don't edit real source files, and VS Code/Sublime/CotEditor don't have
note-app ergonomics. That midpoint — not IDE parity — is where future feature investment has the
highest differentiation-per-line-of-code (⌘K, paste-to-draft, auto-tagging, smart naming all
already lean into it; the picture/hex work and grid/minimap polish lean the other way, toward
Spectrum 1, which is fine as craft/quality work but won't move CodeDraft's actual position).

**Status:** analysis only, no code/feature implied — for positioning/roadmap context.

---

## Script Library — a collection of ready-to-use scripts (2026-07-07)

Idea (owner, 2026-07-07): a module holding a **collection of ready-to-use scripts** the user can
run on demand — e.g. `python3 ~/sweep.py`, plus other scripts living in the same root folder. A
curated shelf of "my utility scripts," one click / one command to run, instead of hunting for the
path each time.

**What it is:** a browsable list of the user's own scripts (a designated folder, e.g.
`~/.local/CodeDraft/Scripts/` or a user-chosen root), surfaced somewhere reachable — command
palette (⌘K/⌘P), a panel, or the status-bar menu — where each entry runs the script with its
right interpreter (shebang / extension) and shows the output. Think "Favorites" (PRP 12) but for
*runnable scripts* rather than files to open: pin the scripts you reach for often, run them
without leaving the editor.

**Why it fits:** leans directly into the Note↔Code midpoint that's CodeDraft's real space (see
"Where CodeDraft actually sits" above) — a light, personal, run-things-fast surface, not IDE
build-system territory. It also composes cleanly with what already exists:
- `SmartRunner` already resolves interpreter by shebang → extension → syntax name (PRP 23/29) —
  the per-script "how do I run this" logic is done; this feature is the *library/registry + UI*
  around it.
- The seed-starter-runners + terminal-choice setting (PRP 23a) already establishes the pattern of
  the app owning a small set of runnable things with a chosen terminal.
- Favorites (PRP 12, status-bar menu, ⌘⇧B) already establishes the "pin things you use often to a
  quick-access surface" UX to mirror.

**Open questions to settle before building:**
1. **Scope of the folder** — one fixed scripts root, or user-configurable? Does it recurse into
   subfolders, or flat only (the "same root folder" framing suggests flat/one-level)?
2. **Run target** — run in the chosen external terminal (Terminal/iTerm/Ghostty, per PRP 23a), or
   capture output inline in a panel? Probably reuse the existing runner/terminal path first.
3. **Surface** — command palette entries (auto-listed from the folder), a dedicated panel, or the
   status-bar menu (next to Favorites)? Palette is the cheapest first cut.
4. **Args** — fixed command only, or allow prompting for arguments before running?

**Status:** idea captured, not scoped/started. Needs the questions above answered first.

**Rough difficulty:** 2–3/5 for a first cut — most of the hard part (interpreter resolution,
terminal launch) already exists in `SmartRunner` + the runner/terminal setting; the new work is a
small folder-scan + registry + a listing surface (palette entries are the cheapest). Grows to
3–4/5 if it gets its own panel UI, argument prompting, and pinning/reordering.
