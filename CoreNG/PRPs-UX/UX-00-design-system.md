# UX-00 — Design System & House Rules ("Think Apple")

> **Read this first.** Every UX PRP in this folder inherits the principles, tokens, components,
> and template defined here. These are *design* PRPs: they start from what the person sees, then
> bind each element to an API (the engine modules from `../PRPs/`), then describe how to build that
> API and how to prove it works — **without writing code**.

This folder is the **UX/UI companion** to `../PRPs/` (the engineering work plan) and `../PRP.md`
(the behavioral contract). Where `../PRPs/` says *how the engine is built*, this folder says *how
it looks, feels, and behaves to a person* — Apple-native, restrained, obvious.

---

## 1. The three Apple principles we design by

Everything here serves the macOS Human Interface Guidelines' core ideas:

- **Clarity.** Text is legible at every size, icons are precise, the editing surface is the hero.
  Chrome recedes; content dominates. Nothing decorative competes with the user's text.
- **Deference.** The UI gets out of the way. System materials, standard controls, and native
  motion — never a custom-styled look-at-me box. The file is the point; the app is invisible.
- **Depth.** Layers and translucency communicate hierarchy: the document is the base plane;
  transient surfaces (palette, find bar, sheets, popovers) float above it with system blur.

> **House mantra:** *If a native macOS control or material already does it, use that. Invent
> nothing the system provides.* A user should never be able to tell our controls from Apple's.

---

## 2. Look & feel tokens (use these everywhere — never hard-code a value a token covers)

### Typography
- **UI text:** **SF Pro** via `NSFont.systemFont` / `.preferredFont(forTextStyle:)`. Respect
  Dynamic Type and the user's system text size.
- **Editor text:** **SF Mono** (default), user-overridable to any monospaced font. Editor font
  is its own setting, independent of UI font.
- **Numerics in gutter / counts:** monospaced digits (`.monospacedDigitSystemFont`) so numbers
  don't jitter as they change.

### Color
- **Semantic system colors only** for chrome: `labelColor`, `secondaryLabelColor`,
  `separatorColor`, `controlBackgroundColor`, `selectedContentBackgroundColor`,
  `controlAccentColor` (the user's chosen accent). Never a literal hex for UI.
- **Editor colors** come from the active **Theme** (syntax + background + caret + selection).
  Theme is the *only* place literal colors live, and they switch live with light/dark.
- **Automatic light/dark.** Everything adapts via dynamic system colors and
  `NSAppearance` — no manual theming of chrome.

### Materials (translucency)
Use `NSVisualEffectView` materials for floating/transient surfaces:
- Command palette, menu-bar popover → `.hudWindow` / `.menu` / `.popover`.
- Sidebars or auxiliary panels (future) → `.sidebar`.
- Under-window tint → `.underWindowBackground`.
Never paint a flat opaque rectangle where a system material belongs.

### Iconography
- **SF Symbols** for every icon (`NSImage(systemSymbolName:…)`), weight matched to adjacent
  text, rendered in `labelColor`/`controlAccentColor`. Examples used across surfaces:
  `doc`, `doc.text`, `magnifyingglass`, `arrow.triangle.2.circlepath`, `lock.fill`,
  `bolt.fill` (Fast mode), `eye.slash` (Scan mode), `textformat`, `gearshape`.

### Metrics & spacing
- Standard macOS metrics: 8 pt baseline grid, control heights from system (`NSButton` regular),
  window content insets per HIG. Toolbar/find-bar height matches native search bars.
- Corner radii, shadows, focus rings: **system defaults** — do not restyle.

### Motion
- Subtle, system-driven (`NSAnimationContext`, standard durations). Palette fades/scales in like
  Spotlight; find bar slides like Safari's. **No** bespoke easing, no bounce.
- Honor **Reduce Motion** (`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`).

---

## 3. Shared component vocabulary (defined once; surfaces reference by name)

These reusable pieces appear across multiple surfaces. A surface PRP says "uses the **Inline
Banner**" rather than re-describing it.

- **Inline Banner** — a thin, non-modal strip docked at the top of the document content area
  (below the title bar) for *ambient* status: detected encoding, "Fast mode — highlighting
  limited," "File changed on disk," "Read-only." Uses `.underWindowBackground` material, an
  SF Symbol, a one-line label, and at most one or two trailing text-style buttons (e.g.
  "Reload" / "Reopen as…"). Auto-dismiss or user-dismiss. Never blocks input.
- **Sheet** — a document-modal `NSAlert`/sheet sliding from the title bar for *decisions tied to
  the document*: unsaved-changes on close, overwrite read-only, encoding-loss warning. Standard
  buttons, rightmost is default, destructive actions use the destructive role.
- **Popover** — an `NSPopover` anchored to a control for transient pickers (encoding list,
  theme list, status-bar quick menu). Light, dismiss-on-outside-click.
- **Floating Panel** — a `NSPanel` (`.nonactivatingPanel`) for the command palette: blurred,
  rounded, centered, above everything, keyboard-first.
- **Status Item Menu** — the menu-bar (top-bar) dropdown: recents, favorites, core actions.
- **Status Strip** — the slim bar along the **bottom** of the document window showing
  line:column, encoding, line-ending style, language, and the mode chip.

---

## 4. The per-surface PRP template (every UX-NN file follows this EXACTLY)

The product owner specified this order — keep it:

1. **Header** — `ID`, `Surface`, `Appears when`, `Binds to APIs` (which `../PRPs/` modules),
   `Status`.
2. **The feature** — what the user is trying to do here, and the Apple-principles intent.
3. **Design — Think Apple** — the HIG rationale for this surface: which material, type, symbols,
   motion, and *why*. What we deliberately DON'T add.
4. **Layout** — an ASCII wireframe of the surface, then a **block-by-block** walkthrough naming
   every region, control, and button and *exactly where it sits* (top-left, trailing, etc.).
5. **Blocks — behavior & API binding** — a table: each block → its states/interactions → the
   **API it calls** (module + function intent from `../PRPs/`). This is the bridge from pixels to
   engine.
6. **Building the API (no code)** — plain-language build instructions for each API the surface
   needs: the function's job, its inputs, its outputs, its error/edge behavior, threading
   (must not block the main thread), and which engineering PRP owns it. *No code* — describe it
   so an engineer (or another AI) can implement it.
7. **Tests to validate** — three buckets: **UX acceptance** (does it look/feel right, HIG
   conformance, keyboard-only, light/dark, VoiceOver), **functional** (does the block do the
   right thing against the API), and **felt-performance** (the relevant P-target from `../PRP.md`
   §7 *as the user experiences it* — e.g. "palette appears within one frame of the keypress").

> Wireframes are ASCII and approximate — they fix *placement and hierarchy*, not pixels. Pixel
> values come from system metrics (§2), not from the diagram.

---

## 5. Global UX rules (true on every surface)

- **Keyboard-first, always.** Every action is reachable by keyboard with the standard macOS
  shortcut. Mouse is a convenience, never a requirement.
- **The document is the hero.** Chrome is minimal and recedes; transient surfaces float and
  dismiss with Esc. Nothing permanently steals space from the text without the user asking.
- **Never a blank freeze.** Any wait shows progressive content or a subtle indicator — never a
  beachball, never an empty window. (Mirrors the engine's "everything streams" rule.)
- **Tell, don't trap.** Status (encoding, mode, on-disk changes, read-only) is shown ambiently in
  the **Inline Banner** or **Status Strip** — not in modal dialogs — unless a real *decision* is
  required, which then uses a **Sheet**.
- **Capability-driven UI.** Controls for features the current engine tier doesn't support are
  hidden or greyed, never present-but-broken (binds to ProfileKit capabilities, `../PRPs/PRP-10`).
- **Accessibility is not optional.** Full VoiceOver labels, Reduce Motion, Increase Contrast,
  Dynamic Type, and full keyboard navigation on every surface.

---

## 6. The surfaces (this folder)

| # | Surface | The user moment |
|---|---------|-----------------|
| 01 | Menu-bar agent (status item + menu/popover) | The always-there home; open anything, anytime |
| 02 | Document window — chrome & layout | The editing stage: title bar, gutter, text, status strip |
| 03 | Opening a file (drag-drop, Open panel, recents) | Getting a file in, fast and forgivingly |
| 04 | The editing surface (caret, selection, multi-cursor, gutter) | Reading and changing text, instantly |
| 05 | Find & Replace bar | Searching and replacing, with live feedback |
| 06 | Command palette (Spotlight modal) | Doing anything by keyboard, in one frame |
| 07 | Save, unsaved-changes, external-change, read-only | Never losing work; honest about the file |
| 08 | Adaptive mode UI (Fast/Scan chip, encoding & EOL) | Understanding why this file behaves as it does |
| 09 | Preferences / Settings | Theme, editor font, indentation, wrap, invisibles |
| 10 | System integration & appearance | Light/dark, full-screen, Services, window restore |

## 7. Coverage

Together these surfaces present every user-facing behavior in `../PRP.md` §2–§6. Each surface's
**Binds to APIs** + **Building the API** sections point back to the owning engineering PRP in
`../PRPs/`, so the two folders stay in lockstep: UX here, engine there, one behavioral contract
above both.
