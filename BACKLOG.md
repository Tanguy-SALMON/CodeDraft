# Backlog

> Done: PRP #6 (app icon), #7 (dark themes), #12 (Favorites), #13 (shortcuts),
> #15 (office extraction), #16 (minimap), #19 (find & replace upgrade),
> #20 (AI chat), #22 (grammar trim), #23 (Smart Open & Run), #29 (Paste-to-Draft)
> — see BACKLOG-DONE.md.

## Draft Smart Search — live weight-tuning debug overlay (PRP #26 follow-up)
PRP #26's ranking is a **weighted ensemble**: a handful of magic numbers decide how results are ordered — the signal weights (exact 1.0 / prefix 0.9 / stem 0.8 / trigram 0.7), the **trigram gate** (0.5 — below it a trigram hit doesn't count), the **score floor** (0.45 — below it a draft is dropped as "no match"), the **title boost** (×1.15) and the **exact-phrase bonus** (+0.2). Good defaults are shipped, but the *right* values only reveal themselves against a real archive, and re-building the app to try each number is far too slow a loop.

**The idea:** a hidden, debug-only overlay on the ⌘K Draft Search panel that exposes these constants as **live sliders**, re-scoring the current query on every change so you *see* results re-rank in real time.
1. **Gated** — compiled only in debug builds (`#if DEBUG`) and/or behind a hidden gesture/shortcut (e.g. ⌥-click the search field), so it never ships to normal use.
2. **Live** — sliders bound to the in-memory weight constants; changing one re-runs `DraftSearchIndex.drafts(matching:)` for the current query immediately (no rebuild, no relaunch).
3. **Inspectable** — show each result's **per-signal score breakdown** (which tier fired, the trigram overlap value, the final blended score) so you understand *why* a row ranks where it does.
4. **Exportable** — a "copy current weights" button dumps the tuned constants as a Swift snippet to paste back as the new defaults.

Goal: turn weight tuning from a rebuild-guess-rebuild chore into a 30-second live session, then bake the winning numbers in as constants. (Also the natural home for tuning PRP #28's semantic blend weight later.)

## Link detection — make fully async + off by default + optimize
`URLDetector` (`CodeDraft/Sources/Scanners/URLDetector.swift`) scans the whole document with `NSDataDetector` to make URLs clickable. It's partly deferred (1.5 s after first key window, 0.5 s debounce on edits) but still runs the detector on the **main actor** over the full text, which is costly on large files.
1. **Off by default** — add a `UserDefaults` key (e.g. `enableLinkDetection`, default **false**) with a toggle in **General/Edit settings**. When off, never instantiate `URLDetector` (gate its creation at the call site in `EditorTextView`).
2. **Truly async** — move the `NSDataDetector` scan off the main actor (detached/background), only hopping back to the main actor to apply link attributes; chunk very large documents and yield between chunks.
3. **Optimize** — profile on multi-MB files; consider scanning only the visible range + edited ranges incrementally instead of the whole document.

## Repack button — recompress extracted documents
After opening a PDF/Office file via decompression (PRP #11 Smart Binary Open, PRP #15 Office Extraction), the user edits the readable text. Add a **Repack** button/action that recompresses the edited content back into the original container format (docx/xlsx/pptx/pdf/zip) and saves it. Must preserve the original archive structure and only swap the edited parts.

## Binary module — detect, decode & edit binaries in place (module-system candidate)
CodeDraft already opens any binary as a **read-only hex + ASCII dump** (PRP #11 Smart Binary Open). Grow that into a real binary workbench, ideally shipped as a loadable **module** (see "Module / plugin system" below):
1. **Detect** the format from magic bytes (SQLite, PNG, ELF, Mach-O, ZIP, class, …) and label it in the header.
2. **Decode** known structures into a readable tree — headers, tables, chunks, sections — instead of raw hex only.
3. **Edit in place** — change bytes/values directly in the hex (or decoded) view and **write them back to the file**, with undo and offset-safe patching (don't corrupt length-prefixed/structured data).
4. **Per-format plugins** — let the community teach CodeDraft new binary formats without a rebuild (ties into the runtime module-loading question).

Goal: open any binary, understand it, change "stuff inside", and save it back — safely.

## AI Chat — auto-resume on quota reset (PRP #20 follow-up)
When the Claude Code CLI hits its **usage/quota limit**, its error/alert states the **time the quota resets**. Instead of leaving the coding task dead until the user notices:
1. **Parse the reset time** from the quota-limit message the CLI returns (the AI chat panel already streams CLI events — see the `switch event` in `DocumentInspectorView.swift`).
2. **Show a countdown** ("minuteur") in the chat panel: surface the reset time and a live timer counting down to it, so the user knows exactly when work can continue.
3. **Auto-relaunch at reset** — when the timer fires, automatically re-send the pending prompt / resume the interrupted coding task (with the same context/working directory), so the session picks back up unattended.
4. **Safe & cancellable** — let the user cancel the scheduled resume; don't fire if the app/document closed; one retry, then surface a clear failure rather than looping.

Goal: a quota limit becomes a self-healing pause — the chat shows when it'll resume and relaunches the task itself the moment the quota is back.

## AI Chat — full Claude Code command surface + smart autocompletion (PRP #20 follow-up)
The chat box should expose the **full Claude Code feature set**, not just plain prompts — every slash command the CLI supports (`/context`, `/cost`, `/clear`, `/compact`, `/model`, `/resume`, `/help`, etc.) should work from the panel and render its output natively.
1. **All slash commands** — enumerate what the installed CLI supports (ideally query it dynamically rather than hard-coding) and route `/…` input through to the CLI, displaying results inline (e.g. `/context` shows the usage breakdown, `/cost` the spend).
2. **Smart autocompletion** — as the user types `/`, show a live, filtered popup of available commands with descriptions; arrow-key + Tab/Enter to complete. Extend to argument completion where it makes sense (e.g. `/model` → model list, file/path args → fuzzy file picker).
3. **Discoverable** — the popup doubles as in-panel documentation, so the user never has to leave the editor to remember a command.
4. **Keep in sync** — derive the command list from the CLI version actually installed, so new commands appear automatically after a CLI update.

Goal: the chat box becomes a first-class Claude Code terminal — every command available, with fast autocompletion so they're effortless to reach.

## Unify history across builds — single on-disk history file (KISS)
Every fresh compile/build starts with an **empty history** — it doesn't inherit the previous build's (whatever is stored per-app-container, e.g. UserDefaults, is effectively reset between local builds). Annoying when iterating: each rebuild forgets what you typed last time.

**The idea (KISS):** keep history in **one plain file at a fixed path in `$HOME`**, outside the app container, so every build reads/writes the same file and shares one continuous history.
1. **Fixed location** — e.g. `~/.local/share/codedraft/history` (or `~/.local/codedraft/.history`), created on first use; never tied to the build/container.
2. **Simple append-only format** — mirror zsh's `.zhistory`: one entry per line, append on add, read on launch. No DB, no migration logic.
3. **Drop-in** — back the existing history (command bar / prompt / search input — whichever loses state) with this file instead of UserDefaults; trivial load-on-start, append-on-submit, cap to last N lines.

Goal: history survives every rebuild because it lives in a single user-level file, not the app's per-build storage. Small, easy change.

## Premium icons + muted animations in Settings
Replace the settings tab icons with more distinctive/weird premium icons. Add muted hover animations and an idle animation. The Settings window should feel premium.

## Score / audit settings usefulness
Go through every settings pane and rate usefulness. Remove or hide low-value options (e.g. some font family details, obscure format options).

## Optimize build / compilation speed
Investigate faster linker (e.g. `lld`), incremental build improvements, or other xcodebuild flags to reduce compile time.

## Tree-sitter: review arrangement + update to latest
Check if the current tree-sitter integration is optimal (parser list, grammar versions). Update to the latest available version of every component. (Partly done: PRP #22 trimmed 6 unused grammars; 6 dead grammar source dirs still linger under `Packages/Grammars/` and can be deleted.)

## PRP #24 — Reformat / beautify code
Beautify minified or poorly-formatted files, routed by language: native for XML/JSON, `prettier` for web, `php-cs-fixer`, `clang-format`, etc. One-step undo. (Planned; see CLAUDE.md PRP index.)

## Project-wide line-ending default (folder/project scope)
The inconsistent-line-ending alert now lets the user pick the target style per document (Unix/macOS/Linux LF, Windows CRLF, Classic Mac CR — see `Document.showInconsistentLineEndingAlert`). Follow-up: let that choice apply to a whole folder/project.
- **Preferred (#2): project default** — store a preferred line ending per folder (e.g. on the `DirectoryDocument` / a `.codedraft` marker or xattr) that new and edited files in that project adopt automatically. Non-destructive; matches how a website builder targeting a Linux server wants LF everywhere, while a Mac-app project can keep its own default.
- **Alternative (#1): one-time bulk convert** — a "Apply to all files in this folder" checkbox that walks the `DirectoryDocument` and converts every *text* file's endings (skip binaries + already-open docs, batched undo). Powerful but rewrites many files at once; offer as an explicit "Normalize all files in folder…" command rather than a default.

## Change markers — inline peek of deleted lines (PRP #28 follow-up)
Clicking a **deletion wedge** (red marker) already shows the removed text in the revert popover ("Removed lines" + code box + Revert). The popover is well-designed and stays. What's missing: actually **seeing the deleted line(s) in the code, in place**, the way modified lines support "Show Original" inline. Deleted lines aren't in the buffer, so revealing them inline means rendering **phantom lines** at the deletion point that push the following content down — which TextKit 1 can't do without mutating the text storage.
- **Approach A — temporary buffer insert:** on peek, insert the removed text as a real (specially-attributed, non-undoable, ignored-by-the-tracker) edit; remove it on dismiss. Hacky; risks polluting undo / autosave / the diff baseline.
- **Approach B — overlay strip:** draw the removed line(s) as a floating, theme-styled overlay anchored at the wedge boundary (no layout shift). Doesn't push content, but reads as a tooltip-in-the-margin rather than a true inline diff.
- **Approach C — expand-in-place via a second layout manager / TextKit 2** — most correct, most work.
Decide A vs B vs C, then wire the wedge click (and/or a hover) to toggle the peek, reusing `ChangeMarkerRevertView`'s visual language. Until then, the popover covers viewing + reverting deletions.

## General "make app premium" pass
Global code quality and UX review. Remove rough edges, tighten interactions, polish animations and transitions.

## SIMPLIFY — full codebase decomplexification
Systematic pass: remove unnecessary try/catch, remove dead fallbacks, simplify error handling, apply KISS throughout. Use fast sub-agents per module.

## Module / plugin system — let anyone create & deploy a module (needs design)
Open the app up so **anyone can build a module/extension**, not just people who can compile a macOS app. The hard part is the architecture — how a module plugs in at runtime — so this stays in backlog as a **thinking item**; decide the mechanism later.
1. **Easy authoring** — a **prompt/guided system** that explains, step by step, how to create a module and what it can hook into; the user describes what they want and gets a working module scaffold. No Xcode knowledge required.
2. **Easy packaging & deploy** — a one-step way to **pack a finished module into a shareable bundle** and install it, so modules move between users without recompiling the app.
3. **Claude builds modules internally** — the AI chat panel (PRP #20) could **author a module on the user's behalf, in the running app**, for users who can't compile anything — generate it, pack it, load it live.
4. **Runtime loading** — the app must load modules **without a rebuild** (a compiled-binary user never touches Xcode). Open question: how do modules attach given the current architecture?
   - Options to weigh later: **scripting** (JS/Lua/Python sandbox), **declarative manifests** (JSON/YAML describing menus, commands, syntax, runners), **out-of-process helpers** the app talks to, or **dynamically-loaded bundles**. Each trades off power vs. safety vs. how much native surface a module can reach.

Goal: a real extension story — author by prompt, pack in one step, install without compiling, and let Claude create modules in-app. **Architecture is undecided; revisit and design before building.**


In the AI chat bot, please add a timer to start again when the seesion get out of token quota

## Pin on top — keep a window floating above all others
A toggle that makes the current document window **always-on-top** (floats over other apps), for keeping a scratch/notes window visible while working elsewhere.
- **Mechanism:** set the window's `level` to `.floating` (or a custom level above normal) when enabled; restore `.normal` when off. Per-window state.
- **UX:** a menu item (View menu) + keyboard shortcut, and/or a small pin button in the title bar. Show a clear "pinned" affordance so it's obvious the window is floating.
- **Considerations:** decide whether the state is per-window (likely) or app-wide; whether it persists across relaunch; behavior across Spaces/full-screen; and that it should not steal key focus.

## Open on hot corner — trigger the app like macOS Quick Note
Hitting a configurable **screen corner** opens (or summons) CodeDraft — the way macOS Notes' **Quick Note** appears from the bottom-right hot corner.
- **Mechanism:** macOS hot corners are owned by the system (System Settings → Desktop & Dock → Hot Corners) and aren't directly assignable to a third-party app. Options to weigh:
  1. **Global hot-key** instead of/alongside a corner (simplest, reliable) — a system-wide shortcut that opens a new scratch draft.
  2. **Mouse-corner watcher** — a background monitor (`NSEvent` global mouse-move tap) that detects the pointer parking in a chosen corner and then opens a window. Needs Accessibility permission; must be cheap and debounced so it doesn't fire accidentally.
  3. **Menu-bar quick-draft** — clicking the status-item (already present) opens an instant scratch, approximating the "always one gesture away" feel without a corner.
- **UX:** pick the corner + what it opens (new untitled draft vs. last window), with an easy on/off. Avoid clashing with the system's own hot-corner assignments.
- **Open question:** is a true hot corner worth the Accessibility-permission + background-watcher cost, or is a global hot-key the better 90% solution? Decide before building.


invert the gitignore

Remove all py file in root folder
Clean the root folder
