# CoreNG Feature-Port Status

**Method.** v1 = our CotEditor fork; everything authored AFTER the squashed fork baseline `3ee8139` is our work, enumerated via `git diff --diff-filter=A --name-only 3ee8139..HEAD` (net-new) and `git diff --stat 3ee8139..HEAD` (heavily-modified upstream files). v2 = the clean-room core under `CoreNG/Editor/Sources/` (SwiftPM modules + `Features/<Name>/`, registered in `Features/FeatureBootstrap.swift`, 15 features). Each feature below was **code-verified** by reading the real v1 source and the real v2 implementation — not inferred from filenames. Difficulty (1 trivial – 5 hardest) is grounded in the HostKit seams the core already exposes: `DocumentLifecycle`, `WindowSurfaces`, `DecorationStore`, `CommandRegistry`, `TextChangeStream`, `StatusContributions`, `ThemeProvider`, `OpenRouter`.

## Summary

| Status | Count |
|--------|-------|
| **PORTED** | 18 |
| **PARTIAL** | 8 |
| **MISSING** | 7 |

Note: "Project/folder mode (directory navigator)" is **inherited upstream** (CotEditor `DirectoryDocument`/`FileBrowserViewController`, NOT in our authored delta) and is listed separately as MISSING-in-core because the user named it.

---

## PORTED (present, plausibly at parity)

| Feature | v1 source | core evidence |
|---|---|---|
| Draft autosave / archive store | `Models/DraftManager.swift` | `Features/Drafts/DraftStore.swift`, `DraftsFeature.swift` (lifecycle autosaveTick / willClose) |
| Silent close (auto-archive, no modal) | `Document.swift` (silent-close path) | `Features/Drafts/DraftsFeature.swift` via `DocumentLifecycle .willClose` |
| Draft naming (content → Unix slug) | `Models/DraftNaming.swift` | `Features/Drafts/DraftNaming.swift` |
| Advanced/ensemble draft search | `Models/DraftManager.swift`, `Models/Draft/DraftTokenizer.swift` | `Features/DraftSearch/DraftSearchEngine.swift` (multi-signal ranking) |
| Draft Search Panel (⌘⇧K) + preview | `Panels/Draft Search/DraftSearchView.swift`, `DraftPreviewPane.swift` | `Features/DraftSearch/DraftSearchPanel.swift`, `DraftSearchPanelController.swift` |
| Paste-to-Draft (detect + name + save) | `Models/DraftLanguageGuesser.swift`, `EditorTextViewController.swift` | `Features/PasteToDraft/PasteToDraftFeature.swift`, `DraftLanguageGuesser.swift`, `SnippetCapture.swift` |
| Semantic memory + auto-tags | `Models/DraftManager.swift` (embedding signal) | `Features/SemanticMemory/EmbeddingIndex.swift` (real `NLEmbedding.sentenceEmbedding`), `AutoTagger.swift`, `SemanticFeature.swift` |
| Snippet runner (route shebang→ext→syntax, save-first) | `Document/SmartRunner.swift`, `ProcessRunner.swift`, `RunnerHUD.swift` | `Features/Runner/NGSmartRunner.swift`, `RunService.swift`, `RunnerFeature.swift` (`run.play`, ⌘R) |
| Runner terminal-choice (Terminal/iTerm/Ghostty/Auto) | runner settings | `Features/Runner/RunnerSettings.swift` `TerminalChoice` (4 cases + `.automatic` resolution) |
| AI Chat panel (Claude CLI, stream, per-tab) | `Inspector/ClaudeService.swift`, `DocumentInspectorView.swift`, `ChatHistoryStore.swift`, `ChatInputTextView.swift`, `ChatMessageContent.swift`, `DisclaimedProcess.swift` | `Features/Chat/ChatFeature.swift` (mounts `ChatView` in `.inspector`), `ClaudeService.swift`, `ChatHistoryStore.swift`, `ChatInputTextView.swift`, `ChatMessageContent.swift` |
| Office/Binary extraction (docx/xlsx/pptx/odf/pdf) | `Application/ExtractionHUD.swift` + extraction logic | `Features/Extraction/OfficeExtractor.swift` (481 lines, all formats + PDF), `BinaryProbe.swift`, `ExtractionFeature.swift` |
| Reformat code (prettier/clang/php-cs/native, 1-undo) | `Document/CodeFormatter.swift`, `FormatterTool.swift`, `EditorTextView+Formatting.swift` | `Features/Reformat/ReformatRouter.swift`, `ExternalFormatter.swift`, `ReformatFeature.swift` (applyEdit single-undo) |
| Change markers (gutter + inline + border, revert, AI-only via provenance) | `Text View/ChangeTracker.swift`, `EditorTextView+ChangeMarkers.swift`, `ChangeMarkerRevertView.swift` | `Features/ChangeMarkers/ChangeMarkersFeature.swift` (TextChangeStream `.provenance` gating, DecorationStore runs, `revert` single-undo) |
| Minimap | `Text View/MinimapView.swift` | `Features/Minimap/MinimapFeature.swift` (thumbRect, scroll-to-fraction, ⌘-toggle) |
| Find bar + Replace-All (safe, single-undo) + multi-cursor | `Text Finder/TextFinder.swift`, `FindBarView.swift`, `EditorTextView+SelectOccurrence.swift` | `Features/Find/FindFeature.swift` (match decorations, Replace-All one undo), `FindMulti/FindMultiFeature.swift` (⌘D add-next, compound undo) |
| Find history (MRU) | find history in TextFinder | `Features/FindMulti/FindMultiFeature.swift` `FindHistoryStore` |
| Find results list (navigable) | Text Finder results | `Features/FindResults/FindResultsFeature.swift` (clickable rows, navigate-to-range) |
| Editor grid (graph-paper) | grid in EditorTextView | `Features/Grid/EditorGridFeature.swift` (GridOverlayView, ⌘-toggle) |
| Favorites (pin files, status menu) | favorites status-menu code | `Features/Favorites/FavoritesFeature.swift`, `FavoritesStore.swift` (StatusContributions section) |
| Recents/History menu | recent docs | `AppShell/RecentFilesStore.swift` surfaced in `StatusItemController.swift` `recentsItem()` |
| Drop-onto-status-icon to open | dock/status drop | `AppShell/StatusDropView.swift` wired to status button in `StatusItemController.swift` |
| Custom 12 immersive dark themes | `Resources/Themes/*.cottheme` (12), `Setting Managers/ThemeManager.swift` | `Features/Themes/ThemeStore.swift` (12 `ThemeVariant` in-code) + HostKit `ThemeProvider` |
| Global hotkey (summon) | `Application/GlobalHotKey.swift` | `AppShell/Palette/HotKeyRegistrar.swift` (`CarbonHotKeyRegistrar`, ⌘⇧Space) |

---

## PARTIAL (present but thinner / not wired)

| Feature | v1 source | core status / evidence | difficulty | note |
|---|---|---|---|---|
| Status-bar **indent** picker (reflows document) | `Content View/StatusBar.swift` | `AppShell/StatusStripView.swift` shows pos/enc/eol/lang **labels only**; no indent control anywhere (`rg indent` empty) | **4** | Needs a clickable `StatusStripChip` + an EditKit reflow/re-indent op; StatusContributions gives the chip slot but the reflow edit must be built. |
| Status-bar **encoding** picker (interactive) | `Content View/StatusBar.swift` | `StatusStripView` encoding is a display label from `OpenMetadata`; no menu/re-open-with-encoding action | **3** | FileKit `TextEncoding`/`EncodingDetector` exist; wire a chip menu → re-decode/save. Mostly UI + FileService glue. |
| Status-bar **line-ending** picker (interactive) | `Content View/StatusBar.swift` | `StatusStripView` EOL is a display label; no convert action | **2** | FileKit `LineEnding` already models CR/LF/CRLF; add chip menu + a buffer normalize pass. |
| Case-preserving replace | `Packages/EditorCore/Sources/TextFind/TextFind+CasePreserving.swift` | not found in `Features/Find` or `SearchKit` (`rg preserveCase` empty) | **2** | Pure string transform on the matched range before applying the edit; drops into FindFeature.replaceAll. |
| Find pulse (animated match highlight) | `Text View/EditorTextView+FindPulse.swift` | FindFeature paints static match decorations via DecorationStore; no transient pulse animation | **2** | DecorationStore + a timed `background` decoration; low risk, purely cosmetic. |
| Runner: **seed starter runners** on first launch | runner settings (first-launch seed) | `Features/Runner/NGScriptCatalog.swift` has no seed/first-launch install (`rg seed/starter` empty) | **1** | Ship default catalog entries + a one-time UserDefaults flag; no seam work. |
| Agentic chat ↔ change-markers integration / visible tool activity | `Inspector/ClaudeService.swift` + `ChangeTracker` | Chat and ChangeMarkers both ported, but Chat applies edits with `.programmatic` provenance tag wiring unverified end-to-end; tool-activity surfacing thinner than v1 DocumentInspectorView | **3** | Both seams exist (TextChangeStream provenance + DecorationStore); needs the Chat edit path to tag edits so ChangeMarkers picks them up + a tool-activity view. |
| Drop onto **Dock / menu-bar app icon** (Finder/dock open) | dock/Finder open hooks in `Application/AppDelegate.swift` | only the *status-bar* status-item handles drops; `AppShell/AppDelegate.swift` has no `application(_:open:)`/`openFiles` handler (`rg openFile` empty) — Finder/dock-icon opens not handled | **2** | Implement `NSApplicationDelegate.application(_:open:)` routing through `OpenRouter`; small, well-supported seam. |

---

## MISSING (no equivalent in core)

| Feature | v1 source to port | core status | difficulty | note |
|---|---|---|---|---|
| **Plugins subsystem** (JSON-RPC host, consent, grants, manifest, process sandbox) | `Sources/Plugins/JSONRPC.swift`, `PluginConnection.swift`, `PluginConsentView.swift`, `PluginGrants.swift`, `PluginHost.swift`, `PluginManager.swift`, `PluginManifest.swift`, `PluginProcess.swift` | nothing (`rg plugin/jsonrpc/manifest/consent` empty); `AppShell/DemoAddon.swift` is an in-process demo of the *feature* protocol, not a plugin host | **5** | Largest subsystem (~8 files, subprocess + JSON-RPC + consent UI + capability grants). No existing seam; would need a new HostKit capability boundary. |
| **Markdown preview** | `Content View/MarkdownPreviewView.swift` | no preview view in core (only incidental "markdown" mentions in language guesser/reformat) | **3** | Render markdown → mount a Web/AttributedString view via `WindowSurfaces.mount(in:)`; self-contained, seam exists. |
| **Git object reader** (read `.git/objects` blobs/zlib) | `Document/GitObjectReader.swift` | no git/zlib/inflate code in core | **3** | Standalone FileKit-style decoder + an open-path hook; moderate, no editor-state coupling. |
| **Last-cursor-position restore** | `Document/Document+LastPosition.swift` | no saved-selection/cursor-restore in core | **2** | Persist selection per-URL; restore on `DocumentLifecycle .didOpen` and write on `.willClose`. Seam is ready; just storage + two hooks. |
| **Window drag-and-drop to OPEN a file** (drop on editor opens, not paste path) | drop-open in `EditorTextView`/`DocumentViewController` | core editor surface has no `registerForDraggedTypes`/`performDragOperation` (only the status item does) | **3** | Add a drag-accepting view over the editing surface routing URLs to `OpenRouter`; must not collide with text-paste DnD. |
| **Hot corner** (pointer-to-corner summon) | `Application/HotCornerWatcher.swift` | no hot-corner watcher in core (global hotkey IS ported) | **2** | Global mouse-move monitor + corner hit-test calling the same summon action as the hotkey. Independent of editor seams. |
| **Project / folder mode** (directory navigator / file-tree sidebar / folder find) — *inherited upstream, user-named* | `Document Window/Sidebar/FileBrowserViewController.swift`, `FolderFindView.swift`, `SidebarViewController.swift`, upstream `DirectoryDocument` | no directory document / file-tree sidebar in core | **5** | A whole document-class + sidebar navigator + folder-wide find; large, cross-cuts DocumentLifecycle/WindowSurfaces and a new directory model. |

---

## Biggest gaps, recommended order

1. **Last-cursor-position restore (2)** — trivial seam work (`DocumentLifecycle` didOpen/willClose), high daily value.
2. **Dock/Finder-icon open (2)** + **window drag-to-open (3)** — close the "open a file by dropping/double-clicking" parity hole; both route through `OpenRouter`.
3. **Status-bar interactive pickers — EOL (2) → encoding (3) → indent (4)** — escalating effort; EOL/encoding lean on existing FileKit types, indent needs a real reflow op.
4. **Case-preserving replace (2) + find pulse (2) + seed runners (1)** — cheap polish that closes obvious find/runner gaps.
5. **Markdown preview (3)** and **git object reader (3)** — self-contained, mountable via `WindowSurfaces`.
6. **Hot corner (2)** — small, pairs with the already-ported global hotkey.
7. **Agentic chat ↔ change-markers wiring (3)** — make AI edits show as revertible change runs end-to-end.
8. **Plugins subsystem (5)** and **Project/folder mode (5)** — the two largest efforts; defer unless prioritized, each is effectively its own port wave.
