# Backlog

> Done: PRP #6 (app icon), #7 (dark themes), #12 (Favorites), #13 (shortcuts),
> #15 (office extraction), #16 (minimap), #19 (find & replace upgrade),
> #20 (AI chat), #22 (grammar trim), #23 (Smart Open & Run) — see BACKLOG-DONE.md.

## Link detection — make fully async + off by default + optimize
`URLDetector` (`CodeDraft/Sources/Scanners/URLDetector.swift`) scans the whole document with `NSDataDetector` to make URLs clickable. It's partly deferred (1.5 s after first key window, 0.5 s debounce on edits) but still runs the detector on the **main actor** over the full text, which is costly on large files.
1. **Off by default** — add a `UserDefaults` key (e.g. `enableLinkDetection`, default **false**) with a toggle in **General/Edit settings**. When off, never instantiate `URLDetector` (gate its creation at the call site in `EditorTextView`).
2. **Truly async** — move the `NSDataDetector` scan off the main actor (detached/background), only hopping back to the main actor to apply link attributes; chunk very large documents and yield between chunks.
3. **Optimize** — profile on multi-MB files; consider scanning only the visible range + edited ranges incrementally instead of the whole document.

## Paste-to-draft — auto-detect language, save to a drafts folder, runner-ready
When the user pastes a snippet of code into a new/empty document, automatically:
1. **Detect the language** from the pasted content (shebang, syntax heuristics, or tree-sitter) and set the syntax + file extension accordingly (e.g. Python → `.py`, bash → `.sh`).
2. **Save the draft to a dedicated drafts folder** on disk (e.g. `~/.local/share/codedraft/drafts/` or `~/Library/Application Support/CodeDraft/drafts/`) with a sensible auto-name, instead of leaving it untitled in memory.
3. **Make it runner-ready** — since it's now a real file on disk with a known language, the toolbar Runner can run it immediately (pick the right runner by extension).

Goal: paste code → it's instantly a named, saved, syntax-highlighted, runnable draft with zero clicks.

## Repack button — recompress extracted documents
After opening a PDF/Office file via decompression (PRP #11 Smart Binary Open, PRP #15 Office Extraction), the user edits the readable text. Add a **Repack** button/action that recompresses the edited content back into the original container format (docx/xlsx/pptx/pdf/zip) and saves it. Must preserve the original archive structure and only swap the edited parts.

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

## General "make app premium" pass
Global code quality and UX review. Remove rough edges, tighten interactions, polish animations and transitions.

## SIMPLIFY — full codebase decomplexification
Systematic pass: remove unnecessary try/catch, remove dead fallbacks, simplify error handling, apply KISS throughout. Use fast sub-agents per module.
