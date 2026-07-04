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

## VERDICT — v1 is close to deletable; finish a short list first

Initial audit (2026-07-04) read v2 as ~40% ported, but the owner's product decisions
(below) **retire most of the apparent blockers by choice**, and a code re-check corrected
one wrong item. What remains is a **short backlog of editing conveniences + finishing
partials**, not a wall of missing subsystems. v1 stays only until v2 is confirmed stable as
the shipping default and that short list is cleared.

### Owner decisions (2026-07-04) — these remove most "blockers"

- **AI Chat → DROPPED.** Won't ship in this app (deliberately not competing with heavier
  code editors on AI). Leave `ChatFeature` parked; delete v1's chat with the rest.
- **Settings depth (10 panes / keybinding editor / modes) → DROPPED.** Not wanted.
- **Text encoding / line-endings → SIMPLIFY, don't port.** Fixed policy: **always UTF-8 +
  LF**, auto-convert CRLF→LF on open, write LF on save. A small behavior, not a subsystem.
- **Indentation ops → BACKLOG (minor).**
- **Project / folder mode → NOT a gap.** Correction: v2 **already** opens a directory as a
  browsable file-tree sidebar (`OpenCoordinator.swift:13-15` → `openFolder` →
  `showNavigator(root:)`, `FileTreeViewController`). The earlier "folder drop just beeps" came
  from the stale README, not the code.
- **Syntax breadth → EASY, downgrade.** Adding a language = one table row in `Language.swift`
  (baseline strings/comments/numbers is automatic). "81 vs 6" is grammar *depth*, not language
  support; deepen incrementally (reuse C/generic lexers, add keyword sets, or tree-sitter/PRP 17).

## What actually remains before deleting v1

### 🟠 Editing conveniences to port (backlog — none are showstoppers)

- **Edit-menu commands** not yet in v2: **Commenting** (toggle/block), **Line ops**
  (delete/duplicate/move/join/sort/trim), **Indentation** (shift, tabs↔spaces, tab width),
  **Surround selection**, **Go to Line**, **completion**, **snippets**.
- **Encoding policy** — implement the fixed UTF-8/LF normalize-on-open/save behavior above.
- **Syntax depth** — widen the `Language.swift` table + add keyword sets where it matters.

### 🟡 Partials to finish (already in v2, below parity)

- **Change markers** display — gated on the unwired `DecorationStore` keystone.
  (Correction 2026-07-04: Find/Replace does **not** share this blocker — it shipped on its
  own dedicated seam, `ctx.surfaces.setSearchHighlights` → `CodeEditorView` NSTextView
  temporary attributes, and is functionally complete: highlight-all, next/prev nav,
  replace + replace-all, case-preserving replace, in-selection scope, minimap match markers,
  themed UI. `DecorationStore` unblocks change markers alone now, not two things.)
- **Reformat** language formatters, **semantic auto-tags** surfacing, huge-file tier still
  read-only (by design for now). (Minimap moved out of this list 2026-07-04 — see below, it's
  much further along than "partial" implies; only per-token color remains.)

### ⚪ Deliberately-cut / decide-per-item (likely just delete with v1)

- Plugin system (JSON-RPC), Touch Bar, global hotkey + hot-corner, Character Inspector,
  last-cursor-restore / document history, folder-wide find. Confirm none are wanted, then drop.

### 🟡 Present in v2 but partial (works, not at v1 parity)

- **Find/Replace** — fully shipped (2026-07-04): overlay bar, multi-cursor, highlight-all
  with distinct current match, next/prev nav, replace + replace-all, case-preserving replace,
  in-selection scope, minimap match markers, themed capsule UI, status-island metrics. Not
  gated on `DecorationStore` — its own independent seam. Remaining gap vs. v1: no ⌘G-history
  dropdown.
- **Change markers** (PRP 28) — built + registered but decorations **don't reach the view**
  (unwired `DecorationStore` keystone — the one real remaining blocker in this section).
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
