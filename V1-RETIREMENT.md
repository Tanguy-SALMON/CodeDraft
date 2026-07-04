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

## VERDICT — do **NOT** delete v1 yet

A code-level audit of both trees (2026-07-04) shows v2 is **roughly 40% ported**
(README self-scores 9 done / 13 partial / 5 missing across P01–P31), and the code reveals
**core capabilities that aren't even tracked as PRPs** and are simply absent from v2.
Deleting v1 today would lose real, daily-use functionality. v1 stays until the blockers
below are ported or explicitly cut.

## What blocks deletion — feature-port gap (v1 → v2)

### 🔴 Absent in v2 — hard blockers (v1 is the only place these work)

- **AI Chat panel is PARKED** — the whole Chat feature (PRP 20/28/30) is coded in v2 but
  **not registered** (`FeatureBootstrap.swift:68`, "AI Chat parked… re-enable once the core
  feels solid"). No live AI UI in v2. This is a headline feature — biggest single blocker.
- **Bare-bones Edit menu** — v2 Edit = Undo/Redo/Cut/Copy/Paste/Select-All only. v1 has, and
  v2 lacks: **Commenting** (toggle/block), **Line ops** (delete/duplicate/move/join/sort/trim),
  **Indentation** (shift, convert tabs↔spaces, tab width), **Surround selection**,
  **URL encode/decode**, **Go to Line**, **completion**, **snippets** (Insert/Edit Snippets).
- **No project / folder mode** (P02) — v1 has a sidebar file browser + directory documents;
  in v2 a folder drop just **beeps**. Gates P09/P21/P23 too (the `openFolder` keystone).
- **Text Encoding + Line Endings control** — v1 has full Encoding and LF/CR/CRLF menus +
  managers; **no equivalent in v2**.
- **Binary / archive handling** — v1 has binary detection, extract-as-project, archive
  unpack/repack (P11/P21/P23). v2 has hex⇄image preview only; standalone binary peek + archive
  unpack are **missing**.
- **Settings depth** — v1 has 10 panes (General/Appearance/Edit/Format/Window/**KeyBindings**/
  Mode/QuickDraft/Runner/Snippets) + import/export + a **key-binding editor** + **Modes**.
  v2 has a single minimal settings modal; keybinding customization + modes absent.
- **Syntax breadth** — v1 bundles **81 `.cotsyntax` language definitions** + a custom syntax
  editor. v2's HighlightKit has **~6 real lexers** (swift/json/python/c/cpp/objc) + fallbacks;
  most curly-brace langs reuse the C lexer, many fall back to generic. Big coverage drop.
- **Misc infra with no v2 equivalent:** plugin system (JSON-RPC subprocess plugins), global
  hotkey + hot-corner activation, Character Inspector, Touch Bar, last-cursor-position restore
  + document history, folder-wide find. (Some — Touch Bar, plugins — may be *deliberately* cut;
  decide per item.)

### 🟡 Present in v2 but partial (works, not at v1 parity)

- **Find/Replace** — overlay bar + multi-cursor + results panel ship, but decoration
  highlighting is gated on an unwired `DecorationStore`; no ⌘G-history / case-preserving UI.
- **Change markers** (PRP 28) — built + registered but decorations **don't reach the view**
  (same unwired `DecorationStore` keystone).
- **Minimap** — flat per-line color bars, not per-token syntax-colored.
- **Reformat** — router + spine done; ~6 language formatters missing.
- **Semantic auto-tags** (P05) — computed but not persisted/surfaced.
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
