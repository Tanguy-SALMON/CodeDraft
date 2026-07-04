# CoreNG Backlog — Done Log

Completed items moved out of `BACKLOG.md` once verified (build + live check). Newest first.

---

## 2026-07-04 session

**Summary — purpose of each fix, one line:**
- **Window sizing on open (60/70 centred)** — new windows should open at a sane, glanceable
  size instead of AppKit's tiny default.
- **Native picture viewing (images)** — opening a PNG/JPEG should show the picture, not a wall
  of hex bytes.
- **Status island: corners + scrollbar overlap** — the floating status bar's rounded corners
  and the horizontal scrollbar were visually clashing/overlapping; keep the island crisp and
  the scrollbar usable underneath it.
- **Minimap gutter-shift on click** — clicking the minimap shouldn't visibly shove the whole
  text view sideways.
- **Minimap doesn't extend to window bottom** — the minimap's background should match the
  editor's full-height look, not leave a gap above the status island.
- **Menu-bar reorg (Format→Font)** — `Font` doesn't deserve its own top-level menu; tuck it
  under `View` for a leaner menu bar.

- **Editor pane horizontal shift on minimap click** — gutter width (`ruleThickness`) was being
  recomputed from whichever line number happened to be scrolled into view, not the document's
  total line count; a minimap click's large scroll jump landed on a different digit-count
  range and shifted the whole text container. Fixed by caching `documentLineCount` and
  invalidating it only on real text edits, not on scroll/selection changes.
- **Status island: corner overflow + scrollbar overlap** — `masksToBounds = true` on the
  island's layer fixes square corners bleeding past the rounded silhouette; `scrollerInsets`
  (bottom 40pt) on the viewport tier's and image tier's scroll views keeps their horizontal
  scroller indicator from drawing under the island, with no live scroller-visibility detection
  needed.
- **Native picture viewing — images open as pictures, not a hex dump; byte-exact save** — new
  `ContentKind.image`/`ViewMode.image`/`SurfaceKind.image` routing + `ImageSurface.swift`
  (NSImageView in an NSScrollView, decode off-main via `Task.detached`) + `SaveSource.rawBytes`
  so save writes `OpenResult.originalData` straight through instead of the lossy, already
  decode/LF-normalized `DocumentBuffer`. Tested live with a real PNG + derived JPEG.
- **Window sizing on open (60%W × 70%H, centred)** — found already implemented in
  `EditorWindowController.swift:98-106`, verified live; no separate work needed.
- **Theme switcher — curated colors never reached the editor** (`e735bb2`) — fixed 3 bugs:
  color picked from menu didn't apply to editor text (only minimap), saved custom theme got
  wiped on relaunch by the light/dark appearance restore, and `theme.cycle` command drifted
  from the menu-picked index because it cached instead of reading `UserDefaults` fresh.
- **Status-item "TextCore" → "CodeDraft"** (`c7ebc68`) — `StatusItemController.swift:107,109`.
- **Hide the Find menu, keep all 5 shortcuts live** (`c7ebc68`) — `MainMenuBuilder.findMenu()`
  now sets `isHidden = true` + `allowsKeyEquivalentWhenHidden = true` instead of deleting it.
- **"Merge All Windows" toolbar button** (`399c074`).
- **Bundle JetBrains Mono in-app** (`ecd7bc1`) + **robust font resolution + one-time auto-install
  of curated fonts** (`c8e66cc`) — fixed font-family picker silently no-oping for uninstalled/
  unresolvable families; auto-install gated by a `UserDefaults` flag set *before* download starts
  so it can never re-run on a later launch.
- **Lighten theme background, tone down grid line color** (`0d296de`) — all 12 theme variants'
  background `#121212` → `#1a1a1a`; grid hairline stark white/black → muted gray at low alpha.
- **Grid overlay uses real rendered line height, not a guessed formula** (`2efbd84`) — added
  `ctx.surfaces.currentLineMetrics` seam sourced from `NSLayoutManager.defaultLineHeight`,
  replacing the `fontSize * 1.30` approximation that drifted once font-switching became real;
  grid resyncs live on font family/size change via `"CodeDraft.editorFontChanged"`.
- **Widen syntax coverage to 79 languages + per-language keyword sets** (`8078056`).
- **Resolve language through backup/swap suffixes** (`a4d1738`) — e.g. `file.py~`, `file.js.bak`.
- **Status-item menu: "Add to Favorites" action** — added a toggle item (dynamic "Add"/"Remove
  from Favorites" label) to the top-bar status-item dropdown, resolving the front window's
  `representedURL` and calling `FavoritesStore.shared.toggle(url:)` — same store/pattern as the
  main-menu ⌘B command's `AppDelegate.rebuildFavoritesMenu`. Ordering (Favorites above Recent
  Files) was already correct.

## 2026-07-03 session

- **Reuse an empty untitled window on file open** (`38fe15f`) + **Open Recent no longer spawns
  a duplicate window over an empty one** (`b71eade`) — root cause was
  `EditorWindowController.isReusableEmpty` checking `navigatorVC == nil`, which is never true
  since `buildUI()` always builds a `FileTreeViewController`; fixed to check
  `navigatorVC?.rootURL == nil` instead.
- **Disable huge-file viewport tier, always use rich editor** (`3359a4e`) — commented out (not
  deleted) the byte/line-count fast-tier branches in `ProfileKit/Policy.swift` per explicit user
  request; known tradeoff documented at the `.sqlDump` site (rich tier's unbounded full-file
  read can silently fail on very large files).
- **Shrink window minSize 680×460 → 320×200** (`cc19b5d`).
- **Float the status strip over the editor row, not beside it** (`ffc6741`) — fixes minimap
  background not extending to window bottom.
- **Move Font submenu into View, fix invisible font list in dark mode** (`1fb377f`).
- **Download curated monospace fonts on demand, no bundling** (`8837c0d`) — superseded 2026-07-04
  by actually bundling JetBrains Mono (`ecd7bc1`) once the on-demand-only approach proved
  insufficient (see above).
- **Clean-room LargeTextView for the huge-file tier** (`40ab074`).
- Plus everything logged in `BACKLOG.md`'s "Session request log (2026-07-03)" table (window
  reuse, viewport contrast/selection fixes, status-item pin, version number, timing metrics,
  character/word count, etc.) — kept there rather than duplicated here since that table already
  serves as the done-log for that date.

## Tooling

- **`Scripts/deep-clean-processes.sh`** — new dry-run-by-default cleanup script for stray
  `xcodebuild`/`swift build`/`make install` processes left running across sessions.
