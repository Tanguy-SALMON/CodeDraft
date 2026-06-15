# CodeDraft — Feature Reference

A detailed catalogue of what CodeDraft adds, changes, and removes relative to
[CotEditor](https://github.com/coteditor/CotEditor). For the short version see
[README.md](README.md). Requires macOS 26+.

CodeDraft keeps CotEditor's native text engine, syntax highlighting, encodings,
Folder Find, the Outline inspector, and open/save — and rebuilds the feature set
around a dark, keyboard-driven, "do the obvious thing" workflow.

---

## Appearance

- **Dark-only.** The whole app is forced to Dark — editor, Save/Open dialogs,
  alerts, menus, and Settings — regardless of the system setting.
- **12 dark themes** (Black Magic Forest, Future Neon, LSD Harmonic, Sand and Sun,
  …). All stock CotEditor themes are removed; every theme shares one dark
  background.
- **Theme accent color.** Buttons, toggles, sliders, menus, focus rings, and HUDs
  tint to the active theme's accent color instead of the macOS system accent.
- **Editor grid.** Optional graph-paper grid with square cells, colored from the
  theme.
- **Minimap.** VS Code-style scaled document overview on the right edge; on by
  default, shown only when the content overflows the window, and switched off
  automatically on very large files (see [Syntax Highlighting](#syntax-highlighting)).
  Toggle in Settings → Window.
- **Fonts.** The picker offers a curated set of monospace fonts (JetBrains Mono,
  Fira Code, Source Code Pro, Hack, Cascadia, Monaspace, Commit Mono, Geist Mono,
  Departure Mono). See [FONTS.md](FONTS.md) to install them.
- **App icon.** Layered CodeDraft "C" mark (the C dissolving into a grid of
  squares); the build repaints the gradient with a fresh random color on each build.

## Editing

- **Multi-cursor.** `⌘D` adds the next occurrence of the word/selection as a new
  cursor (repeat to edit many at once); `⌘⇧L` selects all occurrences.
- **Duplicate Line** moved to `⌘⇧D` (freeing `⌘D` for multi-cursor).
- **Reformat Code** (`⌃⌥F`) — see [Reformat / Beautify](#reformat--beautify) below.
- **Line endings.** When a document mixes line endings, the alert lets you choose
  the target style — Unix/macOS/Linux (LF), Windows (CRLF), or Classic Mac OS
  (CR) — and explains each, instead of silently forcing the most common one.
  (Note: modern macOS uses LF, same as Linux; CR is legacy.)
- **Encodings** and standard open/save are inherited from CotEditor unchanged.

## Find & Replace

- **Inline bar** (`⌘F` find, `⌘R` replace) — VS Code-style, replacing CotEditor's
  separate find window.
- Match count, **regular expressions**, match case, whole word, find in selection,
  escape sequences (`\n`, `\t`, `\u{…}`), and a **search-history dropdown**.
- **Case-preserving replace** (match the case shape of each hit).
- **Replace All** shows a live count and a non-blocking "Replaced N" toast; one
  `⌘Z` reverts the whole replacement.
- **Find across all open documents.**
- **Folder Find** (multi-file search with a results list in the sidebar) is kept.
- **Outline inspector** (symbol list) is kept.

Find menu shortcuts: `⌘G` next, `⌘⇧G` previous, `⌘⇧F` find all, `⌘E` use selection
for find, `⌘L` focus editor, `⌥⌘L` go to line.

## Reformat / Beautify

`⌃⌥F` (or **Format ▸ Reformat Code**) reformats the whole buffer in a single undo
step, routed by the document's language:

| Language | Tool | Needs install? |
|---|---|---|
| XML, SVG, DTD | native (`XMLDocument`, with `xmllint` fallback) | no |
| JSON | native, order-preserving pretty-printer | no |
| HTML, Vue, JavaScript, TypeScript, CSS, Markdown, YAML | `prettier` | yes (or runs via `npx -y prettier`) |
| PHP | `php-cs-fixer` → `phpcbf` (PSR-12) | yes |
| C, C++, Objective-C, Java | `clang-format` | yes |
| Go | `gofmt` | yes |
| Rust | `rustfmt` | yes |
| Python | `black` | yes |
| anything else | — (honest "no formatter for X" message) | — |

- External tools are resolved from your **login-shell PATH** (`$SHELL -ilc`), never
  a hardcoded Homebrew path; a missing tool shows a one-line install hint instead
  of failing silently.
- Indent width, tabs-vs-spaces, and HTML print-width are configurable in
  Settings → Format ▸ Reformat Code.

Installing the external formatters (no Homebrew required):

```sh
pipx install clang-format     # C / C++ / Objective-C / Java
pipx install black            # Python
composer global require friendsofphp/php-cs-fixer   # PHP (or download php-cs-fixer.phar)
```

(`prettier` needs no install if you have Node — it runs via `npx -y prettier`;
`gofmt`/`rustfmt` ship with the Go/Rust toolchains; XML/JSON are built in.)

## Running & Opening

- **Smart Open & Run** — the toolbar play button acts on the current file by type,
  **always saving first** and reporting what it did with a frosted HUD:
  - **Scripts** (`.py`, `.sh`, `.zsh`, `.mjs`/`.cjs`/`.js`, `.ts`, `.rb`, `.pl`,
    `.php`, `.lua`, `.swift`, `.r`, `.go`, … or any file with a `#!` shebang) run
    in a terminal with the interpreter auto-detected — **zero configuration**.
  - **Office/extracted documents** reopen in their native app.
  - **Everything else** opens in the system-default app (e.g. HTML → browser); if
    CodeDraft itself is the default, it reveals the file in Finder rather than
    doing nothing.
- **Configurable runners.** Named commands (e.g. `python3 $FILE`) still live in
  Settings and launch in Ghostty, iTerm2, or Terminal — running as a login shell
  (full PATH), cd'ing to the file's directory, and reporting exit code + run time.

## Files, Archives & Documents

- **Open archives.** Opening a `.zip`, `.tar.gz`, `.gz`, `.deb`, `.jar`, `.epub`,
  etc. extracts it and opens it as a project; failed extractions are recovered.
  Single-file gzips (e.g. `.sql.gz`) are decompressed and opened directly.
- **Busy indicator.** Long operations — extracting a large archive or Office file,
  opening a big document — show a loading HUD, and drag-and-drop onto the menu-bar
  item is refused until the work finishes, so a slow open can't be stacked up.
- **Open documents as text.** `.pdf`, `.docx`, `.xlsx`, `.pptx`, `.odt`, … are
  extracted *and* converted to readable text: Word → text, Excel → CSV per sheet,
  PowerPoint → slide text, PDF → page text.
- **Paste-to-Draft.** Paste (or drop) a code snippet into a fresh, empty window and it
  becomes a real draft with zero clicks: the language is **auto-detected** and the editor
  **colors itself** (shebang/`<?xml`, then a conservative content heuristic for Python, JS/TS,
  PHP, HTML, JSON, SQL, CSS, Go, Rust, C/C++, Java, Swift, YAML, shell); the draft is **named
  from its content** — a Unix slug of the first line (`fetch-the-user-profile-from-the-api`)
  instead of "untitled" — and saved straight to the archive; and the **play button runs it
  immediately** from the archive (by shebang or detected language), no Save dialog first. A
  brief frosted toast confirms "<Language> draft saved".
- **What counts as a draft (and what doesn't).** The draft archive — and therefore
  **Draft Search** (⌘K) — holds only **unsaved scratch** you never named (untitled windows,
  pasted snippets) plus drafts you previously created there. **Opening an existing file from
  disk (e.g. `notes.md`) does _not_ copy it into the archive**: it keeps living at its own
  path, so it won't appear in Draft Search even after you edit and close it. This is by design —
  a saved file already has a home, and duplicating it into the archive would create stale
  second copies. To get back to a file you opened, use the menu-bar **Previous Files** history
  (which merges drafts *and* opened-file recents), not Draft Search.
- **Menu-bar launcher.** A status-bar icon opens a menu with **New Draft**, **Open…**,
  your **Favorites**, and a unified **Previous Files** history. Drop a file on the icon
  to open it; drop a folder to open it as a project. `⌘Q` hides the app and keeps the
  icon; quit from the menu.
- **Unified history.** The **Previous Files** section merges two sources, newest-first:
  the **drafts you created/edited** (read live from the on-disk draft archive) and the
  **files you opened** from disk (macOS recents). Because drafts never become macOS
  "recent documents", they used to be invisible here — now the archive *is* the history,
  so the list reflects everything you've actually worked on. Each row reopens the file
  (drafts get a document glyph, opened files a clock glyph); the list refreshes every
  time the menu opens.
- **Favorites.** Pin files with `⌘⇧B` for one-click access from the menu.
- **Clean shutdown.** `⌘Q` only *hides* the app to the menu bar, but a **system logout,
  restart, or shutdown is honored** — the app saves and quits instead of cancelling the
  logout (no more "CodeDraft interrupted logout"). System termination is detected via the
  power-off notification and the quit Apple-event's reason; sleep is unaffected (macOS
  doesn't quit apps to sleep).

## AI

- **Claude chat panel** in the inspector (first tab), backed by the local **Claude
  Code CLI** run as a subprocess. Requires the `claude` command on your PATH; the
  local build disables the App Sandbox so it can be spawned.

## Syntax Highlighting

Tree-sitter grammars for **16 languages** are vendored in-tree for rich,
reproducible highlighting: Bash, C, C++, CSS, Go, HTML, Java, JavaScript, Lua,
Make, Markdown, PHP, Python, Rust, Swift, TypeScript. The SQL, Scala, LaTeX,
Kotlin, C#, and Ruby tree-sitter grammars were dropped to shrink the binary
(−34 MB).

About **70 more languages** highlight through CotEditor's bundled regex
definitions (`.cotsyntax`), including SQL (restored after the tree-sitter trim)
and grammars added for this fork: **Liquid** and **GraphQL** (`.graphql`, `.gql`,
`.graphqls`) for Shopify extension / Magento work, plus Vue, Svelte,
Objective-C, Zig, Elixir, and V.

**Large files.** Above ~4 MB of text, syntax highlighting (and the minimap) turn
off automatically so typing stays responsive on very large files — logs, SQL
dumps, minified bundles. Line numbers and editing keep working.

## Keyboard Shortcuts (quick reference)

| Shortcut | Action |
|---|---|
| `⌘F` / `⌘R` | Find / Replace (inline bar) |
| `⌘G` / `⌘⇧G` | Find Next / Previous |
| `⌘⇧F` | Find All |
| `⌘D` | Add next occurrence as cursor |
| `⌘⇧L` | Select all occurrences |
| `⌘⇧D` | Duplicate Line |
| `⌃⌥F` | Reformat Code |
| `⌘⇧B` | Favorite the current file |
| `⌘L` / `⌥⌘L` | Focus editor / Go to Line |
| `⌥⌘R` | Reset syntax analysis (recolor) |
| `⌘⇧/` | Keyboard-shortcuts reference |
| `⌘Q` | Hide to menu bar (quit from the popover) |

Key bindings were reworked to remove conflicts; the in-app reference is `⌘⇧/`.

## Diagnostics / Logging

CodeDraft logs to the macOS unified log under subsystem
`com.coteditor.CotEditor`, categories `application`, `drop`, and `formatter`
(the Reformat path: routing, tool resolution, failures). View them with:

```
log stream --predicate 'subsystem == "com.coteditor.CotEditor"' --level info
```

(macOS unified logging — there is no `journalctl` on macOS.)

## Removed from CotEditor

To stay small and focused (~10,000+ lines removed):

- **Scripts / macro system** — user-script menu, AppleScript automation/scripting
  dictionary, and the script Console.
- **Print** — print panel accessory, headers/footers, Print / Page Setup items.
- **Multiple Replace** — the batch find/replace ruleset panel.
- **Legacy Find panel** — replaced by the inline find bar.
- **Regular Expression Reference** — the regex cheat-sheet popover.
- **Navigation Bar** — the symbol breadcrumb strip below the toolbar.
- **Services menu** — the macOS Services submenu and CodeDraft's own exposed
  services (Continuity Camera "Take Photo / Scan Documents" insert is kept).
- **Edit-menu clutter** — the macOS-injected Speech, Spelling & Grammar, and
  AutoFill submenus, plus the Make Upper/Lower Case and Capitalize transforms
  (spell-check stays in Settings → Mode and the toolbar spell-check button).
- **Sparkle auto-updater**, **Donation / In-App Purchase**, **What's New panel**.
- **Bundled help book** (~7.5 MB).
- **Stock themes** (all 13, replaced by 12 dark themes).
- **Six tree-sitter grammars** (SQL, Scala, LaTeX, Kotlin, C#, Ruby; −34 MB —
  SQL still highlights via the regex engine).

## Roadmap (planned)

Tracked as PRPs (see `PRP/` and the index in `CLAUDE.md`):

- **Find Results List** (PRP 25) — surface the Find All matches (line number +
  context) as a clickable, navigable drawer under the find bar. The engine
  already computes these; nothing displays them yet.
- **Folder-wide line endings** — apply a chosen line-ending style across a whole
  project (a non-destructive per-project default).
- Other planned cleanups/features: Silent Close (auto-archive drafts), Draft
  Search panel, Title-Bar Rename, deeper Edit-menu declutter (custom items; the
  noisy system submenus are already gone), and a broader performance pass.

---

*CodeDraft is a fork of CotEditor under the Apache License 2.0. Not affiliated with
or endorsed by the CotEditor project. See [README.md](README.md) and [LICENSE](LICENSE).*
