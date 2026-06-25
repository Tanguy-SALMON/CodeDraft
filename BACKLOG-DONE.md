# Done

## Favorite folders/projects (PRP #12 follow-up)
Favorites can now pin **folders/projects**, not just single files. An **Add Folder…** item in the status-menu Favorites section opens a directory picker (multi-select); pinned folders open in **project mode** — `openFavorite` already routes through `NSDocumentController.openDocument`, which opens a directory as a `DirectoryDocument`. Favorites show a **folder.fill vs doc.fill** icon (`FavoriteFile.isDirectory` / `symbolName`). Storage is unchanged — `FavoritesManager` bookmarks any URL. Files: `AppDelegate.swift` (`addFolderToFavorites`, menu item + icon), `FavoritesManager.swift`.

## Always-on menu-bar icon (PRP #36)
The status-bar icon now stays even after you quit, and CodeDraft runs as a quiet menu-bar agent. A `keepInMenuBar` setting (default ON, **General** settings) drives both staying-after-close and **launch at login** (`SMAppService.mainApp` register/unregister). The status menu splits quit into **Close CodeDraft** (closes windows, keeps the icon) vs **Quit CodeDraft Completely**; ⌘Q keeps the icon when on, quits for real when off. When the last window closes, the app switches to `.accessory` (Dock icon drops, true menu-bar utility) and back to `.regular` when a window opens — so drag-and-drop open + one-click history/Favorites are always reachable. Quiet login is covered by the existing **"When nothing else is open: Do Nothing"** option. Files: `AppDelegate.swift` (quit flow, `syncLoginItem`, `updateActivationPolicy`, two-tier quit menu), `GeneralSettingsView.swift`, defaults. Path A (main app as agent) — a separate LSUIElement helper was weighed and deferred (idle-memory only). ON path runtime-verified (stays alive window-less, accessory flip, reopen).

## Autosave on focus loss
Editing a file then clicking away now **writes it to disk immediately** instead of waiting up to the 5 s periodic `autosavingDelay`. `DocumentWindowController.windowDidResignKey` forces `document.autosave()` when there are unsaved changes (untitled scratch is skipped — covered by its own draft-archive timer). The **"— Edited"** title marker is intentionally kept (standard macOS Auto-Save behavior). Verified live: typing alone doesn't save; blur writes within 1.5 s and the edit lands on disk. Files: `DocumentWindowController.swift`.
> commit: `8832ebc`

## Minimap titles — Xcode-style symbol/section overlay
The minimap now overlays **symbol/section labels** (functions, classes, headings, `// MARK:`) like Xcode, reusing the existing syntax **outline parser** (previously wired but unused — the fork has no nav bar). `SyntaxController` gains an observable `outlineItems` with a debounced (0.4 s) off-main parse driver; `EditorTextViewController` streams them to `MinimapView`, which draws **de-overlapped, theme-styled label pills** at each item's line (bold for containers/MARKs, tail-truncated to width, positions mapped via cached line-start offsets). Tracks edits live; gated by a new **Show titles in minimap** toggle (Window settings, default on). Files: `MinimapView.swift`, `SyntaxController.swift`, `EditorTextViewController.swift`, `WindowSettingsView.swift`, defaults.
> commit: `8832ebc`

## Markdown reader — title-bar code ⇄ reading toggle (PRP #38)
Markdown documents get a **title-bar toggle** (book / code SF Symbols) that swaps the editor between editable **code** mode and a themed, rendered **reading** view. The item is **syntax-gated** (enabled only when the syntax is Markdown) and its on/off state mirrors the mode. Mode is **per-document**, persisted via restorable state (the saved mode wins over the per-syntax seed); the global `markdownOpensInReadingMode` default (OFF) seeds first open. The reading view is a cross-fading `NSHostingView` overlaid on the **editor area only** (the AI inspector stays usable); the editor instance stays alive so caret/scroll/undo survive the toggle. `MarkdownPreviewView` renders full-block Markdown via `AttributedString` (headings, bold/italic, lists, quotes, links, inline + fenced code) styled from the active `Theme`, off the main actor. Files: `MarkdownPreviewView.swift` (new), `Document.swift`, `DocumentWindowController.swift`, `DocumentViewController.swift`, defaults.
> commit: `ef83432`

## Draft Search — live preview while arrowing (PRP #39)
Arrowing (↓/↑) through ⇧⌘K Draft Search results now **previews the highlighted draft live** in an **in-panel pane** — no window is opened until you commit (Return / double-click still open a real editor window; Esc disposes the pane). The panel animates from slim (500 pt) to wide (860 pt) as results appear. Preview loads are **80 ms-debounced**, **session-cached**, and guarded by a monotonic token against out-of-order async results. The pane reuses a single read-only `NSTextView` + `SyntaxController` (rebuilt only when the language changes; theme re-applied without reparse), with a header (title, language chip, relative date) and muted fade/spring micro-interactions. Files: `DraftPreviewPane.swift` (new), `DraftSearchView.swift`, `DraftSearchWindowController.swift`.
> commit: `e11e8d9`

## Reopen at the line you left — cursor + scroll restore (PRP #35)
Reopening a file now returns to the **caret/selection and scroll position** you left, not the top. Persisted per-file as a `com.codedraft.LastPosition` extended attribute (`{location, length, scrollFraction, modDate}`), restored in `applyContentToWindow()` under a **modDate guard** so an externally-changed/shrunk file falls back to top (never an out-of-range selection). Written on **save**, on **canClose** (⌘W), and for every open doc in **applicationShouldTerminate** (covering the ⌘Q `window.close()` path that bypasses `canClose`). Untitled scratch / drafts are skipped. Default-on with a toggle in Window settings. Verified end-to-end (persist + restore + quit path). Files: `Document+LastPosition.swift`, `Document.swift`, `AppDelegate.swift`, `ExtendedFileAttributes.swift`, `WindowSettingsView.swift`, defaults.
> commit: `286e5a5`

## Menu-bar icon — match the latest app icon (PRP #34)
Re-rendered the status-bar template glyph to match the **halo app icon** (round-capped C + 2-3-2 dot matrix with the small accent dot), replacing the stale chunky-C + 6-dot-grid mark. Rendered from `PRP/assets/StatusBarLogo.svg` at 26×18 / 52×36 / 78×54, transparent bg, solid-black template fill (system-tinted).
> commit: `ae6c263`

## Persistent menu-bar icon — already shipped
The app already keeps its status item installed app-wide and **stays alive after the last window closes** (`applicationShouldTerminate` returns `.terminateCancel` on ⌘Q, closing windows but keeping the menu-bar icon; real quit via the status-menu **Quit** → `forceQuit`; system logout/shutdown honored via `isSystemTermination`). No work needed — verified in `AppDelegate.swift`.

## Module / plugin system — out-of-process plugins (PRP #32)
Shipped an **out-of-process plugin system**: plugins are separate programs the editor drives over **JSON-RPC 2.0** (Content-Length framed) on stdio — **any language, Python first-class**. Crash-isolated and notarization-free (spawns processes, loads no dylibs). Swift host under `CodeDraft/Sources/Plugins/` — `JSONRPC` (framing + messages), `PluginManifest`, `PluginProcess`/`PluginConnection` (handshake, id-correlation, timeouts), capability-gated `PluginHost` (buffer/editor/ui handlers, one-undo-group edits, stale-version guard), `PluginManager`, `PluginGrants`, animated consent sheet. Plus a Python SDK + echo/wordcount examples and an authoring guide (`MODULE.md`). v1 wires `command` contributions + the buffer/ui runtime API; `syntaxes`/`keybindings`/panels, a plugin store, and in-app Claude-authoring remain roadmap (see north-star). Verified end-to-end: 89 protocol + 31 SDK tests, live discovery, and a real Swift⟷Python round-trip.
> commits: `b78b467` (system) · `7ae1a1d` `4ed5425` (MODULE.md docs)

## Open on hot corner — global hot-key + hot-corner watcher (PRP #33)
**Quick Draft from anywhere.** A global **⌥⌘N** hot-key (Carbon `RegisterEventHotKey`, fires even when the app isn't frontmost) opens an instant new draft; an opt-in **hot-corner watcher** (`NSEvent` global mouse monitor, 300 ms dwell, `AXIsProcessTrusted` gate) does the same. New **Quick Draft** settings pane — shortcut recorder + corner picker + Accessibility explainer — live-applied via `Observations` on the defaults. `GlobalHotKey.swift`, `HotCornerWatcher.swift`, `QuickDraftSettingsView.swift`, wired in `AppDelegate`.
> commit: `915cbfb`

## Root cleanup + inverted .gitignore
Tidied the repo root and flipped `.gitignore` to an **allowlist** so it stays clean.
- **Removed scratch** — `error.txt`/`error_2`/`error_3` (logs) and the experiment files `ICON-from-website.html`, `icon-design.html`, `error.h`, `error copy.h`.
- **Removed obsolete icon tooling** — `icon_bg.py`, `icon_build.py`, `icon_marks.py`, `icon_marks_d1.py`, `icon_random_gradient.py`, `icon_svg.py` (the Icon-Composer pipeline was retired when the icon moved to a static glow-halo appiconset; build_app.sh referenced them only in disabled comments). Recoverable from git history if ever needed; `tools/` keeps the active `wallpaper_*.py`.
- **Inverted `.gitignore`** — ignore the repo root by default (`/*`) and re-include only the tracked dirs/files. New scratch dropped at the root (logs, exports, one-off scripts) is now ignored automatically; files inside re-included folders (e.g. new `CodeDraft/Sources/*.swift`) still track normally. Verified with `git check-ignore` that every real path stays tracked and scratch is caught.

## AI Chat — auto-resume on quota reset (PRP #20 follow-up)
When the Claude CLI hits its **usage/quota limit**, the chat now pauses and resumes itself instead of dying silently. `ClaudeService` emits a new `.quotaExceeded(resetAt:)` event — it classifies usage-limit errors and parses the reset time (`…usage limit reached|<unix-ts>`, with an epoch fallback). `ChatSession` carries `quotaResetAt` + `pendingResumePrompt` + a bounded `quotaRetries`. A `QuotaBanner` shows a live `m:ss` **countdown** to the reset clock time with **Resume now** / Cancel (reduce-motion + VoiceOver friendly). A cancellable scheduled task re-sends the pending prompt at reset — 5-min fallback when no time is parsed, clamped to a **6 h max wait**, with **capped retries** so a persistent limit fails cleanly instead of looping; cancelled by Stop, a manual send, or closing the tab. Files: `ClaudeService.swift`, `DocumentInspectorView.swift`.
> commit: `8aec64a`

## PRP #24 — Reformat / beautify code
The **Reformat** action (`EditorTextView.reformatCode`) beautifies the buffer, routed by language: native for XML/JSON, `prettier` (html/vue/js/ts/css/markdown/yaml), `clang-format` (C/C++/ObjC/Java), and other CLI beautifiers resolved on the user's PATH (`mode: .stdin`). One-step undo; a frosted HUD covers success / "nothing to reformat" / "already formatted" / "no formatter for <lang>" / tool-not-found with an install hint. Files: `CodeFormatter.swift`, `FormatterTool.swift`, `EditorTextView+Formatting.swift`, `FormatSettingsView.swift`.

## Pin on top — window floats above all others (PRP #31)
Title-bar **Keep on Top** pin button (mirrors the Window-menu item, always visible for discoverability), toggling the window `level` to floating and reflecting the pinned state on the button. `DocumentWindow.swift` (`installKeepOnTopButton` / `updateKeepOnTopButton`).
> commit: `60c130f`

## Unify history across builds — single on-disk file
Chat prompt history persists to one plain file at `~/.local/CodeDraft/chat-history` (zsh-`.zhistory` style: one prompt per line, append-only, capped to the last 500), shared by every build and relaunch — so ↑/↓ recall survives local rebuilds instead of resetting per app-container. `ChatHistoryStore.swift`.
> commit: `60c130f`

## AI Chat — live context-window status line (PRP #20 follow-up)
A small, muted status line under the chat input shows the live session state — **context-window fill** (`ctx 48k / 200k · 24%`) with a mini gauge, plus the **accumulated session cost** — refreshed at the end of each turn, with a spinner + dimmed gauge-pulse while a turn is in flight.
- **Real data, not estimates** — `ClaudeService` parses the CLI's terminal `result` event: `usage` (input + cache-creation + cache-read + output tokens ≈ current context fill, since the session is resumed each turn), `total_cost_usd`, and the model id from `modelUsage`. Surfaced as a new `.usage(ClaudeUsage)` stream event.
- **Best-effort + graceful** — context window is 200k by default (1M when the model id flags it); if the CLI omits `usage`, no event fires and the line simply stays hidden. Cost accumulates across the session's turns; context fill is the latest snapshot.
- **Premium, unobtrusive** — `ContextStatusLine` (10 pt monospaced, tertiary): a 34 pt theme-accent fill bar, `numericText` content transitions on the figures, a tooltip with exact tokens/model/cost, and a `reduceMotion`-aware pulse. Hidden on a never-used panel; appears once a turn starts. Never shifts or steals focus from the input.
- Files: `ClaudeService.swift` (+`ClaudeUsage`, usage parsing), `DocumentInspectorView.swift` (per-session `usage`, `ContextStatusLine`).

## PRP #29 — Paste-to-Draft
Pasting (or dropping) a code snippet into an **empty untitled** document turns it into a real, named, syntax-highlighted, runnable draft with zero clicks. The capture is detected in `EditorTextViewController.textView(_:shouldChangeTextIn:replacementString:)` — a size gate (≥40 chars or a real multi-line insertion) excludes ordinary typing, and an empty/whitespace-only before-state restricts it to fresh captures — then handed to `Document.captureSnippetIfNeeded()` on the next runloop hop.
- **Auto-name** — `DraftNaming.slug(fromContent:)` (new, pure/Foundation) derives a Unix slug from the first non-shebang, non-blank line: lowercase, `[a-z0-9]` kept, everything else collapsed to single `-`, trimmed, capped at 60 on a `-` boundary, `"untitled"` fallback. Replaces the hard-coded `"untitled"` in `Document.draftTitle(for:)`, so the archive reads `fetch-the-user-profile-from-the-api`. The slug is recomputed each autosave tick but **unused after the first write** (the per-session `draftArchiveURL` is reused), so no rename churn.
- **Auto-detect language** — only while the syntax is still the auto default (untouched new-doc syntax / `None`, so a hand-picked language is never overridden): first the built-in shebang/`<?xml` detector (`SyntaxManager.settingName(documentName:"",content:)`), then `DraftLanguageGuesser.guess(content:)` (new, conservative content heuristic — Python/JS/TS/PHP/HTML/JSON/SQL/CSS/Go/Rust/C/C++/Java/Swift/YAML/Shell, returns `nil` when unsure).
- **Runner-ready** — `Document.draftRunURL()` flushes the snippet to the archive and returns that file URL; `DocumentWindowController.prepareAndAct` runs it from there for untitled scratch instead of forcing a Save. `SmartRunner.resolveAction` gained a `syntaxName:` fallback (`ScriptCatalog.commandsBySyntaxName`) so an extension-less `.draft` runs by its detected language even without a shebang. Fixed a latent bug where `perform(action:)` re-read the (nil) `fileURL` for `.run`, which would have silently dropped every untitled run — now the resolved URL is threaded through `perform(action:url:name:)`.
- **Premium feedback** — a brief, muted frosted toast (`RunnerHUD`, theme-accent tinted, spring-in + symbol bounce) confirms `"<Language> draft saved"` / `"Draft saved"`. Made one-shot via a content-hash guard in `captureSnippetIfNeeded()`, so the line-ending-normalization re-entry of `shouldChangeText` can't double-toast.
- Files: new `DraftNaming.swift`, `DraftLanguageGuesser.swift`; modified `Document.swift`, `EditorTextViewController.swift`, `DocumentWindowController.swift`, `SmartRunner.swift`.

## Menu-bar history — unified drafts + recents
The menu-bar status item's **Previous Files** section used to read only from `NSDocumentController.recentDocumentURLs`, so it was almost always empty: drafts you *create* never become macOS "recent documents" (they have no file URL and are silently saved into the draft archive, not registered as recents), so the only rows that ever appeared were files explicitly opened from disk. Reworked it into a real history.
- **Source merge** — `recentHistoryEntries()` combines the **draft archive** (`DraftManager.allDrafts()`, the on-disk `.draft` grep-friendly store = "files created/edited") with **macOS recents** (= "files opened"), de-duplicated by standardized URL, sorted **newest-first** (drafts by `modifiedAt`, recents by file content-modification date), capped to 15. Archive drafts are skipped from the recents pass via `DraftManager.isDraftURL` so they're never listed twice.
- **Async-safe** — the NSMenu builds synchronously but `allDrafts()` is async, so a `cachedDraftHistory` snapshot backs the menu; `refreshDraftHistory()` reloads it on a `@MainActor` task and rebuilds the menu. Prefetched once at launch and refreshed on every `menuNeedsUpdate` so freshly created drafts appear without waiting for the next open.
- **UI** — each row reopens its file via the existing `openRecentDocument` action; drafts show a `doc.text` glyph, opened files a `clock.arrow.circlepath` glyph; tooltip is the full path.
- All in `CodeDraft/Sources/Application/AppDelegate.swift` (`populateStatusMenu` history section + `HistoryEntry`/`recentHistoryEntries`/`refreshDraftHistory`).

## Clean shutdown on system logout / restart / shutdown
The app intentionally **stays alive in the menu bar** on `⌘Q` (`applicationShouldTerminate` returned `.terminateCancel` unless an explicit menu-bar Quit set `allowTermination`). That "stay-alive" cancel was also firing during a **system logout/restart/shutdown**, which macOS reports to the user as *"CodeDraft interrupted logout. To continue logging out, quit CodeDraft."* Now system-initiated termination is honored while normal `⌘Q` still hides to the menu bar.
- **Two detections (belt-and-suspenders)** — an `NSWorkspace.willPowerOffNotification` observer sets `allowTermination = true`; and `isSystemTermination` inspects the current Apple-event's `keyAEQuitReason` (the Carbon constant isn't exposed to Swift, so it uses the `'why?'` FourCharCode `0x7768_793F`) — present ⇒ a system quit.
- **Guard** — `applicationShouldTerminate` now returns `.terminateNow` when `allowTermination || isSystemTermination`, else closes windows and `.terminateCancel` (unchanged menu-bar behavior). Verified the stay-alive guard still cancels a scripted plain quit.
- **Sleep is unaffected** — macOS doesn't quit apps to sleep, so the dialog only ever appeared on logout/restart/shutdown, which are now all handled. `CodeDraft/Sources/Application/AppDelegate.swift`.

## Personal-data format highlighting (contacts / email / maps)
Added syntax coloring for the common Google/Apple personal-data export formats. New regex `.cotsyntax` grammars: **vCard** (`.vcf`, `.vcard` — contacts) modeled on iCalendar, and **Email** (`.eml`, `.mime` — RFC 822 / MIME messages: header names, addresses, content types, encodings, boundaries). **KML** and **GPX** (`.kml`, `.gpx` — Google Earth/Maps & GPS tracks) routed to the existing XML grammar. `.geojson` (→JSON) and `.ics` (→iCalendar) already shipped. `CodeDraft/Resources/Syntaxes/{vCard,Email}.cotsyntax`, XML `Info.json`, regenerated `SyntaxMap.json`.

## GraphQL syntax highlighting
Added a regex `.cotsyntax` grammar for GraphQL (`.graphql`, `.gql`, `.graphqls`) — colors operation/definition keywords, built-in scalars, `$variables`, `@directives`, numbers, `#` comments, and `"`/`"""` strings. Covers Shopify extension development (Functions input/run queries, Admin & Storefront API) and Magento 2's GraphQL API — the only language those stacks need that wasn't already highlighted (Liquid, PHP/`.phtml`, XML, TS/JS/Rust/TOML already shipped). `CodeDraft/Resources/Syntaxes/GraphQL.cotsyntax`.

## PRP #23 — Smart Open & Run
Toolbar play button routes by file type instead of failing silently: scripts (`.py`/`.sh`/`.mjs`/… or any `#!` shebang) run in a terminal with the interpreter auto-detected (zero config); office/extracted docs reopen the original in their native app; everything else opens in the system-default app (HTML→browser), or reveals in Finder if CodeDraft is the default. Always saves first; always shows a frosted HUD or error sheet. `SmartRunner.swift`, `RunnerHUD.swift`, hardened `RunnerLauncher` (login shell sources rc so PATH resolves).
> commits: `54f170d`, `8159f59`

## PRP #22 — Grammar Trim
Dropped the SQL, Scala, LaTeX, Kotlin, C#, and Ruby tree-sitter grammars (Package.swift deps + products + `.cotsyntax`), shrinking the release binary by ~34 MB (SQL alone was 13 MB). 16 grammars remain. Also dropped dead completion data and repaired the package tests.
> commits: `4da9c22`, `30e22b4`, `d4d8d83`

## PRP #20 — AI Chat Panel
Claude chat panel in the inspector (first tab), backed by the local `claude` CLI run as a subprocess. `ClaudeService.swift`. (Local build disables the App Sandbox so the subprocess can spawn.)
> commits: `5f25fe2`, `e5af5c3`, `46f599a`

## PRP #19 — Find & Replace Upgrade
⌘D multi-cursor (next occurrence) + ⌘⇧L (all occurrences); history dropdown; find across all open documents; case-preserving replace; safe Replace-All with a live count and one-step undo; theme-accent toggles; keeps clear of the minimap.
> commits: `36c283b`, `bd6c244`, `bc230db`, `3693504`, `1073a57`

## PRP #16 — Minimap
VS Code-style scaled document overview on the right edge; on by default, toggle in Settings → Window. Vertical scrollbar hidden when shown.
> commits: `930dfd5`, `8f5d96b`

## PRP #7 — Themes (dark-only)
Removed all 13 stock CotEditor themes; ship 12 dark variants in four families (Black Magic Forest, Future Neon, LSD Harmonic, Sand and Sun), all on a single dark background. Default: LSD Harmonic — Aurora.
> commit: `7ba50e2`

## PRP #6 — App icon (bordered gradient)
Layered `.icon`: full-bleed gradient with a slim gradient border ring and the C+dots mark knocked out. Per-build random gradient (`icon_random_gradient.py`); border thinned ~75%. Tooling: `icon_build.py`, `icon_bg.py`, `icon_svg.py`. Companion `icon_marks.py` / `icon_marks_d1.py` generate golden-ratio mark galleries (incl. a D1 mark for MyD1).
> commits: `9efbaaa`, `b636edf`

## Lint cleanup / code reduction
Stripped legacy features and dead code (~2.8k LOC) and removed the bundled CotEditor help book (~7.5 MB). Includes the Print subsystem, Scripts/AppleScript, Multiple Replace, the legacy Find panel, the regex reference, and the navigation bar.
> commits: `0cb5c9c`, `02ca39b`, `dfb65fb`, `a1d7837`, `c39c8a5`, `d3e6ddb`

## Fixes — launch & drop stability
- Two debug-only crashes during document state restoration: the line-ending/encoding alerts trapped when `windowForSheet` was nil; `MinimapView.deinit` triggered first-time init of `lazy` debouncers on a deallocating view. > commit: `44149b9`
- Status-bar file drop re-read the pasteboard on every hover event, re-materializing promised files and ballooning memory; now reads once and caches, with an in-flight open guard + `os_log` instrumentation (`category: "drop"`). > commit: `bae95d4`

## Housekeeping
Cleaned all timestamped `CodeDraft-<hash>-<timestamp>.app` build archives and purged their stale LaunchServices "Open With" registrations (rebuilt the LS database).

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
