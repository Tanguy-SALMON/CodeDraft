# PRPs — Executable Work Plan for the macOS Text Editor Core

This folder turns [`../PRP.md`](../PRP.md) (the *behavioral contract*) into an **AI-executable work
plan**: small, ordered, verifiable steps. Each file is a Product Requirement Prompt — feed it to a
coding assistant and it can build that feature on the first pass.

## How to use

1. Read **[PRP-00-overview.md](PRP-00-overview.md)** first — it locks the tech stack, module layout,
   conventions, glossary, the reference corpus, and the house template every other PRP obeys.
2. Execute the per-feature PRPs **in dependency order** (below). Do not start a PRP until every PRP
   it depends on is `Status: DONE` and its "Definition of done" checklist is fully ticked.
3. Each PRP ends with **Tests** + **Manual verification** — run them before marking it DONE.

## Execution order

| # | PRP | Module(s) | Depends on | Delivers |
|---|-----|-----------|------------|----------|
| 00 | [Overview & conventions](PRP-00-overview.md) | — | — | Stack, layout, template, glossary, corpus |
| 01 | [Document buffer](PRP-01-document-buffer.md) | BufferKit, Bench | — | mmap + piece table + line index + benchmark harness (P2/P3/P8/P9) |
| 02 | [Viewport renderer](PRP-02-viewport-renderer.md) | RenderKit | 01 | Viewport-only draw, caret, selection, scroll (P3/P4/P5) |
| 03 | [Text editing](PRP-03-text-editing.md) | EditKit | 01, 02 | Typing, coalescing undo/redo, multiple cursors (P3) |
| 04 | [File I/O](PRP-04-file-io.md) | FileKit | 01 | Open/encoding/LF-normalize/atomic save/FS-watch (P2/P11) |
| 05 | [Syntax highlighting](PRP-05-syntax-highlighting.md) | HighlightKit | 01, 02 | Tree-sitter incremental highlight + degradation + theming (P5/P6) |
| 06 | [Search](PRP-06-search.md) | SearchKit | 01, 03 | Streaming find/replace, literal + regex (P7/P8) |
| 07 | [Code presentation](PRP-07-code-presentation.md) | RenderKit | 01, 02, 03 | Gutter/line numbers, soft-wrap, invisibles, indentation |
| 08 | [macOS shell](PRP-08-macos-shell.md) | AppShell | 02, 03, 04 | Status-bar agent, native menus, lifecycle, drag-drop (P1/P10) |
| 09 | [Spotlight palette](PRP-09-spotlight-palette.md) | AppShell | 08 | Spotlight-style command modal (P12) |
| 10 | [Adaptive engine tiers](PRP-10-adaptive-engine.md) | ProfileKit | 02, 04, 05, 06 | DocumentProfile → Policy → Rich/Fast/Scan engines (wires it all) |

```
01 ─┬─→ 02 ─→ 07
    ├─→ 03
    ├─→ 04
    ├─→ 05  (needs 01,02)
    └─→ 06  (needs 01,03)
02,03,04 ─→ 08 ─→ 09
02,04,05,06 ─→ 10
```

## Owner overrides (baked into every PRP)

- **Line endings:** detect → normalize to **LF** internally → write back in original style on save.
  One path, no LF/CRLF/CR conversion UI.
- **Performance:** always maximum. **No** battery/power/thermal throttling, no energy budgets.
- **macOS only.** No cross-platform layers; Apple frameworks used directly.

## Coverage

Together the PRPs claim every behavior in `../PRP.md` §2–§6 and every perf target P1–P12 in §7.
See each PRP's **Contract coverage** section for the exact mapping, and `../PRP.md` §10 for the final
acceptance checklist.
