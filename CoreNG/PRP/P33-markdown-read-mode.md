# P33 — Markdown Read Mode

**Status:** ✅ shipped 2026-07-04 (commit `b49da49`). New CoreNG feature, not a v1 port.

## What it is

When the open document is Markdown, a contextual toolbar switcher (book glyph) and **⇧⌘M**
toggle a rendered, book-like "read mode" over the editor pane — Safari-Reader-comfy typography,
styled by the live editor theme. Toggling back (`</>` glyph, "Show Source") returns to the editor.

## User experience

- The **book** toolbar button only exists while a Markdown document is front
  (`md / markdown / mdown / mkd / mdx`); non-Markdown docs never see it.
- Click (or ⇧⌘M) → the rendered page cross-fades in over the editor; content rises + fades
  (CSS `reveal` keyframe, honours Reduce Motion).
- **Typography:** serif body (New York/ui-serif) 17px/1.75, sans headings, 44rem centered
  measure, generous padding — reading, not editing.
- **Theme-native:** background, text, links, selection wash, code panels, table chrome all
  derive from the active theme (`MarkdownHTML.palette(from: Theme)`); switching theme
  restyles the open page live.
- **Live preview:** buffer edits re-render (250 ms debounce) and **preserve the scroll
  position** (captures `window.scrollY` pre-render, restores in `didFinish`).
- Links open in the **default browser** (`decidePolicyFor` cancels `.linkActivated`);
  the preview never navigates away. Relative images resolve beside the file
  (`loadHTMLString(_, baseURL: fileFolder)`). Pinch-zoom enabled.

## Architecture

Mirrors `HexImageFeature` (P29): AppFeature → per-document controller → overlay mounted
through `WindowSurfaces` seams.

| Piece | File |
|---|---|
| Feature + controller (WKWebView overlay, debounce, scroll-keep, link policy) | `Editor/Sources/Features/Markdown/MarkdownReadFeature.swift` |
| Renderer + themed stylesheet | `Editor/Sources/Features/Markdown/MarkdownHTML.swift` |
| New seam `setReadModeToggle(available:reading:)` | `Editor/Sources/HostKit/Surfaces.swift` |
| Toolbar switcher `tbRead` ("readMode"), glyph book ⇄ `</>` | `Editor/Sources/AppShell/EditorWindowController.swift` |
| Roster registration | `Editor/Sources/Features/FeatureBootstrap.swift` |

- Command id: `markdown.readMode.toggle`, shortcut ⇧⌘M (dispatched by `CommandKeyDispatcher`).
- Overlay pins to `ctx.surfaces.editorPaneOverlay?()` — covers the text area only, never the
  toolbar/sidebar (same seam as the P29 image preview).
- The toolbar seam resets to hidden on document wire (like `setImageToggle`) so an in-place
  navigator switch to a non-Markdown doc drops a stale switcher.
- Render cap 8 MB (`readCap`) — never materializes more; no core-module edits, Features/UI only.

## Renderer notes (`MarkdownHTML`)

Deliberately **not** spec-complete CommonMark — in-tree, zero dependencies, covers what real
READMEs use:

- Blocks: `#…######` headings, paragraphs, fenced code (``` / ~~~ with language class),
  blockquotes (nested, recursive), `-*+`/`1.` lists nested by 2-space indent with lazy
  wrapped lines, task items `[ ]`/`[x]` → accent checkboxes, pipe tables (header +
  `---|---` separator), `---` rules.
- Inline: code spans extracted FIRST (their content is never restyled), then escape,
  images before links (same bracket syntax), autolinks `<http…>`, `**`/`__` bold,
  `*`/`_` italic (word-boundary guarded), `~~` strike.
- Palette: bg from `theme.background`, accent from `theme.accent ?? caretColor`; luminance
  picks light/dark fg/faint; code panel = bg shifted ±5%.

## Test scenarios

1. Open a `.md` file → book button appears; open a `.py` → it doesn't.
2. ⇧⌘M → rendered page fades in; headings/lists/tables/code blocks styled; ⇧⌘M again → source.
3. Switch theme while reading → page recolors (bg, links, selection) without losing place.
4. Edit the source mid-document while read mode shows, wait ~¼ s → page updates, scroll held.
5. Click an `https://` link → opens in the default browser, preview unchanged.
6. A doc with relative image `![x](img/a.png)` next to the file → image renders.
7. Untitled scratch (no `.md` name) → no toggle (eligibility is name-based).

## Known limits / follow-ups

- Eligibility is probed once at wire time — a scratch saved *as* `.md` later won't grow the
  toggle until reopened.
- No syntax highlighting inside fenced code blocks (class emitted, no highlighter attached).
- No footnotes / definition lists / raw-HTML passthrough (escaped on purpose).
- Reading position is preserved across re-renders but not across toggle off→on (fresh render
  scrolls to top by design).
