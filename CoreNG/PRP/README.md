# CoreNG Feature-Port PRPs

One PRP per CodeDraft feature (catalog source: `DOCUMENTATION.html` / `index.html`).
Each describes: what it is, the v1 implementation, current CoreNG status, a port plan
against the HostKit seams, and test scenarios.

**Status legend:** ✅ PORTED · 🟡 PARTIAL · ❌ MISSING · difficulty N/5 (5 = hardest).

## Two modes
| PRP | Feature | Status |
|---|---|---|
| [P01](P01-draft-mode.md) | Draft mode | 🟡 2/5 — baseline ported; no explicit "mode" turning draft tools off for file-backed docs |
| [P02](P02-project-mode.md) | Project mode | ❌ 5/5 — no file tree / file-swap-in-window; folder drop only beeps |

## Draft features
| PRP | Feature | Status |
|---|---|---|
| [P03](P03-auto-save-drafts.md) | Auto-save to drafts | ✅ — archive loop works; missing system-sleep flush |
| [P04](P04-smart-naming.md) | Smart naming | 🟡 — slug works; no language-aware extension/shebang skip |
| [P05](P05-auto-tags.md) | Auto-tags & classify | 🟡 — tags computed but discarded (not persisted/surfaced) |
| [P06](P06-typo-proof-search.md) | Typo-proof search | 🟡 — 5 lexical signals; no Damerau/stem, no semantic signal, preview-only index |
| [P07](P07-silent-close.md) | Silent close | ✅ — no Save modal; archives on willClose |
| [P08](P08-paste-and-run.md) | Paste & run | ✅ — capture→name→save→run; one `existingText` bug to fix |
| [P09](P09-title-bar-rename.md) | Title-bar rename | ❌ 4/5 — not NSDocument-based; needs accessory rename + disk move |

## Writing & editing
| PRP | Feature | Status |
|---|---|---|
| [P10](P10-multi-cursor.md) | Multi-cursor | ✅ (2026-07-04) ⌘D + ⌘⇧L + ⌘-click all work now — the old ⌘D was a no-op (model never reached the real NSTextView); rebuilt directly on `selectedRanges`. Missing: vertical caret stacking, column select. |
| [P11](P11-find-replace.md) | Find & replace | ✅ (2026-07-04) shipped on its own `setSearchHighlights` seam, **not** gated by DecorationStore — highlight-all, next/prev, replace/replace-all, case-preserving, in-selection scope, minimap markers. Remaining: no ⌘G history dropdown. |
| [P12](P12-syntax-highlighting.md) | Syntax highlighting | 🟢 coverage done (2026-07-04): 79 languages / 306 extensions, 12 dedicated lexers + 15 keyword sets, shebang + special-filename detection (see `CoreNG/README.md`). Remaining: deeper per-language grammars (incremental). |
| [P13](P13-reformat-code.md) | Reformat code | 🟡 2/5 — spine solid; ~6 formatters + syntax routing missing |
| [P14](P14-minimap.md) | Minimap | 🟡 2/5 — scroll/drag/eligibility/persistence/outline-labels done; blocks are flat-color per-line bars, not per-token syntax-colored text |
| [P15](P15-editor-grid.md) | Editor grid | ✅ 1/5 — works; cells not square, no theme tint/persistence |
| [P32](P32-smart-indentation.md) | Smart indentation (Python-first) | ⬜ not started — Tab→spaces, Enter copies/extends indent after `:`, Backspace removes a level, per-file sniff, one status-island chip; new feature, not a v1 port |
| [P33](P33-markdown-read-mode.md) | Markdown read mode | ✅ (2026-07-04) contextual book toolbar switcher + ⇧⌘M → themed WKWebView reading page over the editor pane (`setReadModeToggle` seam, in-tree md→HTML renderer, live re-render with scroll kept, links → browser); new feature, not a v1 port |

## AI assistant
| PRP | Feature | Status |
|---|---|---|
| [P16](P16-ai-code-generation.md) | AI code generation | 🟡 4/5 — chat works; `.done` never reconciles disk→buffer |
| [P17](P17-agentic-editor.md) | Agentic editor | 🟡 4/5 — change-markers built but **unwired**; needs reconcile + DecorationStore→view |
| [P18](P18-keyboard-first-chat.md) | Keyboard-first chat | ✅ 1/5 — at parity |

## Open, run & convert
| PRP | Feature | Status |
|---|---|---|
| [P19](P19-one-button-run.md) | One-button run | 🟡 2/5 — router + scratch-run done; no named-runner catalog/seed |
| [P20](P20-open-anything.md) | Open anything | 🟡 3/5 — office + window-drop work; no archive/binary open-as-project |
| [P21](P21-unpack-repack.md) | Unpack & repack | ❌ 3/5 — no extract/repack; needs `.openFolder` (ties to P02) |
| [P22](P22-office-to-text.md) | Office docs to text | ✅ 1/5 — OOXML/ODF/PDF/legacy work; missing iWork |
| [P23](P23-peek-binary-hex.md) | Peek inside any binary | ❌ 2/5 — metadata stub only; needs hex+ASCII dump |

## Workspace & looks
| PRP | Feature | Status |
|---|---|---|
| [P24](P24-twelve-dark-themes.md) | Twelve dark themes | 🟡 — 12 variants ported; whole-window tint absent (Theme has no bg/accent) |
| [P25](P25-pin-on-top.md) | Pin on top | ❌ 2/5 — no floating-window code; ~40-line feature |
| [P26](P26-menu-bar-favorites.md) | Menu-bar favorites | ✅ — present; dedupe two favorites stores |
| [P27](P27-huge-files-performance.md) | Stays fluid on huge files | ✅ — mmap/piece-table + policy routing + chunked search |
| [P29](P29-hex-image-preview.md) | Hex ⇄ picture live preview | ❌ 4/5 — contextual toolbar switcher + image decode over the hex view; edit bytes → glitch pixels |
| [P31](P31-performance-benchmarks-website.md) | Performance benchmarks on the website | 🟡 2/5 — PRP written, layout mocked up in `perf-suggestions.html`; `Bench report` JSON exporter + site wiring not yet built |

## Roll-up
- ✅ **Ported (9):** P03, P07, P08, P10, P15, P18, P22, P26, P27
- 🟡 **Partial (13):** P01, P04, P05, P06, P11, P12, P13, P14, P16, P17, P19, P20, P24
- ❌ **Missing (5):** P02, P09, P21, P23, P25

## Cross-cutting keystones (unblock several PRPs at once)
1. **Wire `DecorationStore` → live `DocumentView`** (`decorationSource` + `DecorationClickRecognizer`) — unblocks P11, P17. (P14's scroll binding shipped directly via `WindowSurfaces` seams, bypassing this keystone.)
2. **Chat edit reconcile** — on `.done`, re-read disk and `applyEdit(provenance:.ai, emittingTo: ctx.changes)` — unblocks P16 + P17.
3. **`OpenOutcome.openFolder` + file-swap-in-window** — unblocks P02, P20, P21.
</content>
</invoke>
