# PRP P02 — Project mode

**Section:** Two modes  ·  **CoreNG status:** MISSING (difficulty 5/5)

## 1. What it is (user-facing)

A full file tree. When you unzip an archive, unpack an `.app`, or open a folder, CodeDraft shows the whole file tree in the right column so you can jump between files. Entered automatically. Draft features are **OFF** here because you're editing real files on disk.

Behavioral contract:
- Open/drop a **folder** (or an extracted bundle/archive) → a window appears with a **file-tree sidebar** and the focus file open in the editor.
- Clicking a tree node **swaps the open file inside the same window** — it does not spawn a new window per file.
- Every file in a project is real on disk → **all draft tooling is suppressed** (no archive, no auto-naming, no auto-tags). This is the explicit OFF state P01 step 6 guarantees.

## 2. Legacy (v1) implementation

v1 has a full second NSDocument subclass dedicated to directories.

- `CodeDraft/Sources/Document/DirectoryDocument.swift` — `final class DirectoryDocument: NSDocument`
  - `fileNode: FileNode?` (line 44) — root of the on-disk tree.
  - `currentDocument: DataDocument?` (45), `documents: [DataDocument]` (53), `documentHistory` (46) — the set of files opened inside the project + nav history.
  - `makeWindowControllers()` (136) → `addWindowController(DocumentWindowController(directoryDocument: self))` (138) — **one window controller for the whole project.**
  - `openDocument(at:asPlainText:prefersOriginal:recordsHistory:)` (307) — opens a file **into the existing window** (the file-swap primitive).
  - `openInWindow(at node:)` (680), `openedDocument(at node:)` (291) — node → document resolution.
  - Tree mutation: `addFile` (396), `addFolder` (430), `renameItem` (464), `moveItem` (508), `copyItem` (526), `duplicateItem` (560), `trashItem` (597).
- `CodeDraft/Sources/Document Window/Sidebar/FileBrowserViewController.swift` — `final class FileBrowserViewController` (36): `NSOutlineView` (40) tree, drag/drop of `.fileURL` (201), double-click open (85), context menu (254), search filter (`FileBrowserSearch`, 132).
- `CodeDraft/Sources/Document Window/Sidebar/SidebarViewController.swift`, `FolderFindView.swift` (folder-wide find), `FileBrowserViewController+QuickLook.swift`.
- `CodeDraft/Sources/Document Window/WindowContentViewController.swift` — `NSSplitViewController`; `sidebarViewItem = NSSplitViewItem(sidebarWithViewController:)` (96), `showFileBrowser(_:)`, persisted collapse state.
- `CodeDraft/Sources/Document Window/DocumentWindowController.swift`
  - `@objc dynamic weak var fileDocument: DataDocument?` (55) with `didSet → updateDocument(...)` (59) — **the file-swap seam**: assigning a new `fileDocument` re-points the content view at the new file without a new window.
  - `init(directoryDocument:)`, `var directoryDocument` (67), subtitle = current file (241).
- `CodeDraft/Sources/Document/DocumentController.swift` — `openDocument(withContentsOf:)` (92): if `url.isDirectory` (102) → routes to `DirectoryDocument` via `super.openDocument(...)`. `openBinaryFile` (455+) extracts an archive/bundle into `.extracted/` and opens **that folder** as a `DirectoryDocument`, then opens the focus file inside it (489–498).

**The hard part v1 already solved:** one window, swap the content document via `fileDocument` setter; the directory NSDocument owns the tree and the child documents.

## 3. Current state in CoreNG

Project mode is **absent**. The pieces it would build on do not exist; the sidebar is a stub and folders are rejected.

- `CoreNG/Editor/Sources/AppShell/OpenCoordinator.swift`
  - `open(url:)` (line 12): if the URL is a directory it **beeps and returns** (lines 15–18 — `"Folders aren't openable as text (project/folder mode is not built yet)"`). No directory path at all.
  - One-window-one-file model: `controllers: Set<EditorWindowController>`, `openDirectly` makes a new `EditorWindowController.forFile(url:)` per file. No notion of "files inside one project window."
- `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift` — `fileURL: URL?` is a single immutable-ish file per window; `loadContent(url:)` (105) loads exactly one file and builds one surface. There is `splitVC: NSSplitViewController?` + `leftPanel: SidePanelViewController?` + `leftItem` (33–35) scaffolding for a docked left sidebar, but it is wired for the inspector/navigator-label use, not a tree. **No file-swap-inside-window primitive** (no `fileDocument`-style setter; loading a new file means a new window).
- `CoreNG/Editor/Sources/AppShell/SidePanelViewController.swift` — single-doc **label stub**. `setNavigatorItem(symbol:text:)` shows ONE SF-symbol + label row; `setInspectorRows` shows key/value pairs. It is an `NSStackView`, **not an `NSOutlineView`**; it cannot render or navigate a tree.
- No `DirectoryDocument`, no `FileNode`, no directory model, no NSDocument at all (CoreNG manages windows via `OpenCoordinator`, not `NSDocumentController`).
- Extraction exists (`Features/Extraction/ExtractionFeature.swift`, `OfficeExtractor`, `BinaryProbe`) and routes through `OpenRouter` (`OpenCoordinator.open` → `ctx.openRouter.route`), but it can only return `.openText` / `.openTransformed` (a single temp file) / `.handled` — **there is no `.openFolder` outcome**, so an unpacked archive cannot present its tree.

**Net:** the editor core fundamentally lacks (a) a directory/tree model, (b) a tree sidebar view, and (c) the "swap the open file inside one window" primitive. (a)+(c) are the difficulty-5 work.

## 4. Implementation plan to parity

Build the missing core capability (swap-file-in-window + tree model), then a tree sidebar, then route folders/extraction into it. Named against the HostKit seams.

1. **Tree model (FileKit).** Add a `FileNode` (url, isDirectory, lazily-loaded children, parent) plus a `ProjectModel` that holds the root node and the currently-focused child URL. Pure model, no UI. Mirror v1 `FileNode`/`DirectoryDocument` mutation surface (`addFile`/`addFolder`/`rename`/`move`/`trash`) but only what parity needs first (read + navigate); defer mutation.

2. **File-swap primitive inside `EditorWindowController`** (the keystone). Refactor `loadContent(url:)` so the *surface* can be torn down and rebuilt for a new URL **without** creating a new window: add `func showFile(_ url: URL)` that re-runs the open pipeline (`FileService.open` → `Profiler` → `SurfaceRouter` → new surface) and re-mounts it into the existing split view's editor pane. This is CoreNG's equivalent of v1's `fileDocument` setter. Re-fire per-document feature wiring carefully (see step 6).
   - Seam: DocumentLifecycle — emit `willClose`/`didOpen` appropriately on swap so per-file features (e.g. find) reset; or keep one `DocumentContext` per project window and add a `didSwapFile` lifecycle event.

3. **Tree sidebar view.** Replace/extend `SidePanelViewController` with an `NSOutlineView`-backed navigator (`ProjectNavigatorViewController`) bound to `ProjectModel`: data source/delegate, double/single-click → `windowController.showFile(node.url)`, file-icon cells, optional filter field (parity with v1 `FileBrowserSearch`). Mount it as the `leftItem` sidebar split item already scaffolded in `EditorWindowController` (lines 33–35) via the **WindowSurfaces** seam.

4. **Project-window factory.** Add `EditorWindowController.forProject(root: URL, focus: URL?)` and `OpenCoordinator.openFolder(_:)`. In `OpenCoordinator.open(url:)` replace the beep (lines 15–18) with: build a `ProjectModel(root:)`, create a project window, show the focus file (or first file) via `showFile`. Keep a single window per root in `controllers` (dedupe by root, like the existing `fileURL` dedupe at line 19).

5. **Route extraction/archives into project mode (OpenRouter / OpenInterceptor).** Add an `OpenOutcome.openFolder(root:focus:)` case to the OpenRouter seam (`HostKit/OpenRouter.swift`). Have `ExtractionFeature` return `.openFolder` for archives/bundles/`.app` (it already unpacks to a temp dir) instead of `.openTransformed`. `OpenCoordinator.open` handles `.openFolder` by calling `openFolder`.

6. **Mode = project ⇒ draft features OFF (P01 contract).** When a window is a project window, every file shown through it must report `mode == .project` (or `.file`) from `FeatureDocumentInfo` (P01 step 1/2), even for a brand-new unsaved file in the tree. AppShell sets `mode = .project` in the info closure for project windows so `DraftsFeature`/`PasteToDraft`/`SemanticFeature` early-return. This is the explicit "draft features OFF here" behavior.
   - Seam: TextChangeStream + DecorationStore are re-pointed at the newly-shown surface on each `showFile` swap so per-file features (find results, change markers, minimap) follow the active file.

7. **Status + commands.** StatusContributions: show project root / current file path. CommandRegistry: "Reveal in Navigator", "Close File" (within project), folder-wide find (port `FolderFindView` later as a follow-up — not parity-critical for v1's basic tree).

**Sequencing:** steps 1–3 unblock everything; step 2 is the genuinely hard, difficulty-5 piece (swap file in one window — the core was built one-window-one-file). Steps 4–6 are wiring once the primitive exists.

## 5. Test scenarios

1. Drop a folder onto the app (or File ▸ Open a folder) → a window opens with a file tree in the left/right column and a focus file in the editor. (No beep — the regression in `OpenCoordinator.open` is gone.)
2. Click another node in the tree → the editor swaps to that file **in the same window** (no new window appears; window count unchanged).
3. Click back to the first file → it reopens with its prior content (and ideally scroll position).
4. Open a real file inside the project, edit it, wait → NO draft archive file is created and no auto-tags appear (draft tools OFF — verify against the draft archive dir count).
5. Open ⌘⇧K Draft Search → project files are NOT listed as drafts.
6. Drop a `.zip` / unpack an `.app` → it extracts and opens as a project tree with the focus file selected (extraction → `.openFolder`).
7. Open the same folder twice → the existing project window comes forward; a duplicate is not created.
8. Switch between three files via the tree quickly → no surface leaks / no stale find-results or change-markers from the previous file (per-file seams re-pointed on swap).
9. Close the project window → all child surfaces tear down cleanly (no leaked watchers/tasks).
