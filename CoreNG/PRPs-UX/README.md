# PRPs-UX — The Editor Seen Through the Human Interface Guidelines

A **UX/UI-first** companion to the engineering plan in [`../PRPs/`](../PRPs/). Same product, same
behavioral contract ([`../PRP.md`](../PRP.md)) — but each file starts from **what the person sees
and touches**, then binds it to an API, then says how to build that API and how to prove it works.
**No code anywhere** — pure design + build-and-test instructions.

## The "Think Apple" lens

Every surface obeys [`UX-00-design-system.md`](UX-00-design-system.md): clarity, deference, depth;
system materials and standard controls only; SF Pro / SF Mono; SF Symbols; automatic light/dark;
keyboard-first; the document is the hero. *If the system already does it, we use that — we invent
nothing Apple provides.*

## Each file's shape (the order the owner asked for)

1. **The feature** — what the user is doing here.
2. **Design — Think Apple** — the HIG rationale; what we deliberately don't add.
3. **Layout** — ASCII wireframe + block-by-block placement of every region/control/button.
4. **Blocks — behavior & API binding** — each block → its states → the API it calls.
5. **Building the API (no code)** — each API's job, inputs, outputs, errors, threading.
6. **Tests to validate** — UX acceptance · functional · felt-performance.

## The surfaces

| # | Surface | The user moment | Binds to (engine) |
|---|---------|-----------------|-------------------|
| 00 | [Design system](UX-00-design-system.md) | The house rules every surface inherits | — |
| 01 | [Menu-bar agent](UX-01-menu-bar-agent.md) | The always-there home; open anything, anytime | AppShell |
| 02 | [Document window](UX-02-document-window.md) | The editing stage: title bar, gutter, text, status strip | RenderKit, AppShell |
| 03 | [Opening a file](UX-03-opening-a-file.md) | Getting a file in — fast, forgiving, progressive | FileKit, AppShell, ProfileKit |
| 04 | [Editing surface](UX-04-editing-surface.md) | Reading & changing text, instantly | EditKit, RenderKit |
| 05 | [Find & Replace](UX-05-find-and-replace.md) | Searching/replacing with live feedback | SearchKit, EditKit |
| 06 | [Command palette](UX-06-command-palette.md) | Do anything by keyboard, in one frame | AppShell |
| 07 | [Save & file state](UX-07-save-and-file-state.md) | Never lose work; be honest about the file | FileKit, AppShell |
| 08 | [Adaptive mode UI](UX-08-adaptive-mode-ui.md) | Understand & control why this file behaves as it does | ProfileKit, FileKit |
| 09 | [Preferences](UX-09-preferences.md) | Theme, font, indentation, wrap, invisibles | HighlightKit, RenderKit, EditKit |
| 10 | [System integration](UX-10-system-integration.md) | Native menus, light/dark, full-screen, lifecycle | AppShell |

## How this folder relates to the others

```
PRP.md            ← the behavioral contract (what must be true)
  ├── PRPs/       ← engineering work plan (how the engine is built)
  └── PRPs-UX/    ← this folder (how it looks, feels, behaves — Apple-native)
```

Read a surface here for the *design + interaction*; follow its "Building the API" links into
`../PRPs/` for the *implementation steps*. The two stay in lockstep through one contract above both.

## Owner overrides (honored on every surface)

- **Line endings:** detected style is *shown* (Status Strip), never converted — single LF-normalized
  path, **no conversion UI/modes**.
- **Performance:** always maximum — **no** battery/power UI, no throttling.
- **macOS only**, Apple frameworks direct.
