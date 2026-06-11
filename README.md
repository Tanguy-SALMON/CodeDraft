# CodeDraft

A dark macOS text editor, forked from [CotEditor](https://github.com/coteditor/CotEditor).

CodeDraft keeps CotEditor's native text engine and changes the feature set: dark-only themes, a menu-bar launcher, a type-aware run/open button, automatic extraction of archives and documents, and an AI chat panel.

Requires macOS 26 or later.

## Features

Differences from CotEditor (see [FEATURES.md](FEATURES.md) for the full reference):

- **Themes** — 12 dark themes (Black Magic Forest, Future Neon, LSD Harmonic, Sand and Sun); the stock CotEditor themes are removed. All share a single dark background.
- **Accent color** — UI controls (buttons, toggles, sliders, menus, focus rings) use the active theme's accent color instead of the macOS system accent.
- **Menu-bar item** — A status-bar icon opens a popover listing favorite and recent files. Dropping a file on it opens the file; dropping a folder opens it as a project. Cmd+Q hides the app and keeps the icon; the app is quit from the popover.
- **Favorites** — Pin files with Cmd+Shift+B for one-click access from the menu-bar popover.
- **Find & replace** — Inline bar (Cmd+F / Cmd+R) with match count, regular expressions, match case, whole word, find in selection, escape sequences (`\n`), case-preserving replace, search-history dropdown, and search across all open documents. Replace All shows a live count and a non-blocking "Replaced N" (undo reverts it in one step).
- **Multi-cursor** — Cmd+D selects the next occurrence of the word/selection as a new cursor (repeat to edit many at once); Cmd+Shift+L selects all occurrences. (Duplicate Line moved to Cmd+Shift+D.)
- **Run / open** — A toolbar play button acts on the current file by type, always saving it first and reporting what it did with a HUD: scripts (`.py`, `.sh`, `.mjs`, `.rb`, …, or any file with a `#!` shebang) run in a terminal with the interpreter auto-detected — no setup required; office documents reopen in their native app; everything else opens in the system-default app (e.g. HTML in your browser). Named runner commands (e.g. `python3 $FILE`) are still configurable in Settings and launch in Ghostty, iTerm2, or Terminal (changing to the file's directory and showing the exit code and run time).
- **Reformat code** — Ctrl+Opt+F (Format ▸ Reformat Code) beautifies the current document, routed by language: XML and JSON reformat natively (no tools to install); HTML/JS/CSS/Markdown/YAML use `prettier`, PHP uses `php-cs-fixer`/`phpcbf` (PSR-12), plus `clang-format`, `gofmt`, `rustfmt`, `black`. External tools are resolved from your login-shell PATH (with a `npx -y prettier` fallback) and a clear "install X" message when missing; the whole reformat is one undo step.
- **Line endings** — When a file mixes line endings, the alert lets you pick the target style — Unix/macOS/Linux (LF), Windows (CRLF), or Classic Mac OS (CR) — instead of forcing the most common one.
- **AI chat** — A Claude chat panel in the inspector (first tab), backed by the local Claude Code CLI run as a subprocess. Requires the `claude` command on your PATH; the local build disables the App Sandbox so it can be spawned.
- **Open archives and documents** — Opening a `.zip`, `.tar.gz`, `.deb`, `.jar`, `.pdf`, `.docx`, `.xlsx`, `.pptx`, `.odt`, `.epub`, or similar file extracts it and opens it as a project. Office and PDF files are also converted to text: Word to text, Excel to CSV per sheet, PowerPoint to slide text, PDF to page text.
- **Fonts** — The font picker lists a fixed set of monospace fonts (JetBrains Mono, Fira Code, Source Code Pro, Hack, Cascadia, Monaspace, Commit Mono, Geist Mono, Departure Mono). See [FONTS.md](FONTS.md) to install them.
- **Editor grid** — Optional graph-paper grid with square cells, colored from the theme.
- **Minimap** — A VS Code-style scaled overview of the document on the right edge; on by default, toggle in Settings → Window.
- **Shortcuts** — Reworked key bindings with conflicts removed; a reference is available with Cmd+Shift+/.
- **Syntax highlighting** — Tree-sitter grammars for 16 languages are vendored in-tree (Bash, C, C++, CSS, Go, HTML, Java, JavaScript, Lua, Make, Markdown, PHP, Python, Rust, Swift, TypeScript). SQL, Scala, LaTeX, Kotlin, C#, and Ruby were dropped to shrink the binary (−34 MB). Other languages fall back to CotEditor's bundled regex definitions (~70 `.cotsyntax` grammars), including a **GraphQL** grammar (`.graphql`, `.gql`, `.graphqls`) added for Shopify extension (Functions, Admin/Storefront API) and Magento development.

## Removed from CotEditor

To keep CodeDraft small and focused, these CotEditor features were removed (~10,000 lines of code):

- **Scripts / macro system** — the user-script menu and the AppleScript automation/scripting dictionary, plus the script Console panel.
- **Print** — the print panel accessory, page headers/footers, and the Print / Page Setup menu items.
- **Multiple Replace** — the batch find/replace ruleset panel.
- **Legacy Find panel** — the separate find window (the inline find bar replaces it).
- **Regular Expression Reference** — the regex cheat-sheet popover.
- **Navigation Bar** — the symbol breadcrumb / jump-to-symbol strip below the toolbar.
- **Services menu** — the macOS Services submenu and CodeDraft's own exposed services (Continuity Camera insert is kept).
- **Sparkle auto-updater** — not needed for a locally built fork.
- **Donation / In-App Purchase** — the tip jar and StoreKit code.
- **What's New panel** — the post-update changelog window.
- **Bundled help book** — the CotEditor `.help` bundle (~7.5 MB of screenshots and articles).
- **Stock themes** — all 13 built-in themes (replaced by 12 dark themes).
- **Six grammars** — SQL, Scala, LaTeX, Kotlin, C#, and Ruby tree-sitter parsers, dropped to shrink the binary (−34 MB).

Kept: the native text engine, syntax highlighting, the inline find bar, Folder Find, the Outline inspector, encodings, and open/save.

## Build

Requires Xcode 26.

```
git clone --depth 1 <repository-url> CodeDraft
cd CodeDraft
./build_app.sh --debug   # debug build
./build_app.sh           # release build
```

Both commands build, ad-hoc sign, and launch `CodeDraft.app` in the project root. To install it, run `./build_app.sh --install`, or move `CodeDraft.app` to your Applications folder.

The Xcode project and scheme are named "CotEditor"; the build produces `CodeDraft.app`.

## License

CodeDraft is a fork of CotEditor, distributed under the Apache License 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). Image assets inherited from CotEditor remain under CC BY-NC-ND 4.0 and must be replaced before commercial distribution (see [ASSET-AUDIT.md](ASSET-AUDIT.md)). Not affiliated with or endorsed by the CotEditor project.
