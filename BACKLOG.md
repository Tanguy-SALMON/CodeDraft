# Backlog

> Done: PRP #6 (app icon), #7 (dark themes), #12 (Favorites), #13 (shortcuts),
> #15 (office extraction), #16 (minimap), #19 (find & replace upgrade),
> #20 (AI chat), #22 (grammar trim), #23 (Smart Open & Run), #29 (Paste-to-Draft)
> — see BACKLOG-DONE.md.

## What we plan to do — roadmap / north star
The coarse direction; the detailed, actionable items live below.
- **Better website** — keep evolving the marketing site + docs (richer feature pages, screenshots, the new DOCUMENTATION page).
- **Better module system** — grow the out-of-process plugin system (PRP #32) into something easy to write, install, and share.
- **Better logging & reporting** — clearer run/diagnostic output, ideally visual (diagrams / timelines) instead of plain text dumps.
- **Pack into an executable** — bundle a script + its runtime straight into a standalone executable, no external setup.
- **Better static checkers per language** — built-in linting / static analysis that adapts to the file's language.

## Markdown reader — title-bar toggle between code and rendered view
When the open file is **Markdown** (`.md`/`.markdown`), show a **title-bar icon that flips between two modes**: **code** (the raw editable text, as now) and **reading** (the rendered document — headings, bold/italic, lists, links, code blocks, tables, images). The toggle should appear **only for Markdown files** (gate on syntax/extension), remember the last-used mode, and render with the active theme so reading mode matches the editor's look. Reading mode is view-only; switching back to code returns to the editable buffer. Decide renderer: SwiftUI's `Markdown`/`AttributedString` for the common subset (lightweight) vs. a fuller engine (e.g. WKWebView + a Markdown lib) for tables/images/syntax-highlighted fences. Nice-to-haves: live-update reading mode as you type in a split, and reuse the same toggle pattern for other previewable types later (HTML, CSV).

## Draft Search — live preview while arrowing through results (PRP #2/#26 follow-up)
In the ⌘K Draft Search panel, arrowing through the results should **preview the highlighted draft live** so you can skim them without committing. Today moving the selection (↓/↑) opens the draft in a **new window per result**, which piles up windows as you browse. Instead: keep a **single reusable preview window** (or an in-panel preview pane) that swaps its content to the currently-highlighted draft as you arrow down/up — no new window per step. Open-for-real (Return / double-click) promotes the preview to a normal editor window; dismissing the panel (Esc) closes the throwaway preview. Decide preview surface: (a) one reused floating preview window, or (b) a Quick-Look-style pane inside the panel (lighter, no window churn — likely better).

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
