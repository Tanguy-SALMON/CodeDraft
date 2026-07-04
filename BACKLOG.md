# Backlog

> Done: PRP #6 (app icon), #7 (dark themes), #12 (Favorites), #13 (shortcuts),
> #15 (office extraction), #16 (minimap), #19 (find & replace upgrade),
> #20 (AI chat), #22 (grammar trim), #23 (Smart Open & Run), #29 (Paste-to-Draft)
> — see BACKLOG-DONE.md.

## Landing page — Text Editor vs IDE positioning bar

Add a **visual positioning statement** to the landing page — a single, scannable graphic
that makes CodeDraft's identity crystal clear and pre-empts the "is this an IDE?" question.

**The concept:** a horizontal spectrum bar labelled "Text Editor ←──────→ IDE", with a
marker placed firmly in the text-editor zone, roughly 15–20% of the way in. Not Notepad.
Not VS Code. Somewhere between BBEdit and Sublime.

```
Text Editor ●────────────────────────────── IDE
            ↑
         CodeDraft
```

Below the bar, two short columns explain what's on each side:

**Text editor things CodeDraft does:**
- Opens any file, always — text, binary, archive, office doc, database, image
- Auto-saves everything you type as a searchable draft archive
- Immersive themes, minimap, editor grid, change markers
- AI chat inline — ask about the file, not a project
- Blazing fast open on files of any size

**Things that look like IDE but aren't bloat:**
- Run scripts → one button that runs the file. No build system, no project, no config.
  Just "run this Python / shell / Swift / Go file right now." That's a calculator feature,
  not an IDE feature.
- Office & archive extraction → open any container as readable text. Text editor thing.
- Semantic draft search → find anything you've ever written. Text editor thing.

**What CodeDraft deliberately does NOT do:**
- No project model, no workspace, no `.codedraft` project file
- No debugger, no breakpoints, no call stack
- No language servers, no inline errors, no auto-import
- No package manager integration
- No git UI beyond change markers (show what changed, revert a line — done)

**Where to put it on the page:**
After the two founding ideas (open anything / save everything), before the feature cards.
One section, maybe 200px tall. The bar itself is CSS — a gradient or a simple positioned
dot on a line. No heavy graphics. Mobile-friendly (stack the two columns vertically).

**Why this matters:** every power user who lands on the site is deciding "do I already
have this covered by VS Code?" The bar answers in two seconds. CodeDraft wins on
*feel* and *speed* and *the wild features no IDE ships* — the bar is the hook that
makes them read further.

---

## Landing page — rewrite hero with the two founding ideas

The current `index.html` hero describes *features*. Rewrite it to lead with the **two problems CodeDraft was built to solve** — the user's actual origin story:

**1. Open anything.** There is always a way to read a file — a zip (unzip it), a binary (hex dump it), an office doc (extract it), a compiled object (disassemble it). You should never see "this file cannot be opened." Just drag any file onto the dock icon: CodeDraft finds a way.

**2. Save everything you write.** A piece of code, credentials, a command line, an email draft, a comment — anything you type deserves to be saved automatically and findable instantly. CodeDraft auto-archives every scratch document and gives you a powerful search (exact, prefix, fuzzy, semantic) to get anything back.

These two ideas are the founding motivation. The hero + "Why CodeDraft?" section should open with them before listing individual features. Keep the existing visual language (rb rainbow palette, halo logo, gradient-border cards) — only the copy changes.

---

## What we plan to do — roadmap / north star
The coarse direction; the detailed, actionable items live below.
- **Better website** — keep evolving the marketing site + docs (richer feature pages, screenshots, the new DOCUMENTATION page).
- **Better module system** — grow the out-of-process plugin system (PRP #32) into something easy to write, install, and share.
- **Better logging & reporting** — clearer run/diagnostic output, ideally visual (diagrams / timelines) instead of plain text dumps.
- **Pack into an executable** — bundle a script + its runtime straight into a standalone executable, no external setup.
- **Better static checkers per language** — built-in linting / static analysis that adapts to the file's language.

## Title-bar rename — change the file extension freely (PRP #18)
Renaming via the title-bar popover won't let you change the **extension**: `filter.txt` → `filter.json` becomes `filter.json.txt` because AppKit re-appends the document type's canonical extension (the type resolves to a dynamic UTType that falls back to `.txt`). Let the user type any name, extension included, so a plain-text editor treats every file as text regardless of extension; the chosen extension should then drive the syntax (via `synchronizeFileType` / `SyntaxManager.settingName`). First attempt: override `Document.fileNameExtension(forType:saveOperation:)` to return `nil` (no canonical extension to enforce). If macOS ignores `nil` there, fall back to a **custom rename** — intercept the move and write exactly what was typed (the core of PRP #18). Watch the edge case: a name with no extension should save literally (e.g. `filter`), not force `.txt`.

## AI Chat — make chat history selectable & copyable (PRP #20 follow-up)
Right now you **can't select or copy anything from the AI chat transcript** — not a line, not a code block, not a snippet of a past reply. This is very annoying: you ask Claude for code or a command and then can't lift it out. Make the message history selectable text: drag-select across messages, ⌘C to copy, and a per-message / per-code-block **Copy** button (hover affordance) for one-click grab. Should cover both the user's prompts and Claude's replies, preserving code formatting on copy.

## Draft Smart Search — live weight-tuning debug overlay (PRP #26 follow-up)
PRP #26's ranking is a **weighted ensemble**: a handful of magic numbers decide how results are ordered — the signal weights (exact 1.0 / prefix 0.9 / stem 0.8 / trigram 0.7), the **trigram gate** (0.5 — below it a trigram hit doesn't count), the **score floor** (0.45 — below it a draft is dropped as "no match"), the **title boost** (×1.15) and the **exact-phrase bonus** (+0.2). Good defaults are shipped, but the *right* values only reveal themselves against a real archive, and re-building the app to try each number is far too slow a loop.

**The idea:** a hidden, debug-only overlay on the ⌘K Draft Search panel that exposes these constants as **live sliders**, re-scoring the current query on every change so you *see* results re-rank in real time.
1. **Gated** — compiled only in debug builds (`#if DEBUG`) and/or behind a hidden gesture/shortcut (e.g. ⌥-click the search field), so it never ships to normal use.
2. **Live** — sliders bound to the in-memory weight constants; changing one re-runs `DraftSearchIndex.drafts(matching:)` for the current query immediately (no rebuild, no relaunch).
3. **Inspectable** — show each result's **per-signal score breakdown** (which tier fired, the trigram overlap value, the final blended score) so you understand *why* a row ranks where it does.
4. **Exportable** — a "copy current weights" button dumps the tuned constants as a Swift snippet to paste back as the new defaults.

Goal: turn weight tuning from a rebuild-guess-rebuild chore into a 30-second live session, then bake the winning numbers in as constants. (Also the natural home for tuning PRP #28's semantic blend weight later.)

## Editor grid — align rows to the line height and underline the text
The graph-paper background grid (PRP #3, `showsEditorGrid` / `editorGridEveryColumns`) currently draws on a fixed pitch that ignores the document's typography. Make the grid's **row spacing equal the editor's line height** so every horizontal rule lands on a text baseline — and, if achievable, position each rule so it sits **right under the glyphs** (as if underlining each line), not floating between lines. The vertical lines should track the character advance where it makes sense. Net effect: the grid becomes ruled-paper that the text actually writes *on*, instead of a decorative overlay that drifts out of phase with the lines.

## Status bar — show selection counts while text is selected
The bottom status bar (the "ilot") always shows the **whole-document** character and word counts. When the user has a **selection**, switch those figures to the **selection's** character and word counts instead (like Xcode / VS Code), so you can measure a highlighted passage at a glance. Revert to the document totals when the selection collapses back to a caret. Ideally label it subtly (e.g. "12 chars, 3 words selected") so it's clear the numbers refer to the selection.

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


When I compile, I still have some refernece to the forked  projet corEditor:
CompileSwift normal arm64 (in target 'CotEditor' from project 'CodeDraft')


Please add in home page:
The need add the history:
I neded 2 things:
- Open what ever the file: There is aevry time a way to read a zip (just unzip it)m, a binay (just display the binary), r what ever the file. There is every time a way. Just drag oand drop the file in the top bar icon: It will be every me opened

- Save what ever I write: A piece of code (Cherry on the cake, you can run it), credential, command line, email draft, comment, or what ever I write, I wanted a automatic way to save every thing, and a easy way to find them back (Very advanced search feature has been implemented)
