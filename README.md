# CodeDraft

A dark macOS text editor, forked from [CotEditor](https://github.com/coteditor/CotEditor).

CodeDraft keeps CotEditor's native text engine and changes the feature set: dark-only themes, a menu-bar launcher, running files from the editor, and automatic extraction of archives and documents.

Requires macOS 26 or later.

## Features

Differences from CotEditor:

- **Themes** — 12 dark themes (Black Magic Forest, Future Neon, LSD Harmonic, Sand and Sun); the stock CotEditor themes are removed. All share a single dark background.
- **Accent color** — UI controls (buttons, toggles, sliders, menus, focus rings) use the active theme's accent color instead of the macOS system accent.
- **Menu-bar item** — A status-bar icon opens a popover listing favorite and recent files. Dropping a file on it opens the file; dropping a folder opens it as a project. Cmd+Q hides the app and keeps the icon; the app is quit from the popover.
- **Favorites** — Pin files with Cmd+Shift+B for one-click access from the menu-bar popover.
- **Find & replace** — Inline bar (Cmd+F / Cmd+R) with match count, regular expressions, match case, whole word, find in selection, and a collapsible replace row.
- **Run files** — Configure commands such as `python3 $FILE`, then run the current file from a toolbar button. CodeDraft opens Ghostty, iTerm2, or Terminal, changes to the file's directory, runs the command, and shows the exit code and run time.
- **Open archives and documents** — Opening a `.zip`, `.tar.gz`, `.deb`, `.jar`, `.pdf`, `.docx`, `.xlsx`, `.pptx`, `.odt`, `.epub`, or similar file extracts it and opens it as a project. Office and PDF files are also converted to text: Word to text, Excel to CSV per sheet, PowerPoint to slide text, PDF to page text.
- **Fonts** — The font picker lists a fixed set of monospace fonts (JetBrains Mono, Fira Code, Source Code Pro, Hack, Cascadia, Monaspace, Commit Mono, Geist Mono, Departure Mono). See [FONTS.md](FONTS.md) to install them.
- **Editor grid** — Optional graph-paper grid with square cells, colored from the theme.
- **Shortcuts** — Reworked key bindings with conflicts removed; a reference is available with Cmd+Shift+/.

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
