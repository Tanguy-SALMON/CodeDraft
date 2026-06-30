# CotEditor — Personal Fork

This is a personal fork of [CotEditor](https://github.com/coteditor/CotEditor), a plain-text editor for macOS. The fork adds features and removes things that don't fit personal use. All changes live on feature branches off `main`.

Don't talk to much, tell ony the important thing.
Report in bullet point, one line each. Bold key concept.

---

## Building

**Two apps, two separate build scripts — don't mix them up:**

| | **LEGACY app** (old core) | **NEW app** (CoreNG core) |
|---|---|---|
| Core | CotEditor-derived (TextKit/NSDocument) | clean-room, performance-first (SwiftPM) |
| Build from | repo root | `CoreNG/` |
| Script | `./build_app.sh` (wraps `xcodebuild`) | `cd CoreNG && make app` (wraps `swift build`, → `./CoreNG/build.sh`) |
| Output | `./CodeDraft.app` | `./CoreNG/CodeDraft.app` |
| Status | currently shipping | feature port in progress (PRPs 40–48, `plan.md`) |

### Legacy app (the one still shipping)

```bash
./build_app.sh --debug --no-launch   # fast debug build, no launch
./build_app.sh --debug               # debug build + auto-launch
./build_app.sh --no-launch           # optimized release build
./build_app.sh                       # release build + auto-launch
```

Output: `./CodeDraft.app` (project root), full products in `./build/`. Clean: `rm -rf build/ CodeDraft.app`

> **Why the script says `-scheme CotEditor`:** the Xcode **target/scheme** keeps the upstream name
> `CotEditor` on purpose (cosmetic only — the product is fully CodeDraft). It is **not** dead code; see
> the "Naming split" note below. Renaming it is ~60 `project.pbxproj` refs for no gain.

### New app (CoreNG)

```bash
cd CoreNG
make run        # fastest loop — swift run TextCore (no bundle)
make app        # release CodeDraft.app, signed, launched
make install    # → /Applications
make notarize   # Developer-ID sign + notarize + staple
```

Output: `./CoreNG/CodeDraft.app`. Full build/sign/notarize guide: `CoreNG/DEPLOY.md`.

**First-time setup:** if SwiftLint fails on first clone, delete the stale package cache:
```bash
rm -rf ~/Library/Caches/org.swift.swiftpm/artifacts/https___github_com_realm_SwiftLint*
xcodebuild -project CodeDraft.xcodeproj -scheme CotEditor -resolvePackageDependencies
```
See `PRP/0.PRP-Build-Setup.md` for the full breakdown.

---

## Project Layout

```
CodeDraft/             — main app target
  Sources/
    Application/       — AppDelegate, app lifecycle
    Document/          — Document.swift (NSDocument subclass, core of the editor)
    Models/            — data models (settings, syntax, etc.)
    Panels/            — floating panels (Quick Actions, Find, etc.)
    Views/             — SwiftUI + AppKit views
  Resources/
    AppIcon.icon/      — layered app icon (SVGs + PNGs)
    Assets.xcassets/   — colors, icons, image assets
Packages/
  EditorCore/          — text engine (string utils, line endings, encoding)
  MacUI/               — reusable macOS UI components (shortcut views, etc.)
  Syntax/              — syntax definitions and highlighting engine
Tests/                 — unit tests
UI Tests/              — UI automation tests
PRP/                   — feature planning documents (see below)
```

---

## PRP System

Each planned or in-progress feature has a PRP (Product Requirements Proposal) in `PRP/`. PRPs are numbered from 0. They lead with the user experience, then the system-level changes, then step-by-step implementation instructions written for an engineer or AI assistant.

**To implement a PRP:** read it top-to-bottom, follow the steps, then run the test scenarios at the bottom.

**PRP index:**

| # | Feature | Status |
|---|---------|--------|
| 0 | Build setup — first compile fixes | Done |
| 1 | Silent Close — auto-archive drafts on close, no modal | Planned |
| 2 | Draft Search Panel — ⌘⇧K Spotlight panel | Planned |
| 3 | Editor Grid — graph-paper visual grid | Planned |
| 4 | Feature Cleanup — remove low-value menu items | Planned |
| 5 | Performance — faster opens, smoother typing | Planned |
| 6 | Logo Color Change — app icon background color | Planned |
| 7 | Themes — remove ALL 13 stock themes, ship 12 immersive dark variants | Done |
| 8 | Drop to Open — dropping a file opens it instead of pasting its path | Planned |
| 9 | Logo Mushroom — replace pen with a Picasso-style cubist mushroom | Done |
| 10 | Inline Find & Replace — VS Code-style bar, ⌘R | Planned |
| 11 | Smart Binary Open — detect any binary, extract, open as project | Planned |
| 12 | Favorite Files — pin files to status bar menu, one-click open, ⌘⇧B | Done |
| 13 | Keyboard Shortcuts — audit, fix conflicts, define desired final state | Done |
| 14 | VS Code-style Find/Replace Widget — match count, toggles, collapsible replace | Planned |
| 15 | Office Document Extraction — docx/xlsx/pptx/odf/pdf → readable text/CSV | Done |
| 16 | Minimap — VS Code-style scaled document overview on the right edge | Done |
| 17 | Vendored Grammars — in-tree tree-sitter grammars, faster/reproducible builds | Planned |
| 18 | Title-Bar Rename — renaming via the title popover renames the file on disk | Planned |
| 19 | Find & Replace Upgrade — ⌘D multi-cursor, history dropdown, safe Replace-All, case-preserving | Done |
| 20 | AI Chat Panel — Claude Code CLI chat replaces inspector tab 1 | Done |
| 21 | Menu Declutter (Edit menu) — strip custom/system Edit-menu items, ~610 lines | Partial — removed Speech, Spelling & Grammar, AutoFill, and Make Upper/Lower/Capitalize |
| 22 | Grammar Trim — drop SQL/Scala/LaTeX/Kotlin/C#/Ruby tree-sitter grammars (−34 MB) | Done |
| 23 | Smart Open & Run — play button routes by file type (run scripts / open in matching app), always saves first + gives feedback | Done |
| 24 | Reformat Code — beautify minified files; routes by language (native XML/JSON, prettier, php-cs-fixer, clang-format…), one-step undo | Planned |
| 25 | Find Results List — surface the Find All matches (line no. + context) as a clickable, navigable drawer under the find bar | Planned |
| 26 | Draft Smart Search — ensemble ranking (exact + prefix + stem + typo + trigram, fuzzy ≈ glyph), model-free, on-device | Done |
| 27 | Draft Semantic Memory & Auto-Tags — on-device embeddings (lexical-gated) as a 4th search signal + auto #tags (builds on 26) | Done |
| 28 | Agentic Editor — visible Claude tool activity + single-undo in-buffer edits + change markers (gutter bars **and** inline line highlight + left border, click-to-revert, "Show Original" peek). **AI-only by default** (edit provenance via TextKit temp attributes; opt-in `highlightsManualEdits` also marks your own edits) | Done |
| 23a | Runner enhancements — seed starter runners on first launch + a terminal-choice setting (Terminal / iTerm / Ghostty / automatic) | Done |
| 29 | Paste-to-Draft — paste a snippet → auto-detect language + auto-name from content (Unix slug) + save to draft archive + runner-ready | Done |
| 30 | Chat Input Ergonomics — keyboard-first chat box (`ChatInputTextView`, NSTextView-backed): Enter=send / ⇧⏎=newline, ⌘↩ send, ↑↓ prompt history, Esc/Stop cancel, per-tab draft+history+waiting, auto-grow, a11y | Done (#8 drop-to-@context deferred) |

### Core-Rewrite & Port series (40–48)

The new performance-first editor core (CoreNG, vendored at `CoreNG/Editor`, source `../CodeTest`) replaces the CotEditor-derived core while keeping this folder as home. PRPs 40–43 are the spec/audit/plan; 44–48 are the per-wave port playbooks.

| # | Doc | Status |
|---|-----|--------|
| 40 | New Editor Core — clean-room functional spec (lineage-free; perf targets P1–P12) | Done (spec) |
| 41 | Feature-Port Audit — 30 features → GLUE/REWRITE/HYBRID/NATIVE → 9 HostKit seams (the **checklist**) | Done (audit) |
| 42 | New-Core Good Ideas — back-port shortlist (launch badge done) | Done (notes) |
| 43 | Feature-Port Playbook — locked decisions, sync model, GLUE/REWRITE recipes, Waves 0–4 (the **how**) | Active |
| 44 | Wave 0 — `Features` target + `FeatureBootstrap` + Drafts silent-close + ⌘⇧K search (seam proof) | Planned |
| 45 | Wave 1 — GLUE features (favorites, runners, extraction, paste, chat, semantic, drop-to-open) | Planned |
| 46 | Wave 2 — HYBRID (themes, reformat) | Planned |
| 47 | Wave 3 — REWRITE (change-markers keystone, minimap, find/replace, multi-cursor, results, grid) | Planned |
| 48 | Wave 4 — package CoreNG as `CodeDraft.app`, parity pass, flip default, retire old core | Planned |

---

## Branch Conventions

Pattern: `feat/<PRP-number>-<short-slug>`

Examples:
- `feat/1-silent-close`
- `feat/3-editor-grid`
- `feat/5-performance`

**Daily flow.** At the start of each working session/day: **merge the previous (finished) branch into `main`** (fast-forward when possible), then **create a fresh branch off `main`** for that day's work or the new ongoing PRP. One day's / one PRP's work per branch — don't keep piling unrelated work onto yesterday's branch. Local merge only; never push unless asked.

### Parallel agents

- **One worktree + branch per agent.** Don't run multiple agents in the same folder — they share one working tree and index, so edits comingle into one dirty pile.
- **Create:** `git worktree add ../CodeDraft-<slug> -b feat/<n>-<slug>` · **list:** `git worktree list` · **remove (when clean):** `git worktree remove <path>`.
- In Claude Code, launch sub-agents with **`isolation: "worktree"`** to get this automatically (throwaway tree, auto-cleaned).
- **If you must share one tree, commit by explicit path** — never `git add -A` (it scoops up other agents' work).
- Each worktree needs its **own `build/` / DerivedData** or builds collide on `build.db`.

---

## Key Files to Know

| File | Why it matters |
|------|---------------|
| `CodeDraft/Sources/Document/Document.swift` | NSDocument subclass — controls open/close/save lifecycle |
| `CodeDraft/Sources/Application/AppDelegate.swift` | App entry point — menu actions, window controllers |
| `CodeDraft/Sources/Document Window/Text View/EditorTextView.swift` | The text view — typing, layout, rendering |
| `CodeDraft/Sources/Document Window/Content View/EditorTextViewController.swift` | Owns the text view; `NSTextViewDelegate` (Paste-to-Draft detection lives here) |
| `CodeDraft/Sources/Setting Managers/SyntaxManager.swift` | Syntax detection (`settingName(documentName:content:)`) + highlighting wiring |
| `CodeDraft/Sources/Document Window/Inspector/ClaudeService.swift` · `DocumentInspectorView.swift` | AI Chat panel — `claude` CLI subprocess, event stream, context status line (PRP 20) |
| `CodeDraft/Storyboards/Base.lproj/Main.storyboard` | Menu bar, window layout, IBActions |
| `CodeDraft/Sources/Models/DraftManager.swift` | Draft archive store (`~/.local/CodeDraft/Drafts/`) + search index (PRP 1/26/27) |
| `CodeDraft/Sources/Models/DraftNaming.swift` | Content → Unix-slug names for untitled drafts (PRP 29) |
| `CodeDraft/Sources/Models/DraftLanguageGuesser.swift` | Content-based language detection for pasted snippets (PRP 29) |
| `CodeDraft/Sources/Document/SmartRunner.swift` | Pure play-button routing: shebang → extension → syntax name (PRP 23/29) |
| `build_app.sh` | CLI build script (wraps xcodebuild, ad-hoc signs, optionally launches) |

---

## Notes

- Minimum deployment target: macOS 26.0 (set in project build settings)
- Code signing: ad-hoc (`-`) for local builds — no developer account needed
- SwiftLint is active at build time via `SwiftLintPlugins` package; `-skipPackagePluginValidation` is set in `build_app.sh` to allow CLI builds without interactive trust prompts
- **Naming split — intentional, don't "fix" it.** The Xcode **target** and **scheme** are still named **`CotEditor`** (so `build_app.sh` uses `-scheme CotEditor`, and build logs read `target 'CotEditor'`), but everything shipped is **CodeDraft**: product `CodeDraft.app`, `PRODUCT_NAME = CodeDraft`, Swift module **`CodeDraft`**, bundle id `com.codedraft.CodeDraft`. The leftover `CotEditor` is a cosmetic label only — renaming the target is ~60 `project.pbxproj` refs + scheme files + the test target and is not worth the churn/merge friction with upstream.
- **Tests don't build as-is:** the app module is `CodeDraft` but ~35 files under `Tests/` still `import CotEditor` (and the test bundles keep upstream ids `com.coteditor.CotEditorTests` / `com.wolfrosch.CotEditorUITests`). Verify Foundation-only models with a standalone `swiftc` harness (e.g. `xcrun swiftc -O main.swift Model.swift`) rather than `xcodebuild test`.
- **`build_app.sh` can report success on a failed compile** and ship a stale `CodeDraft.app`. For an authoritative check, run `xcodebuild … build` to a log and grep `: error:` + the `** BUILD SUCCEEDED **` line. New `.swift` files **auto-join the build** (Xcode 16 `PBXFileSystemSynchronizedRootGroup`) — no `project.pbxproj` edit needed.

### Paste-to-Draft data flow (PRP 29)

- **Trigger**: the `shouldChangeTextIn` delegate in `EditorTextViewController` detects a snippet-sized insert (≥40 chars, or multi-line) into an *empty/whitespace-only untitled scratch*, defers one runloop hop (the text hasn't applied yet), then calls `Document.captureSnippetIfNeeded()` and shows a brief frosted toast via `confirmSnippetCapture(_:)`. The size gate keeps ordinary typing free. (`EditorTextView.swift` is untouched.)
- **Capture**: `captureSnippetIfNeeded() -> SnippetCapture?` detects language via `DraftLanguageGuesser`, applies `setSyntax`, `flushDraftNow()`, and returns the slug + language name for the toast.
- **Naming**: all three archive-write paths (`autosaveDraftIfNeeded`, `flushDraftNow`, silent-close) name untitled scratch via `Document.draftTitle(for:)` → `DraftNaming.slug(fromContent:)`; saved files keep their display name. **Change one, change all three** (the silent-close site is easy to miss).
- **Run**: the play button (`DocumentWindowController.smartRun` → `prepareAndAct`) runs an untitled scratch's archived draft via `Document.draftRunURL()` and passes the detected `syntaxName` to `SmartRunner.resolveAction` so a `<slug>.draft` still routes to the right interpreter.


#### Do you know what is  a PRP?
Product Requirement Prompts: This is a framework used in AI-assisted software development. A PRP acts as a comprehensive "instruction manual" for an AI coding assistant, providing all the necessary information, examples, and constraints upfront. 🤖 The goal is to provide enough context engineering to enable the AI to generate production-ready code on the first pass, significantly improving efficiency and quality. A PRP typically expands on a traditional Product Requirements Document (PRD) by including details on how to build the software, not just what to build.
In one line: A PRP is like a PRD plus an AI-executable work plan.

In fact, I was expecting a Product Requirement Prompts to execute a work plan in step, to describe to a AI what to do at each step, like 1. Create the extension basic feature 2. Create controller for that feature blablabla 3. Test if the feature is working 4. Do that 5. And so on

#### Please think differently
I would like you start by describing the feature (e.g. the user authentification): page design, the page layout, explains where are block and button.
Then explaining how works block and at what API it should be linked.
Then, without coding, give instruction and how to code the API and describe what test should be validated.

Only that! 
#### Please think differently: Think Apple 
I would like you start by describing the feature (e.g. the user authentication): page design, the page layout, explains where are block and button. Then explaining how works block and at what API it should be linked. Then, without coding, give instruction and how to code the API and describe what test should be validated.

Please redo the PRP from an UX/UI POV

Please code every PRP step by step. 
Please code like a pro. No need to save token. Show me AI dominate coding over human.
Please improve all feature to let the app feel premium. 
Please add muted animated icon and every title, every button, every card.
Please add a lot of interraction with the user.
Please add animation on every card.

---

## Sub-Agent Orchestration Rules

- **Match context to complexity**: provide minimal context for simple tasks (e.g., "find file X"), full context for complex ones (e.g., "debug API failure with logs")
- **Define success criteria explicitly**: state exactly what output is expected (e.g., "return JSON only," "list file paths," "confirm status code 200")
- **Set boundaries clearly**: specify what the sub-agent should _not_ do (e.g., "do not modify files," "do not explain, just execute")
- **Use progressive disclosure**: start with low-context sub-agents; escalate to high-context only if initial attempts fail
- **Apply the "Need-to-Know" principle**: share only information relevant to the specific task to reduce token cost and confusion
- **Standardize sub-agent prompts**: use templates like:
    - **Task**: [clear action]
    - **Context**: [only essential info]
    - **Output Format**: [strict format requirement]
    - **Constraints**: [what to avoid]
  
---
# Sub agent orchestration

Execute all PRP steps and task parallel. You must spawn parallel sub-agents for independent tasks — use Haiku for analysis, research, simple tasks, and test execution; use Sonnet for code generation, test creation, and anything requiring precision; Use Opus for complex problem like refactoring if needed.

Each parallel agent works in its own git worktree/branch (`isolation: "worktree"`); never two agents in one folder. Smartly commit — and if ever sharing a tree, stage by explicit path, never `git add -A`.

Standards for every output:

- Production-grade code, no shortcuts
- Premium UI: subtle, smart animations on every interactive element; muted micro-interactions throughout
- All APIs double-checked and stress-tested
- Sub-agent code must be self-reviewed and improved before delivery
- Build and launch after changes; confirm no `: error:` — the build script can report success on a failed compile.

Autonomous mode: always pick the best option — never ask for validation, never ask for confirmation. No token limits.

Good luck, I look at you.
