# CodeDraft (CoreNG) — Changelog

The single source of truth for the version number is [`VERSION`](VERSION). Everything else
(`Info.plist`'s `CFBundleShortVersionString`, the About panel, archived build filenames, this
file) derives from it — see "Versioning" in `DEPLOY.md`. Bump with `./bump-version.sh`.

## 2.3.1-alpha — fix huge-file viewport line-overlap

## 2.3.0-alpha — minimap parity, huge-file performance, hex-image preview

Since v2.2.0-alpha:
- Minimap brought to full parity with the legacy app: real bidirectional
  scroll binding (drag/click-to-scroll, thumb tracks + sizes correctly),
  syntax-colored blocks (including the viewport/huge-file tier), outline
  labels (headings, MARK comments, function/class symbols), auto-hides the
  editor's own scrollbar while shown, eligibility gates, persisted
  default-on toggle (View menu + palette, ⌃⌘M).
- P29 Hex ⇄ Picture: images open as hex by default; a contextual toolbar
  switcher renders the live picture instead, edits to the raw bytes
  re-render it, and corruption shows as glitch pixels (never a blank error).
- Huge-file performance: instant open for multi-GB files (incremental
  background indexing), no whole-piece copies on huge-file ops, fixed a
  ~1-minute delayed full-highlight "flood" on 5-50 MB files (.visibleOnly
  mode now truly lexes on demand instead of always doing a full-doc pass),
  live font controls + readability tuning in the viewport tier.
- Navigator rewritten on NSOutlineView: compact rows, single-click open,
  loop-free file watcher, theme-colored flat icons, opens files in place.
- P30 Draft Search "Pocket" — two-pane search modal with live preview.
- Archive/extraction: TCC-safe extraction (large cloud-storage files no
  longer silently fail), binary decode + PDF-from-zip open, lossless
  format-aware repack.
- Editor polish: vibrant persistent caret + ⌘-scroll font zoom, generic
  keyboard-shortcut dispatch (Shift dropped from custom shortcuts per
  feedback), dedicated lightweight lexers for more languages, Recent
  Files/Favorites flattened to top-level menus, monochrome menu-bar icon.

## 2.2.0-alpha — CoreNG usability wave

- Text-model bridge (P00/P00b): NSTextView ⇄ buffer, features live again
- Language recognition: Python lexer + ~25 languages + shebang detection
- Folder navigator sidebar (SwiftUI OutlineGroup) + open extracted archives as trees
- Open files from Finder / dock / open command
- Settings window (⌘,) — font, appearance, navigator, runner
- Per-window timing metrics; subtle baseline-aligned grid; toolbar Run button

## 2.1.1-alpha — site engine-performance block + logo position studies (v3)

## 2.1.0-alpha — feature port complete + UX fixes

Since v2.0.0-alpha:
- Feature port Waves 1-3 done (16 features onto HostKit seams; ~210 tests):
  favorites, extraction, chat, runner, paste-to-draft, semantic, themes, reformat,
  change-markers (keystone), find/multi-cursor/results, minimap, grid.
- Draft-first close (no Save-changes modal) + drag-and-drop to open.
- Window layout fix (editor fills, toolbar anchored), chat hidden by default,
  theme-adaptive status bolt icon.
- build.sh archives every build to ~/Builds/CodeDraft-builds.

## 2.0.0-alpha — new performance-first core (CoreNG)

First tag in the repo. Marks the addition of the clean-room CoreNG core.
Legacy CotEditor-derived app line was 7.x (unversioned in git); the rewritten
product starts a fresh v2 line.
