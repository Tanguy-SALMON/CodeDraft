# Writing CodeDraft Plugins

CodeDraft plugins are **separate programs** the editor talks to over a small
JSON-RPC protocol on stdin/stdout. That means:

- **Write them in any language.** Python is first-class (there's an SDK), but
  anything that can read/write stdio works.
- **They can't crash the editor.** A plugin runs in its own process; if it dies
  or hangs, CodeDraft keeps going.
- **No build step, no Xcode, no notarization.** Drop a folder in, restart, done.

This page shows the model, then walks through real plugins. See
`PRP/32.PRP-Module-System.md` for the full design and the protocol spec.

> **Status legend**
> **✅ Works today** — the contribution type is wired end-to-end in the current build.
> **🚧 Roadmap** — the manifest already accepts it, but the host doesn't act on it yet (coming in a follow-up).
>
> Today the host wires up **`commands`** (they appear in the menu-bar **Plugins** submenu) and the runtime API below. `syntaxes`, `keybindings`, `runners`, and `panels` are declarative-ready but not yet consumed — examples that need them are marked 🚧.

---

## Limitations — what plugins can and can't do

Read this before you plan a plugin. It will save you from designing something the
system can't express.

### The one rule

> **Plugins operate on document *content*, out of process. They cannot touch the
> app's UI, chrome, state, or lifecycle.**

A plugin is a separate program. It can read and rewrite the **text of a
document**, read the **selection**, list **open documents**, and pop a **toast**.
That's the whole surface. It has **no handle on any view, window, panel, menu
(beyond its own commands), the AI chat, Favorites, Settings, tabs, the status
bar, the theme, or the cursor's on-screen position.** This boundary is on
purpose — it's what makes a plugin unable to crash or hijack the editor.

### Two different kinds of "can't"

1. **By design — will never be a plugin.** Anything that touches native app
   chrome/UI/state/lifecycle. The process boundary forbids it; no future API will
   open it up (that's the safety guarantee).
2. **Not yet — roadmap.** Contribution points that are *defined* but not wired:
   `syntaxes`, `keybindings`, `runners`, `panels`, completion/autocomplete,
   diagnostics, and event-driven/background plugins. These will become possible;
   they just aren't today.

### Hard limits today

- **No UI rendering.** Your only output surfaces are a **toast** (`ui.showMessage`)
  and your **menu commands**. No custom views, sidebars, gutters, overlays, or dialogs.
- **Command-triggered only.** A plugin starts when the user runs one of its
  commands, and lives until the app quits. It **cannot run code at launch**, and it
  **does not yet receive editor events** (`didChangeText`, etc. are in the protocol
  but the host doesn't broadcast them yet 🚧). So no passive watchers / linters-on-type.
- **No app-control host methods.** There is no call to open/close/create a
  document, switch tabs, move the cursor, set the selection, change the theme, open
  settings, or activate a window. The host API is exactly: `buffer.getText`,
  `buffer.applyEdit`, `editor.getSelection`, `ui.showMessage`, `host.getDocumentList`.
- **One document at a time.** You act on the active (or a named) document's text.
- **No shared plugin store/state API.** A plugin may use its own files only with the
  `filesystem` capability.

### Good ✅ vs bad ❌ — the same idea, plugin-able or not

| You want to… | Plugin? | Why |
|---|---|---|
| Reformat / sort / transform the current file | ✅ | pure buffer transform (`getText` → `applyEdit`) |
| Find bugs and **report them in a toast** | ✅ | read buffer + `ui.showMessage` |
| Insert a license header / UUID / snippet | ✅ | buffer edit at a position |
| Run `prettier`/`black` on the buffer and apply the result | ✅ | `process` capability + `applyEdit` |
| **Underline** those bugs in the gutter | ❌ 🚧 | needs a diagnostics/gutter UI — not wired |
| Make the **AI chat** transcript selectable & copyable | ❌ by design | the chat is a native view; plugins have no view access |
| **Favorite a folder** in the menu-bar popover | ❌ by design | Favorites store + window lifecycle — no host API |
| **Global hot-key / hot-corner** to summon the app | ❌ by design | no background lifecycle, no global event tap, no "new window" method |
| Add a **Settings pane** or change the theme | ❌ by design | no settings/UI/theme access |
| Add a **status-bar widget** (e.g. live word count) | ❌ by design | no status-bar access (a *command* that toasts the count is the ✅ version) |
| Ship a **syntax highlighter** | ❌ 🚧 | `contributes.syntaxes` defined but host doesn't register it yet |
| Install a **custom keymap** (e.g. IntelliJ) | ❌ 🚧 | `contributes.keybindings` defined but not consumed yet |
| Lint **as you type** | ❌ 🚧 | needs event broadcasting + background plugins |

### Worked good-vs-bad pairs

- ✅ *"Sort the imports in this file."* — read text, reorder, `applyEdit`.
  ❌ *"Sort the files in the project sidebar."* — no sidebar access.
- ✅ *"Count words and show me the total."* — buffer + toast.
  ❌ *"Put a live word count in the status bar."* — no status-bar surface.
- ✅ *"Reformat this buffer with my formatter."* — `process` + `applyEdit`.
  ❌ *"Add a Formatter settings tab to Preferences."* — no settings UI.
- ✅ *"Scan for `TODO`s and list them in a toast."* — read + report.
  ❌ *"Add a TODO panel to the inspector."* — panels are 🚧, and arbitrary views are by-design out.

**Rule of thumb:** if the feature is about the *text in the document*, it's probably
a plugin. If it's about the *editor itself* — its windows, panels, menus, settings,
or how it's triggered — it's native (or waiting on a roadmap contribution point).

---

## 1. Anatomy of a plugin

A plugin is a folder with a manifest and an entry script:

```
my-plugin/
├── codedraft.plugin.json   # the manifest — what it contributes + what it may access
└── main.py                 # the entry point
```

Install it by copying the folder to:

```
~/.local/CodeDraft/Plugins/<id>/
```

The Python SDK lives at `~/.local/CodeDraft/python-sdk` (the host puts it on the
child's `PYTHONPATH`, so `import codedraft_plugin` just works). Copy it there once
from the repo:

```sh
cp -R python-sdk ~/.local/CodeDraft/python-sdk
```

**Restart CodeDraft** to discover new or changed plugins (no hot-reload yet). On
launch you'll see them in the menu-bar **Plugins** submenu, and the log prints
`[Plugins] loaded '<name>'`.

---

## 2. The manifest — `codedraft.plugin.json`

```jsonc
{
  "schemaVersion": 1,
  "id": "com.example.myplugin",        // reverse-DNS, unique
  "name": "My Plugin",
  "version": "1.0.0",
  "author": "You",
  "description": "What it does, in one line.",

  "entry": {                            // how to run the process
    "type": "process",
    "interpreter": "python3",           // resolved on your login-shell PATH
    "args": ["main.py"]                 // relative to the plugin folder
  },

  "contributes": {
    "commands": [                       // ✅ shows up in the Plugins menu
      { "id": "myplugin.do", "title": "My Plugin: Do the Thing", "category": "My Plugin" }
    ],
    "syntaxes":   [ /* 🚧 see §6 */ ],
    "keybindings":[ /* 🚧 see §7 */ ],
    "runners":    [ /* 🚧 */ ],
    "panels":     [ /* 🚧 */ ]
  },

  "activationEvents": ["onCommand:myplugin.do"],

  "capabilities": {                     // least-privilege; shown to the user at install
    "readBuffer": true,                 // read the current document
    "modifyBuffer": false,              // change the current document
    "panel": false,
    "process": false,                   // spawn sub-processes
    "filesystem": "none",               // "none" | "readonly" | "readwrite"
    "network": []                       // [] = none, or ["api.example.com"]
  }
}
```

The first time a plugin command runs, CodeDraft shows a **consent sheet** listing
exactly these capabilities in plain language. The host **enforces** them: a
plugin that calls `buffer/applyEdit` without `"modifyBuffer": true` gets a clear
"denied — add this capability" error.

---

## 3. The Python SDK in 60 seconds

```python
from codedraft_plugin import Plugin, log

plugin = Plugin(name="My Plugin", version="1.0.0",
                requires_capabilities=["readBuffer"])

@plugin.command("myplugin.do")
async def do_the_thing(ctx, args):
    doc = await ctx.buffer.get_text()       # → .text, .version
    await ctx.ui.info(f"{len(doc.text)} characters")

if __name__ == "__main__":
    plugin.run()
```

What `ctx` gives you:

| Call | Needs capability | Does |
|------|------------------|------|
| `await ctx.buffer.get_text()` | `readBuffer` | returns `.text` + `.version` of the active doc |
| `await ctx.buffer.apply_edit(version, [TextEdit])` | `modifyBuffer` | one undo-group edit; returns `.applied` (False if the doc changed under you — re-fetch) |
| `await ctx.editor.get_selection()` | `readBuffer` | list of `{start, end}` ranges |
| `await ctx.ui.info/warn/error(text)` | — | a frosted toast over the editor |
| `await ctx.host.get_document_list()` | `readBuffer` | every open document |
| `log("…")` | — | writes to **stderr** (never stdout — that's the protocol channel) |

> **The one rule that bites everyone:** never `print()` to stdout — that corrupts
> the JSON-RPC stream. Use `log()` (it writes to stderr). The SDK guards stdout
> for you, but don't fight it.

Positions are `{line, character}`, 0-based, UTF-16 code units (LSP convention).

---

## 4. ✅ Example — a Python static analyzer

A command that scans the active Python file for common bugs and reports them.
Lightweight: pure `ast`, no dependencies, no subprocess.

**`py-lint/codedraft.plugin.json`**
```jsonc
{
  "schemaVersion": 1,
  "id": "com.example.pylint",
  "name": "Python Bug Finder",
  "version": "1.0.0",
  "description": "Flags syntax errors, unused imports, bare excepts, and 'is' on literals.",
  "entry": { "type": "process", "interpreter": "python3", "args": ["main.py"] },
  "contributes": {
    "commands": [
      { "id": "pylint.run", "title": "Python: Find Bugs", "category": "Python" }
    ]
  },
  "activationEvents": ["onCommand:pylint.run"],
  "capabilities": { "readBuffer": true }
}
```

**`py-lint/main.py`**
```python
import ast
from codedraft_plugin import Plugin, log

plugin = Plugin(name="Python Bug Finder", requires_capabilities=["readBuffer"])


def analyze(source: str) -> list[str]:
    issues: list[str] = []
    try:
        tree = ast.parse(source)
    except SyntaxError as exc:
        return [f"SyntaxError: {exc.msg} (line {exc.lineno})"]

    imported: dict[str, int] = {}
    used: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                imported[alias.asname or alias.name.split(".")[0]] = node.lineno
        elif isinstance(node, ast.ImportFrom):
            for alias in node.names:
                if alias.name != "*":
                    imported[alias.asname or alias.name] = node.lineno
        elif isinstance(node, ast.Name):
            used.add(node.id)
        elif isinstance(node, ast.ExceptHandler) and node.type is None:
            issues.append(f"bare 'except:' (line {node.lineno})")
        elif isinstance(node, ast.Compare):
            for op, comp in zip(node.ops, node.comparators):
                if isinstance(op, (ast.Is, ast.IsNot)) and isinstance(comp, ast.Constant):
                    issues.append(f"'is' compared to a literal (line {node.lineno}) — use '=='")

    for name, line in imported.items():
        if name not in used:
            issues.append(f"unused import '{name}' (line {line})")

    return sorted(issues)


@plugin.command("pylint.run")
async def run(ctx, args):
    doc = await ctx.buffer.get_text()
    issues = analyze(doc.text)
    log(f"analyzed {len(doc.text)} chars, {len(issues)} issue(s)")

    if not issues:
        await ctx.ui.info("✓ No issues found")
        return
    head = " · ".join(issues[:3])
    more = f"  (+{len(issues) - 3} more)" if len(issues) > 3 else ""
    await ctx.ui.warn(f"{len(issues)} issue(s): {head}{more}")


if __name__ == "__main__":
    plugin.run()
```

Install, restart, open a `.py` file, then **Plugins ▸ Python: Find Bugs**.

> Want richer output (a clickable list, gutter underlines)? That needs the
> diagnostics/panel contribution — see the Roadmap. Today, `ui.warn` is the
> surface.

---

## 5. ✅ Example — a Tailwind CSS class sorter

You asked for a "Tailwind CSS plugin." The genuinely useful, *works-today* version
is a **class sorter**: it reorders the classes in every `class="…"` /
`className="…"` so they follow a consistent layout→spacing→typography→color order
and de-dupes them — the thing `prettier-plugin-tailwindcss` does, as a one-command
buffer transform.

*(Tailwind **autocomplete** as-you-type is 🚧 — it needs the completion provider
API. Sorting needs only `readBuffer` + `modifyBuffer`, which exist today.)*

**`tailwind-sort/codedraft.plugin.json`**
```jsonc
{
  "schemaVersion": 1,
  "id": "com.example.tailwindsort",
  "name": "Tailwind Sort",
  "version": "1.0.0",
  "description": "Sorts and de-dupes Tailwind classes in the document.",
  "entry": { "type": "process", "interpreter": "python3", "args": ["main.py"] },
  "contributes": {
    "commands": [
      { "id": "tailwind.sort", "title": "Tailwind: Sort Classes", "category": "Tailwind" }
    ]
  },
  "activationEvents": ["onCommand:tailwind.sort"],
  "capabilities": { "readBuffer": true, "modifyBuffer": true }
}
```

**`tailwind-sort/main.py`**
```python
import re
from codedraft_plugin import Plugin, log
from codedraft_plugin.types import Position, Range, TextEdit

plugin = Plugin(name="Tailwind Sort",
                requires_capabilities=["readBuffer", "modifyBuffer"])

# A small, opinionated order. Real Tailwind has a much longer canonical list;
# this is enough to demonstrate the mechanism.
ORDER = [
    "container", "flex", "grid", "table", "hidden", "block", "inline",
    "static", "fixed", "absolute", "relative", "sticky", "inset", "top", "right",
    "bottom", "left", "z", "order", "col", "row", "gap",
    "p", "px", "py", "pt", "pr", "pb", "pl", "m", "mx", "my", "mt", "mr", "mb", "ml", "space",
    "w", "h", "min", "max", "size",
    "text", "font", "leading", "tracking", "whitespace", "break",
    "bg", "from", "via", "to",
    "border", "rounded", "divide", "ring", "outline",
    "shadow", "opacity", "blur", "transition", "duration", "ease", "animate",
    "cursor", "select", "overflow", "scroll",
]
RANK = {name: i for i, name in enumerate(ORDER)}
CLASS_ATTR = re.compile(r'((?:class|className)\s*=\s*")([^"]*)(")')


def rank(cls: str):
    # Variants like "md:" / "hover:" sort after the base utilities.
    variant_depth = cls.count(":")
    base = cls.split(":")[-1].split("-")[0]
    return (variant_depth, RANK.get(base, len(ORDER)), cls)


def sort_classes(text: str) -> str:
    def repl(match: re.Match) -> str:
        classes = match.group(2).split()
        unique: list[str] = []
        for cls in classes:
            if cls not in unique:
                unique.append(cls)
        unique.sort(key=rank)
        return match.group(1) + " ".join(unique) + match.group(3)
    return CLASS_ATTR.sub(repl, text)


def whole_document(text: str) -> Range:
    lines = text.split("\n")
    last = len(lines) - 1
    return Range(start=Position(0, 0), end=Position(last, len(lines[last])))


@plugin.command("tailwind.sort")
async def sort(ctx, args):
    doc = await ctx.buffer.get_text()
    sorted_text = sort_classes(doc.text)
    if sorted_text == doc.text:
        await ctx.ui.info("Tailwind classes already sorted")
        return

    edit = TextEdit(range=whole_document(doc.text), new_text=sorted_text)
    result = await ctx.buffer.apply_edit(doc.version, [edit])
    if result.applied:
        await ctx.ui.info("Sorted Tailwind classes")
    else:
        # The document changed between read and write — re-run.
        await ctx.ui.warn("Document changed, please run again")


if __name__ == "__main__":
    plugin.run()
```

This is the template for **any buffer transform** — format, sort lines, convert
case, prettify JSON: read → transform the string → `apply_edit` over the whole
document → one undo step.

> Note: `whole_document()` measures the last line's length in Python code points;
> that equals UTF-16 units for ASCII/BMP text (the common case). Mixed-plane emoji
> in the final line is the one edge case to refine.

---

## 6. 🚧 Roadmap — a syntax-highlighting plugin

CodeDraft already highlights via in-tree `.cotsyntax` bundles. The plugin path
will let you **ship a syntax declaratively** — no code, just data:

```jsonc
{
  "schemaVersion": 1,
  "id": "com.example.toml-syntax",
  "name": "TOML Syntax",
  "version": "1.0.0",
  "entry": { "type": "process", "interpreter": "python3", "args": ["noop.py"] },
  "contributes": {
    "syntaxes": [
      {
        "name": "TOML",
        "extensions": ["toml"],
        "filenames": ["Cargo.lock"],
        "grammar": "toml.cotsyntax"      // bundled with the plugin
      }
    ]
  },
  "capabilities": {}
}
```

**Status:** the manifest accepts `contributes.syntaxes`, but the host doesn't yet
register them with `SyntaxManager`. Wiring this (and `keybindings`) is the next
contribution-point milestone. Until then, add syntaxes the existing way (drop a
`.cotsyntax` bundle in the app's syntax folder).

---

## 7. 🚧 Roadmap — an IntelliJ keymap plugin

A keymap is pure data: a list of command → shortcut bindings.

```jsonc
{
  "schemaVersion": 1,
  "id": "com.example.intellij-keymap",
  "name": "IntelliJ Keymap",
  "version": "1.0.0",
  "description": "Maps common IntelliJ IDEA shortcuts onto CodeDraft actions.",
  "entry": { "type": "process", "interpreter": "python3", "args": ["noop.py"] },
  "contributes": {
    "keybindings": [
      { "command": "duplicateLine",    "key": "cmd+d" },
      { "command": "deleteLine",       "key": "cmd+backspace" },
      { "command": "find",             "key": "cmd+f" },
      { "command": "reformat",         "key": "cmd+alt+l" },
      { "command": "moveLineUp",       "key": "alt+shift+up" },
      { "command": "moveLineDown",     "key": "alt+shift+down" }
    ]
  },
  "capabilities": {}
}
```

**Status:** `contributes.keybindings` parses, but the host doesn't yet feed them
into the keyboard-shortcut system (PRP 13). When that lands, a keymap plugin
becomes a no-code install. The IntelliJ map is a perfect first ship-with-the-app
keymap once the wiring exists.

---

## 8. ✅ More recipes you can build today

Everything below is a `command` + the buffer/ui API — no roadmap features needed:

- **Sort / unique / reverse selected lines** — `get_selection` → transform → `apply_edit`.
- **JSON prettify / minify** — `json.loads` → `json.dumps(indent=2)` → whole-doc edit.
- **Base64 / URL encode-decode the selection.**
- **Insert a UUID / timestamp / lorem block** at the cursor.
- **TODO/FIXME extractor** — scan the buffer, `ui.info` the count and first hits.
- **Word & reading-time stats** (see `examples/wordcount`).
- **Strip trailing whitespace / normalize quotes / convert tabs↔spaces.**
- **Run-through an external formatter** — with `"process": true`, shell out to
  `black`, `prettier`, `gofmt`, etc., then `apply_edit` the result.
- **Echo round-trip demo** — the minimal example (`examples/echo`).

---

## 9. Debugging

- **Logs:** anything you `log()` (and the SDK's own logs) go to the plugin's
  stderr, which CodeDraft tags as `[Plugin:<name>] …`. Watch them with:
  ```sh
  /usr/bin/log stream --predicate 'eventMessage CONTAINS "[Plugin"'
  ```
  (or run the app from a terminal to see stderr directly).
- **"Nothing happens":** check the command appears under **Plugins** — if not,
  the manifest failed to load (look for `[Plugins] skipped <folder>: <reason>`).
- **Stream corruption / handshake hangs:** you wrote to stdout. Route it through
  `log()`.
- **`applied: false` from `apply_edit`:** the document changed since your
  `get_text` — re-fetch the version and retry.
- **Capability denied:** add the capability to the manifest and re-approve at the
  consent prompt.

---

## 10. Packaging & sharing

A plugin is just its folder. Zip it (or share the folder); to install, the
recipient drops it in `~/.local/CodeDraft/Plugins/` and restarts. A signed,
double-click `.codedraftplugin` bundle and a reviewed plugin store are on the
roadmap (PRP 32 §11).

---

## 11. What's wired vs. coming

| Contribution / feature | Status |
|---|---|
| `commands` → Plugins menu | ✅ |
| `buffer/getText`, `buffer/applyEdit` (1 undo group, stale-version safe) | ✅ |
| `editor/getSelection`, `ui/showMessage`, `host/getDocumentList` | ✅ |
| Capability declaration + consent + enforcement | ✅ |
| `process` / `filesystem` / `network` capabilities | ✅ declared; `process` usable, FS/net are policy-gated |
| `syntaxes` contribution | 🚧 |
| `keybindings` contribution | 🚧 |
| `runners` contribution | 🚧 |
| `panels` contribution + diagnostics list | 🚧 |
| Completion provider (autocomplete) | 🚧 |
| Hot-reload, signed bundles, plugin store | 🚧 |

See `PRP/32.PRP-Module-System.md` for the protocol, the trap list, and the build
plan behind all of this.
