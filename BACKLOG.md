# Backlog

> Done: PRP #12 (Favorites in status bar), PRP #13 (keyboard shortcuts),
> PRP #15 (office/Adobe readable extraction) — implemented; see BACKLOG-DONE.md.

## Paste-to-draft — auto-detect language, save to a drafts folder, runner-ready
When the user pastes a snippet of code into a new/empty document, automatically:
1. **Detect the language** from the pasted content (shebang, syntax heuristics, or tree-sitter) and set the syntax + file extension accordingly (e.g. Python → `.py`, bash → `.sh`).
2. **Save the draft to a dedicated drafts folder** on disk (e.g. `~/.local/share/codedraft/drafts/` or `~/Library/Application Support/CodeDraft/drafts/`) with a sensible auto-name, instead of leaving it untitled in memory.
3. **Make it runner-ready** — since it's now a real file on disk with a known language, the toolbar Runner can run it immediately (pick the right runner by extension).

Goal: paste code → it's instantly a named, saved, syntax-highlighted, runnable draft with zero clicks.

## HTML files — Run opens in the browser
When the current document is an HTML file and the user clicks **Run** (the toolbar Runner), open the file in the default web browser instead of running it through a language runner. Detect by extension (`.html`/`.htm`) and `open` the file URL in the browser.

## Repack button — recompress extracted documents
After opening a PDF/Office file via decompression (PRP #11 Smart Binary Open, PRP #15 Office Extraction), the user edits the readable text. Add a **Repack** button/action that recompresses the edited content back into the original container format (docx/xlsx/pptx/pdf/zip) and saves it. Must preserve the original archive structure and only swap the edited parts.

## Premium icons + muted animations in Settings
Replace the settings tab icons with more distinctive/weird premium icons. Add muted hover animations and an idle animation. The Settings window should feel premium.

## Score / audit settings usefulness
Go through every settings pane and rate usefulness. Remove or hide low-value options (e.g. some font family details, obscure format options).

## Optimize build / compilation speed
Investigate faster linker (e.g. `lld`), incremental build improvements, or other xcodebuild flags to reduce compile time.

## Tree-sitter: review arrangement + update to latest
Check if the current tree-sitter integration is optimal (parser list, grammar versions). Update to the latest available version of every component.

## PRP #10 — Inline Find & Replace (PRP file is empty)
`PRP/10.PRP-Inline-Find-Replace.md` exists but is empty. Write the PRP and validate the current implementation covers it fully.

## CMD+D behavior — review or remove
Unclear what Cmd+D does today. Audit: if it's a stale Vim-style binding with no value, remove it.

## General "make app premium" pass
Global code quality and UX review. Remove rough edges, tighten interactions, polish animations and transitions.

## SIMPLIFY — full codebase decomplexification
Systematic pass: remove unnecessary try/catch, remove dead fallbacks, simplify error handling, apply KISS throughout. Use fast sub-agents per module.
