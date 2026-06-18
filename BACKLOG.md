# Backlog

> Done: PRP #6 (app icon), #7 (dark themes), #12 (Favorites), #13 (shortcuts),
> #15 (office extraction), #16 (minimap), #19 (find & replace upgrade),
> #20 (AI chat), #22 (grammar trim), #23 (Smart Open & Run), #29 (Paste-to-Draft)
> — see BACKLOG-DONE.md.

## Persistent menu-bar icon — keep the top-bar icon after the last window closes
When the last document window is closed, the app currently quits, so the menu-bar (status-bar) icon disappears with it. Keep the **top-bar icon persistent**: let the app keep running in the background with no windows, its status item still in the menu bar, so you can open files / drafts / favorites straight from it. Needs `applicationShouldTerminateAfterLastWindowClosed` → false (and/or a setting), the status item to stay installed app-wide rather than per-window, and a clean way to actually quit (⌘Q / a menu-item).

## Menu-bar icon — match the latest main app icon
The top-bar (menu-bar / status-bar) icon is out of date with the redesigned main app icon (halo: round-C glyph + 2-3-2 dots + rainbow glow). Update the status-item icon so it matches the **current** app icon design. Note a menu-bar template image is monochrome (tints to the system), so adapt the glyph rather than copying the colored icon 1:1.

## Restore cursor/scroll position on reopen — open at the line you left
When you reopen a file (from history/Recents or normally), it opens at the top instead of where you were. Remember the **last cursor position and scroll offset** per file and restore them on open, so you land on the exact line you closed at. Persist per-file (path-keyed, e.g. a small store or xattr), restore after the document loads, and fall back gracefully if the file changed/shrank.

## AI Chat — make chat history selectable & copyable (PRP #20 follow-up)
Right now you **can't select or copy anything from the AI chat transcript** — not a line, not a code block, not a snippet of a past reply. This is very annoying: you ask Claude for code or a command and then can't lift it out. Make the message history selectable text: drag-select across messages, ⌘C to copy, and a per-message / per-code-block **Copy** button (hover affordance) for one-click grab. Should cover both the user's prompts and Claude's replies, preserving code formatting on copy.

## Favorite a project — pin folders/projects, not just files (PRP #12 follow-up)
Favorites (PRP #12, ⌘⇧B menu-bar popover) currently only pins **single files** — there's no way to favorite a **project** (a folder, or an unpacked archive/`.app` opened in project mode). Add it: let the user pin a folder/project to the menu-bar Favorites so one click reopens the whole tree in project mode. Needs a way to distinguish file vs project favorites in the popover (icon/section), persist the folder path, and reopen it as a `DirectoryDocument`.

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

## AI Chat — full Claude Code command surface + smart autocompletion (PRP #20 follow-up)
The chat box should expose the **full Claude Code feature set**, not just plain prompts — every slash command the CLI supports (`/context`, `/cost`, `/clear`, `/compact`, `/model`, `/resume`, `/help`, etc.) should work from the panel and render its output natively.
1. **All slash commands** — enumerate what the installed CLI supports (ideally query it dynamically rather than hard-coding) and route `/…` input through to the CLI, displaying results inline (e.g. `/context` shows the usage breakdown, `/cost` the spend).
2. **Smart autocompletion** — as the user types `/`, show a live, filtered popup of available commands with descriptions; arrow-key + Tab/Enter to complete. Extend to argument completion where it makes sense (e.g. `/model` → model list, file/path args → fuzzy file picker).
3. **Discoverable** — the popup doubles as in-panel documentation, so the user never has to leave the editor to remember a command.
4. **Keep in sync** — derive the command list from the CLI version actually installed, so new commands appear automatically after a CLI update.

Goal: the chat box becomes a first-class Claude Code terminal — every command available, with fast autocompletion so they're effortless to reach.

## Premium icons + muted animations in Settings
Replace the settings tab icons with more distinctive/weird premium icons. Add muted hover animations and an idle animation. The Settings window should feel premium.

## Score / audit settings usefulness
Go through every settings pane and rate usefulness. Remove or hide low-value options (e.g. some font family details, obscure format options).

## Optimize build / compilation speed
Investigate faster linker (e.g. `lld`), incremental build improvements, or other xcodebuild flags to reduce compile time.

## Tree-sitter: review arrangement + update to latest
Check if the current tree-sitter integration is optimal (parser list, grammar versions). Update to the latest available version of every component. (Dead grammar dirs are now removed — `Packages/Grammars/` holds only the 16 kept grammars; the version-update review is what remains.)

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


## Open on hot corner — trigger the app like macOS Quick Note
Hitting a configurable **screen corner** opens (or summons) CodeDraft — the way macOS Notes' **Quick Note** appears from the bottom-right hot corner.
- **Mechanism:** macOS hot corners are owned by the system (System Settings → Desktop & Dock → Hot Corners) and aren't directly assignable to a third-party app. Options to weigh:
  1. **Global hot-key** instead of/alongside a corner (simplest, reliable) — a system-wide shortcut that opens a new scratch draft.
  2. **Mouse-corner watcher** — a background monitor (`NSEvent` global mouse-move tap) that detects the pointer parking in a chosen corner and then opens a window. Needs Accessibility permission; must be cheap and debounced so it doesn't fire accidentally.
  3. **Menu-bar quick-draft** — clicking the status-item (already present) opens an instant scratch, approximating the "always one gesture away" feel without a corner.
- **UX:** pick the corner + what it opens (new untitled draft vs. last window), with an easy on/off. Avoid clashing with the system's own hot-corner assignments.
- **Open question:** is a true hot corner worth the Accessibility-permission + background-watcher cost, or is a global hot-key the better 90% solution? Decide before building.
PHP mod
