# Done

## PRP #12 — Favorite Files in Status Bar
★ Favorites section in the status bar menu. One-click open, ⌘⇧B pins the current file, ⌥-hold = remove mode. Up to 20 files via security-scoped bookmarks. `FavoritesManager.swift`.
> commit: `a14f358`

## PRP #13 — Keyboard Shortcuts
Resolved all ⌘D/⌘J/⌘L/⌘H/⌘⌥I conflicts, remapped ⌘⇧N→New File, ⌘L→Focus Editor, ⌘⌥L→Go to Line, added tab nav (⌘⇧]/[), Reveal in Finder (⌘⇧R), Copy Path (⌘⌥C), Close All (⌘⌥W), and editor power shortcuts. `DocumentWindowController+Shortcuts.swift` + storyboard.
> commit: `c5ef3eb`

## PRP #15 — Office / OpenDocument / Adobe readable extraction
docx/odt→text+markdown, xlsx/ods→CSV per sheet, pptx/odp→slide text, pdf→page text, legacy doc via textutil. Sub-classifies ZIP containers by inner markers; raw tree kept beside `_readable/`. System frameworks only. `OfficeDocumentReader.swift`.
> commit: `26ae6d7`

## Status bar icon — top bar, file/folder drop
Implemented in `AppDelegate.setupStatusItem()`. Custom icon, full menu (New, Open, Previous Files, Settings, Quit). Dropping a file opens it; dropping a folder opens project mode. Cmd+Q now hides the app and keeps the icon alive — only "Quit CodeDraft" in the status bar menu actually terminates.
> commits: `f562e64`, `435a922`

## Runner tab (bash / Python / PHP / shell scripts → Ghostty/iTerm2)
Runner settings pane exists (`RunnerSettingsView.swift`). Scripts can be configured and launched in an external terminal (Ghostty supported).
> commit: `f562e64`

## Shortcuts modal — premium display
`ShortcutsPanelController` implemented. Accessible via Help menu and ⇧⌘/. Lists all key bindings.
> commit: `f562e64`

## Inline find & replace (live search)
Implemented and fixed. VS Code-style bar, ⌘F / ⌘R.
> commits: `d7f27dc`, `f562e64`

## Substitutions submenu removed from right-click
Cleaned up the contextual menu.
> commit: `64c2187`

## Settings — font family simplified
Removed standard font row. Replaced monospaced font picker with curated dropdown: JetBrains Mono, Fira Code, Source Code Pro, Hack, Cascadia Code/Mono, Monaspace ×5, Commit Mono, Geist Mono, Departure Mono. Uninstalled fonts shown as "— not installed".
> commit: `435a922`

## Settings — writing direction removed
Removed the writing direction radio group (left-to-right only).
> commit: `435a922`

## Settings — frame color removed
The frame color picker was broken; removed entirely.

## Settings — vibrancy improved
Changed from full transparent (`.clear`) to theme-color-at-`1−intensity` blend. Material changed from `.underWindowBackground` to `.sidebar`. Intensity slider now meaningfully controls the mix between theme background and blurred desktop.

## Settings — Reset Appearance to Defaults button
Red "Reset Appearance to Defaults" button at the bottom of the Appearance pane. Resets font, line height, appearance mode, window chrome, opacity, grid.

## Themes — Sand and Sun family
Three new dark themes with yellow as the dominant accent:
- **Sand and Sun — Scorched Earth** (blazing desert noon)
- **Sand and Sun — Dusk Dunes** (golden hour / sunset)
- **Sand and Sun — Coastal Citrus** (Mediterranean beach light)

## Code simplification (KISS)
`BinaryFileExtractor` simplified (dedup, flatten fallbacks, drop do-catch).
> commit: `d230f51`

## Commits
Multiple clean commits throughout.
