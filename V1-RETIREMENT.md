# V1 Retirement — deleting the legacy CotEditor fork

**Goal:** delete the v1 (legacy) app entirely once v2 (CoreNG) reaches feature parity.
This document records **what v1 is**, **why we're removing it**, **what still blocks
deletion** (features not yet ported), and the **retirement sequence**.

---

## The two apps

| | **v1 — LEGACY** | **v2 — CoreNG** |
|---|---|---|
| Location | `CodeDraft/CodeDraft/` + `CodeDraft/Packages/` | `CoreNG/Editor/` |
| Lineage | fork of **CotEditor** (TextKit / NSDocument core) | **clean-room**, no CotEditor dependency, performance-first |
| Build | `./build_app.sh` (xcodebuild) → `./CodeDraft.app` | `cd CoreNG && make app` (swift build) → `./CoreNG/CodeDraft.app` |
| Package mgr | Xcode project (`CodeDraft.xcodeproj`) | SwiftPM |
| Status | currently shipping | feature-port in progress → intended replacement |

Both ship as **CodeDraft** — same product identity, two different cores.

---

## Why delete v1

- **It's the whole reason v2 exists.** v2 was built to escape the CotEditor-derived
  core; keeping v1 around defeats the purpose.
- **Dual maintenance tax.** Two apps, two build scripts, two source trees — every change
  risks being made in the wrong one, and bug fixes have to be mirrored.
- **CotEditor lineage baggage.** v1 carries upstream's TextKit/NSDocument architecture and
  complexity; v2's core is purpose-built and faster (huge-file tiers, virtualized rendering).
- **v1's tests don't even build** — the app module is `CodeDraft` but ~35 files under
  `Tests/` still `import CotEditor`; `xcodebuild test` fails outright. The test suite is
  effectively dead weight.
- **Naming-split friction.** v1 keeps the upstream `CotEditor` Xcode target/scheme name for
  merge-friction reasons — a permanent papercut that disappears when v1 does.
- **v2 is the future roadmap.** PRP Wave 4 (PRP 48) is explicitly *"package CoreNG as
  CodeDraft.app, parity pass, flip default, retire old core."* This doc is that retirement.

---

## VERDICT — v1 is not yet close to deletable; a second, deeper audit found real surface area

Initial audit (2026-07-04) read v2 as ~40% ported; the owner's product decisions (below)
retired most of the *apparent* blockers by choice, and a first code re-check corrected one
wrong item (Semantic auto-tags). That earlier pass concluded "a short backlog, not a wall of
missing subsystems." **A second, much more thorough audit (2026-07-04, same day, 5 parallel
agents covering every v1 source directory + all 3 legacy packages) found this was optimistic** —
project file-tree manipulation, an entire outline/jump-to-symbol subsystem, several
data-safety-adjacent gaps (sleep/power-off flush), and ~2 dozen smaller editing/discoverability
items have no v2 equivalent at all. See **"Full parity audit (2026-07-04, second pass)"** below
for the complete, tiered list. v1 stays until that list is triaged and cleared, not just the
original short one.

### Owner decisions (2026-07-04) — these remove most "blockers"

- **AI Chat → DROPPED.** Won't ship in this app (deliberately not competing with heavier
  code editors on AI). Leave `ChatFeature` parked; delete v1's chat with the rest.
- **Settings depth (10 panes / keybinding editor / modes) → DROPPED.** Not wanted.
- **Text encoding / line-endings → SIMPLIFY, don't port.** Fixed policy: **always UTF-8 +
  LF**, auto-convert CRLF→LF on open, write LF on save. A small behavior, not a subsystem.
- **Indentation ops → BACKLOG (minor).**
- **Project / folder mode → partial correction, re-opened.** v2 **already** opens a directory
  as a browsable file-tree sidebar (`OpenCoordinator.swift:13-15` → `openFolder` →
  `showNavigator(root:)`, `FileTreeViewController`) — the earlier "folder drop just beeps" came
  from the stale README, not the code, and *viewing* a project is genuinely not a gap. **But**
  the 2026-07-04 full parity audit (below) found v1's file-tree **manipulation** ops (new
  file/folder, rename, move, copy, duplicate, trash — `Document/DirectoryDocument.swift:396-639`)
  have **no v2 equivalent at all**: `FileTreeViewController`'s context menu only has Show
  Hidden/Icon style/Refresh/Reveal. This is a real, non-cosmetic gap — see the audit section.
- **Syntax breadth → EASY, downgrade.** Adding a language = one table row in `Language.swift`
  (baseline strings/comments/numbers is automatic). "81 vs 6" is grammar *depth*, not language
  support; deepen incrementally (reuse C/generic lexers, add keyword sets, or tree-sitter/PRP 17).

## What actually remains before deleting v1

### 🟠 Editing conveniences to port (backlog — none are showstoppers)

Status as of 2026-07-04 (see **Session log** below for detail):

- **Commenting** (toggle) — ✅ ported (`Features/Commenting/CommentingFeature.swift`, ⌘/).
- **Line ops** (move/dup/delete/join/sort/trim) — ✅ ported (`Features/LineOps/LineOpsFeature.swift`).
- **Snippets** — ✅ ported, scope corrected: v1 has a full user-defined library + placeholder
  tokens + multi-cursor expansion, not a single fixed string (`Features/Snippets/`).
- **Surround selection** — ✅ ported (`Features/SurroundSelection/SurroundSelectionFeature.swift`).
- **Go to Line** — ✅ ported (`Features/GoToLine/GoToLineFeature.swift`, ⌥⌘L).
- **Indentation** — already done, not a gap (see Owner decisions above).
- **Code completion** — correction: **doesn't exist in v1 either.** Nothing to port; removed
  from scope entirely.
- **Encoding policy** — correction: already built in v2, not a TODO (`FileKit/LineEnding.swift`,
  8 encodings, 3 line-endings, auto-detect + normalize-to-LF on open).
- **Syntax depth** — correction: v2 already exceeds v1 (79 languages / 306 extensions / 12
  lexers / 15 keyword sets vs. v1's handful of `.cotsyntax` bundles found in test fixtures).

### 🟡 Partials to finish (already in v2, below parity)

- ~~Change markers display~~ — **Change Markers (PRP 28) removed entirely, 2026-07-05**
  (owner: won't run AI-driven editing in this app, so AI-edit provenance highlighting has no
  use case here). Deleted `Features/ChangeMarkers/ChangeMarkersFeature.swift`,
  `HostKit/Decoration.swift`, `RenderKit/DecorationTypes.swift`, `RenderKit/DecorationDraw.swift`,
  `RenderKit/ViewportDecorations.swift`, and the `DecorationAdapter`/`DecorationClickRecognizer`
  placeholder classes — the whole `DecorationStore` subsystem, not just this one consumer.
  Find/Replace was never affected (its own independent seam, see below) —
  `Features/FindResults/FindResultsFeature.swift`'s unrelated decoration use (a result-row
  click flash) was swapped for the existing `scrollToByteRange` seam instead, which actually
  fixes a real bug found along the way: clicking a Find Results row previously did nothing.
- **Reformat** language formatters, **semantic auto-tags** surfacing, huge-file tier still
  read-only (by design for now). (Minimap moved out of this list 2026-07-04 — see below, it's
  much further along than "partial" implies; only per-token color remains.)

### ⚪ Deliberately-cut / decide-per-item (likely just delete with v1)

- Plugin system (JSON-RPC, ~1,832 LOC), Touch Bar (~415 LOC), global hotkey + hot-corner
  (~185 LOC), Character Inspector (~306 LOC), last-cursor-restore / document history
  (~250 LOC), folder-wide find (~738 LOC). All confirmed present in v1, absent from v2
  (~3,700 LOC total). Sign-off tracked one line each in the task backlog (#14–19) —
  awaiting explicit per-item confirmation, not yet dropped.

### 🟡 Present in v2 but partial (works, not at v1 parity)

- **Find/Replace** — fully shipped (2026-07-04): overlay bar, multi-cursor, highlight-all
  with distinct current match, next/prev nav, replace + replace-all, case-preserving replace,
  in-selection scope, minimap match markers, themed capsule UI, status-island metrics. Never
  gated on `DecorationStore` (removed 2026-07-05, see above) — always its own independent
  seam. Remaining gap vs. v1: no ⌘G-history dropdown.
- ~~Change markers (PRP 28)~~ — **removed entirely 2026-07-05**, not fixed. See the note above
  (🟡 Partials to finish) for what was deleted and why.
- **Minimap** — far more done than a one-liner suggests (verified 2026-07-04 against
  `Features/Minimap/MinimapFeature.swift` + full git history, no unmerged work hiding
  elsewhere): faithful port of colored line blocks + viewport indicator + click/drag (P14),
  legacy-parity gates, hides the editor's own scrollbar, dark/light appearance fixes,
  Find/Replace match markers on the strip (with an alignment fix), and **code-aware outline
  labels** — headings, MARK comments, per-language entry-point anchors. The one real gap left:
  it still renders **flat per-line color blocks**, not **per-token syntax color** — `HighlightKit`
  is imported in the file but never called from the draw path (`MinimapNSView.draw()`,
  `~line 500-555`); line geometry comes from plain string ops (`reloadLineData()`), not the
  tokenizer. Everything else about the feature is at or beyond v1 parity.
- **Reformat** — router + spine done; ~6 language formatters missing.
- **Semantic auto-tags** (P05) — Correction (2026-07-04): this is already fully wired, not a
  gap. `AutoTagger.extractTags()` → `SemanticFeature` persists via `DraftStore.saveTags()`
  (a `.draft.tags` sidecar file) → read back into `DraftEntry.tags` → used in
  `DraftSearchEngine`'s scoring → rendered as accent-colored capsule chips (up to 3) in
  `DraftSearchPanel.swift:423`. Traced the full call chain live; nothing left to do here.
- **Huge-file `LargeTextView` tier** — ships but **read-only** (edit/undo/find are no-ops, no
  highlighting) — by design for now.

### 🟢 v2 already *surpasses* v1 (don't lose these when collapsing)

- Performance core (mmap + piece-table + policy-routed render tiers, chunked search).
- Huge-file `LargeTextView` tier (this session).
- Hex ⇄ picture live preview (P29), editor grid (P15), 12 themes with window tint + accent.

---

## Full parity audit (2026-07-04, second pass)

5 agents, one per v1 area (Document Window/Text Finder, Panels/Settings,
Application/Models/Scanners/Utilities, Document/Plugins, Packages), each cross-checked against
every doc above before reporting — so everything here is confirmed **not** already tracked.
Tiered by how much it'd actually be missed, not by file size.

### 🔴 Data safety (do first, small)

- **Sleep/power-off draft-flush hooks — DONE (2026-07-05).** `AppDelegate.swift` now listens
  for `NSWorkspace.willSleepNotification`/`willPowerOffNotification` and calls
  `flushDirtyDraftsNow()`, which loops `openCoordinator.dirtyControllers` and emits
  `.autosaveTick` on each — reusing the exact same flush path the periodic timer already used,
  no new plumbing (~15 lines total). A lid-close or shutdown mid-edit no longer risks losing up
  to a minute of work.

### 🟠 Real editing/file-management gaps (would be noticed and missed)

- ~~Project file-tree manipulation~~ — new file/folder, rename, move, copy, duplicate, trash
  (`Document/DirectoryDocument.swift:396-639`). Biggest single gap found this pass; still
  corrects the earlier "project mode is not a gap" verdict (viewing was never the gap — managing
  files was) — but **reviewed and shelved 2026-07-05**: owner already has a working
  browse/open tree and doesn't need in-app file CRUD on top of it right now.
- ~~Outline / jump-to-symbol view~~ — **reviewed and dropped 2026-07-05** (owner: not worth
  building a tree-sitter symbol index + sidebar for how rarely it'd be reached for). Not the
  same feature as ⌘D (multi-caret add-next-occurrence) — this would have been a
  function/class navigator, unrelated to editing.
- **Matching-bracket/quote flash-highlight** — `NSTextView+SymbolPair.swift:37`. No v2 hit.
- **Double-click select-enclosing** (quotes/brackets: `"…"`, `'…'`, `` `…` ``, `()`, `{}`,
  `[]`, `<…>`) — v1 `EditorTextView.swift:784-807` + `QuotePairRule.swift`/`SymbolPair.swift`.
  No v2 hit.
- **Pattern Sort dialog** — regex/CSV-column sort key, ascending/descending
  (`PatternSortView.swift:47-51`). v2's `LineOpsFeature.swift` only has a fixed ascending
  whole-line sort — a real capability gap hiding under the "Line ops ✅ ported" checkmark above.
- ~~No clickable URL/link auto-detection~~ — **DONE (2026-07-05).** `CodeEditorView`
  scans with `NSDataDetector` on the same debounce as syntax highlighting, underlines matches;
  `⌘`-click opens one in the browser (checked before the multi-caret `⌘`-click handling).
- ~~Invisible-character rendering is narrower~~ — **reviewed and dropped 2026-07-05** (owner
  review; v1's 7-type coverage + invalid-glyph flagging not worth it here).
- ~~No line/column/cursor-location display~~ — **standing decision, not a gap** (backlog #19:
  "don't care" about Ln/Col, wanted char+word count instead — already shipped). **Per-selection
  char/word count — DONE (2026-07-05)**, see `CoreNG/BACKLOG-DONE.md`.
- ~~Per-window back/forward document history~~ — **DONE (2026-07-05).** `⌃⌘←`/`⌃⌘→`
  (`EditorWindowController.navigateBack/Forward`); piggybacks on the existing
  `scrollToByteRange` seam so every jump source (Find next/prev, Find Results row click, Go to
  Line) records history for free, no changes needed in those features.
- ~~NSDocument Versions browser + file lock/unlock~~ — **file lock DONE (2026-07-05)**:
  `EditorWindowController.toggleFileLock()` flips the Finder "locked" flag on disk + disables
  editing. **Versions browser scoped out** — it's tied to NSDocument architecture, which this
  app deliberately isn't built on; not achievable as a small feature on top of the current design.
- ~~QuickLook preview + media metadata probing~~ (`PreviewDocument.swift:83-159`) — **reviewed
  and dropped 2026-07-05** (owner: doesn't need file preview).
- **Per-open-panel encoding/read-only override** (`OpenOptions.swift`) — v2's `isReadOnly` is
  filesystem-detected only, no user choice.
- ~~No user-extensible custom syntax definitions~~ — **reviewed and dropped 2026-07-05**
  (owner: "nobody will do that" — realistic estimate was ~150-220 lines to add a runtime import
  path; only helps if a user brings their own obscure language, not worth it here).
- ~~Live regex-syntax coloring in the Find query field~~ — **reviewed and dropped 2026-07-05**
  (owner review; kept the existing plain `isRegex` toggle).
- ~~Title-bar rename has zero code, not just "planned"~~ — **reviewed and dropped 2026-07-05**
  (owner review; confirmed via `FilenameTextField.swift`'s absence — a real click-to-edit
  title bar would've been ~120-180 lines given this app isn't NSDocument-based).
- **File/Finder metadata subsystem missing wholesale** — POSIX perms, Finder tags, owner,
  creation date, generic xattr (`DocumentFile/{FilePermissions,FinderTag,FileAttributes}.swift`,
  `URL+ExtendedAttribute.swift`); v2's `FileKit/FileService.swift` only tracks
  size/modDate/writable/isRegular.

### 🟡 Smaller/discoverability gaps

- ~~Keyboard Shortcuts cheat-sheet panel~~ — **reviewed and dropped 2026-07-05** (owner: the
  Command Palette's shortcut-badge display already covers this need).
- ~~Ligature toggle~~ — **DONE (2026-07-05), on by default rather than a toggle** (owner
  request). `.ligature: 2` asserted in `CodeEditorView`'s typing attributes + highlight pass;
  no-op for fonts without ligature glyphs (current fonts SF Mono/JetBrains Mono).
- **Drag-and-drop file → template-text insertion** (`FileDropItem.swift`: `<<<FILENAME>>>`,
  `<<<ABSOLUTE-PATH>>>`, `<<<FILECONTENT>>>`, image dims).
- ~~Alias/symlink resolution + sandbox re-grant flow~~ (`URL+Sandbox.swift`,
  `PreviewDocument.swift:114-141`) — **reviewed and dropped 2026-07-05** (owner review).
- **Native share picker + copy-path/reveal-in-Finder** (`DataDocument.swift:57-85`) — flagged
  for review, filed as its own detailed backlog entry (`CoreNG/BACKLOG.md`) rather than dropped
  outright; low cost (~20-30 lines, all stock AppKit APIs) but not clearly wanted yet.
- ~~RTL/bidi scroll-view handling~~ (`ControlUI/BidiScrollView.swift`) — **reviewed and dropped
  2026-07-05** (owner review; only matters for right-to-left content, not a case that comes up).
- **`OptionalMenu`** — Option-key-held reveals alternate menu items (e.g. Close→Close All).

### ⚪ Cosmetic / OS-polish (low priority, likely fine to drop with v1)

- Menu-bar-resident "Quit Completely" vs. regular ⌘Q; system-quit vs. app-quit detection;
  version-migration tracking (`lastVersion` key); self-relaunch mechanism; sudden-termination/
  App Nap opt-in.
- In-app Issue Report template (GitHub Issues + mailto + env info); OSS license/acknowledgments
  viewer; portable settings export/import (`.cotSettings` bundle); generic `Transferable`
  drag-out-to-Finder/share-sheet export.
- `FormPopUpButton`/`AccessibleStepper`/`NumberTextField` AppKit control styling — SwiftUI's
  native `Picker`/`Stepper` in v2's Settings panes already covers the functional need.
- `DetachablePopoverViewController` pattern — v2 uses plain menus by design; likely intentional,
  not a bug.

**No stale-claim contradictions found this pass** beyond the project-mode correction above —
every other previously-tracked PORTED/PARTIAL/MISSING claim the agents spot-checked (Draft
Search, Runner terminal choice, 12-theme port, Snippets, About panel, encoding policy,
last-cursor-restore, Plugins, Markdown preview) held up against live code.

---

## Retirement sequence (once parity is reached)

1. **Parity pass** — confirm every "must-keep" v1 feature works in v2 (this audit).
2. **Flip the default** — v2 (`CoreNG/CodeDraft.app`) becomes the shipping/installed build;
   `/Applications/CodeDraft.app` points at v2.
3. **Preserve reference material** — keep the PRP docs (`CodeDraft/PRP/`) and any not-yet-
   ported feature source as reference until re-implemented in v2; salvage before deleting.
4. **Delete v1 code** — remove `CodeDraft/CodeDraft/`, `CodeDraft/Packages/`,
   `CodeDraft/Tests/`, `CodeDraft/UI Tests/`, `CodeDraft.xcodeproj`, `build_app.sh`, and the
   legacy `build/` output. Update root `CLAUDE.md` (drop the two-app table, legacy build
   instructions, and the CotEditor naming-split notes).
5. **Collapse the layout** — CoreNG becomes *the* app; consider hoisting `CoreNG/` to root.

---

## What to salvage before deleting v1

- **PRP docs** (`CodeDraft/PRP/`) — the design intent behind every feature; the CoreNG port
  PRPs reference them.
- **Any feature not yet ported** — keep the v1 source until its v2 equivalent lands.
- **Syntax definitions / grammars** — verify v2's HighlightKit coverage matches before
  dropping v1's `Packages/Syntax` bundles.
- **Assets** — app icon source, themes, and any bespoke resources not already in CoreNG.

---

## Session log — 2026-07-04

- **Merged `feat/11-find-replace` → `main`** (fast-forward, no conflicts; `main` was a strict
  subset of the branch — 38 commits behind, not diverged). Landed: full Find/Replace (P11,
  all phases), multi-cursor fixes (⌘D/⌘⇧L/⌘-click actually working, secondary-caret
  rendering), Markdown read mode (P30/P33), minimap match markers + dark-mode fixes, a crash
  fix (NLEmbedding concurrent access), and UI polish. **This branch was never scratch — always
  merge, never delete a branch like this without diffing it against `main` first.**
- **New work branch:** `feat/2026-07-04-day` (off `main`, post-merge), per the daily-flow
  convention (see `feat/2026-06-19-day` precedent).
- **Dispatched 5 parallel Sonnet worktree agents** to port the editing-convenience backlog
  (Commenting, Line ops, Surround selection, Go to Line, Snippets) straight from v1's
  `EditorTextView+*.swift` categories. All 5 built clean (`swift build`, zero errors) and
  committed on their own disconnected worktree branches (not pushed/merged):
  - `worktree-agent-a30e4a8fa8f4702c0` — Commenting (`2324d8e`)
  - `worktree-agent-a0fe2389d17a89ce6` — Snippets (`3b3b6bf`)
  - `worktree-agent-aa0fdcca771d775e4` — Line ops (`d72b7de`)
  - `worktree-agent-af6e84d05e6b5b82a` — Go to Line (`9511cb0`)
  - `worktree-agent-ab94b6dff2341f8c1` — Surround selection (`e8d9271`)
- **Reconciliation gotcha:** every worktree agent's branch forked from a stale pre-CoreNG root
  commit (unrelated history to `main`), so none of these can be plain-merged — each required
  `rsync`-ing `CoreNG/` in just to build, and reconciling means extracting new files with
  `git show <branch>:<path>` and hand-splicing the small shared-file additions (never a whole
  merge). Two of the five (Go to Line, Surround Selection) additionally needed seams that only
  existed on the not-yet-merged `feat/11-find-replace` — now resolved by the merge above.
- **Integration landed** (`bc2897f` on `feat/2026-07-04-day`) — clean `swift build`, all 5
  features live. One adaptation: Go to Line's menu-item wiring was dropped (the hidden Find
  menu it targeted was retired by a concurrent NSTextFinder-removal refactor landing on the
  same branch); the feature self-registers ⌥⌘L via `CommandKeyDispatcher` instead and works
  end-to-end without it. No other collisions between the 5 features.
- All 5 editing-convenience backlog items are now **done** — this backlog section is clear.
- **Second full parity audit, later the same day:** dispatched 5 parallel general-purpose
  agents (one per v1 source area: Document Window/Text Finder, Panels/Settings,
  Application/Models/Scanners/Utilities, Document/Plugins, and all 3 legacy Packages), each
  told to cross-check every existing doc first and report only genuinely new/stale findings.
  Two of the five further split into their own sub-agents per subdirectory. Net result: ~30
  confirmed gaps with no v2 equivalent, tiered into the **"Full parity audit (2026-07-04,
  second pass)"** section above; the biggest single correction was project file-tree
  manipulation (rename/move/copy/duplicate/trash/new file/folder), previously waved off as
  "not a gap" when only *viewing* had actually been checked.
