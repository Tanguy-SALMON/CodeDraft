# UX-09 — Preferences / Settings

| Field | Value |
|---|---|
| **ID** | UX-09 |
| **Surface** | The app's **Settings** window (the standard macOS *Settings…* window summoned by **⌘ ,**) |
| **Appears when** | The user chooses **App ▸ Settings…** (⌘ ,) or **App ▸ Preferences…**; opens as a single, non-document, floating utility window — independent of any document window |
| **Binds to APIs** | **HighlightKit** (PRP-05: `Theme`, `HighlightController.setTheme`), **RenderKit** (PRP-02 editor font; PRP-07: `PresentationConfig` — `softWrap`, `showInvisibles`, current-line highlight; `IndentSettings`), **EditKit** (PRP-03 auto-indent), **FileKit** (PRP-04 default encoding), app lifecycle (PRP-06/UX-10 restore-last-window) |
| **Status** | DRAFT |

---

## 2. The feature

This is where the person *tunes the editor to their taste* — and nothing more. The macOS Settings
window is a small, focused place for **a few well-chosen preferences**, not a control panel. The
user comes here to: pick a **theme** (and decide whether it follows the system light/dark), choose
the **editor font and size**, set how **indentation** works (tabs or spaces, and how wide), and
flip a handful of editor toggles (**soft-wrap**, **invisibles**, **current-line highlight**,
**auto-indent**), plus two **General** house rules (default encoding behavior, restore last window).

The Apple-principles intent:

- **Clarity** — every row is one decision, plainly labelled, grouped by topic. A live **preview**
  shows the effect of theme and font *before* the user commits attention to a document.
- **Deference** — this is a **standard system Settings window**: a toolbar of tabs across the top,
  grouped form rows below, sized to its content. We invent no chrome. It looks like System
  Settings' own panes.
- **Depth** — the window floats above documents as a utility surface; changes it makes ripple
  *instantly* into every open document behind it (theme recolors live, font reflows live).

The defining behavior: **instant-apply, the macOS way.** There is **no Save and no Cancel** button.
Every change takes effect the moment it is made and is persisted immediately. Closing the window
keeps the changes; there is nothing to confirm.

---

## 3. Design — Think Apple

**The idiom we are copying is System Settings / the classic Preferences window**, per HIG
("Settings"):

- **A small, fixed-ish window with a toolbar of tabs.** A `Settings` scene (or an `NSWindow`
  hosting an `NSToolbar` in `.preference`-style) shows one **icon+label toolbar item per pane**:
  **General**, **Appearance**, **Editor**. Selecting a tab swaps the pane; the window **animates its
  size** to fit the selected pane's content (the standard Preferences resize). The window is
  **non-resizable by drag** in width — it is exactly as wide as its widest row group, like Apple's
  own.
- **Grouped form rows.** Inside each pane, controls sit in a SwiftUI `Form` with `.grouped`
  styling (or `NSGridView`-aligned rows): a **right-aligned trailing label**, then the control,
  one decision per row, with section headers ("Appearance", "Indentation", "Display"). Trailing
  controls are standard: `Picker` (pop-up button), `Toggle` (switch), `Stepper`, `Slider`,
  segmented control — **never** a custom widget.
- **Instant-apply.** No button bar. Per HIG, app settings apply on change. Each control is bound
  straight to the persisted settings store; the binding's `didSet`/`onChange` writes through.
- **Live preview.** The Appearance pane carries a small **non-editable sample code swatch** that is
  painted with the *currently selected* theme and font, so the user sees the result without
  hunting to a document. It recolors the instant the theme picker changes (the same
  `HighlightController.setTheme` path the real document uses).
- **System type, color, symbols.** Labels in **SF Pro** (`labelColor` / `secondaryLabelColor` for
  section captions). Toolbar items use **SF Symbols**: `gearshape` (General), `paintpalette`
  (Appearance), `textformat` (Editor). The preview swatch uses the **editor** font (SF Mono by
  default) — it is the one place editor type appears in this window.
- **Light/dark automatic.** All chrome adapts via dynamic system colors and `NSAppearance`. The
  theme picker additionally offers **"Match system appearance"** so the document theme itself
  follows light/dark.
- **Motion.** Only the standard Preferences pane cross-fade + window resize (`NSWindow` standard
  animation). Honor **Reduce Motion** (no cross-fade then — instant swap).

**What we deliberately DON'T add:**

- **No Save / Cancel / Apply buttons** — instant-apply only (the macOS way).
- **No sidebar / source-list navigation** — three panes warrant a **toolbar**, not a sidebar
  (sidebar is for many panes; HIG reserves it for large settings sets).
- **No nested sub-panes, no "Advanced…" disclosure, no search field** — the set is small enough to
  read at a glance.
- **No custom color pickers or per-token theme editing** — the user picks from shipped themes
  (`Theme.defaultLight` / `Theme.defaultDark` + any registered themes); building/editing themes is
  a later layer, not this core.
- **No resize grips, no full-screen, no tabs-of-windows** — it is a utility Settings window.

---

## 4. Layout

ASCII wireframe — the Settings window with its toolbar of tabs, showing the **Appearance** pane:

```
        ┌──────────────────────────────────────────────────────────┐
title →  ●  ○  ○                Settings                            │   (standard title bar)
        ├──────────────────────────────────────────────────────────┤
toolbar │   ⚙        🎨            🔤                                 │   (one item per pane,
tabs →  │ General  [Appearance]  Editor                              │    icon over label;
        ├──────────────────────────────────────────────────────────┤    Appearance selected)
        │                                                            │
        │  Theme                                                     │  ← section header
        │            Theme:  [ Solarized Dark        ▾ ]             │  ← Picker (pop-up)
        │                    ◉ Match system appearance               │  ← Toggle / checkbox
        │                                                            │
        │  Font                                                      │  ← section header
        │      Editor Font:  [ SF Mono        ▾ ]   Size [ 13 ⌃⌄]    │  ← font Picker + Stepper
        │                                                            │
        │  Preview                                                   │  ← section header
        │   ┌────────────────────────────────────────────────────┐  │
        │   │ 1  func greet(_ name: String) -> String {           │  │  ← live swatch:
        │   │ 2      let msg = "Hello, \(name)"  // wave           │  │     selected theme +
        │   │ 3      return msg                                   │  │     editor font, with
        │   │ 4  }                                                │  │     gutter + caret line
        │   └────────────────────────────────────────────────────┘  │
        │                                                            │
        └──────────────────────────────────────────────────────────┘

   Editor pane (when the “Editor” tab is selected):
        ├──────────────────────────────────────────────────────────┤
        │  Indentation                                               │  ← section header
        │      Indent using:  [● Spaces   ○ Tabs]                    │  ← segmented control
        │            Width:   [ 4 ⌃⌄]  columns                       │  ← Stepper
        │                     ◉ Auto-indent new lines                │  ← Toggle
        │                                                            │
        │  Display                                                   │  ← section header
        │                     ◉ Soft-wrap long lines                 │  ← Toggle
        │                     ○ Show invisibles (spaces · tabs → )   │  ← Toggle
        │                     ◉ Highlight current line               │  ← Toggle
        ├──────────────────────────────────────────────────────────┤
```

### Block-by-block placement

**A. Title bar (top).** Standard `NSWindow` title bar, centered title **"Settings"** (or the
selected pane name, "Appearance" / "Editor" / "General", per the system convention where the title
reflects the pane). Traffic-light close at top-left. No toolbar-collapse, no full-screen control.

**B. Toolbar of tabs (directly under the title bar, full width).** Three `NSToolbarItem`s rendered
as **selectable pane tabs** (icon above label, the Preferences toolbar style):

- **General** — `gearshape`, leftmost.
- **Appearance** — `paintpalette`.
- **Editor** — `textformat`, rightmost.

Exactly one is selected; selection swaps the pane below and resizes the window to fit. Items are
**keyboard-selectable** (⌃⇥ moves between toolbar tabs; ⌘1/⌘2/⌘3 may select pane 1/2/3 per common
convention).

**C. Pane content area (below the toolbar).** A grouped `Form`. Section headers are left-aligned
`secondaryLabelColor` captions; rows have a **right-aligned trailing label** + control. The three
panes:

**Appearance pane (C-app):**
- **Theme** section:
  - **Theme** row — trailing label "Theme:", a **`Picker` pop-up** listing all registered themes
    (top-left of the control column). Top-right of this row sits nothing (single control).
  - **Match system appearance** row — a **`Toggle`** ("Match system appearance"). When ON, the app
    chooses `Theme.defaultLight` in light mode and `Theme.defaultDark` in dark mode automatically,
    and the explicit Theme picker dims to show it is system-driven (or shows the resolved theme,
    disabled).
- **Font** section:
  - **Editor Font** row — trailing label "Editor Font:", a **`Picker`** of installed *monospaced*
    fonts (left), and a **`Stepper` (with numeric field)** for **Size** (right), monospaced digits.
- **Preview** section:
  - **Live swatch** — a small, **non-editable** multi-line code sample (4–6 lines), rendered with
    the **current theme + current editor font/size**, including a faux **gutter** and a
    **current-line band**, so theme, font, and current-line color are all visible at once. Spans the
    pane width.

**Editor pane (C-edit):**
- **Indentation** section:
  - **Indent using** row — trailing label "Indent using:", a **segmented control** `[Spaces | Tabs]`.
  - **Width** row — trailing label "Width:", a **`Stepper`** (columns; range e.g. 1–16) with a
    trailing "columns" caption.
  - **Auto-indent** row — a **`Toggle`** "Auto-indent new lines".
- **Display** section:
  - **Soft-wrap** row — a **`Toggle`** "Soft-wrap long lines".
  - **Show invisibles** row — a **`Toggle`** "Show invisibles" with a dim sample caption "(spaces ·
    tabs →)".
  - **Highlight current line** row — a **`Toggle`** "Highlight current line".

**General pane (C-gen):**
- **Files** section:
  - **Default encoding** row — trailing label "Default text encoding:", a **`Picker`** with
    **"Automatic (detect)"** as the default first item, then explicit choices (UTF-8, UTF-16, common
    legacy). This governs the *fallback/new-file* encoding; per-open detection (PRP-04) is unchanged.
- **On launch** section:
  - **Restore windows** row — a **`Toggle`** "Reopen last window on launch" (restore last
    window/position — UX-10/PRP-06 lifecycle).

There is **no button bar** at the bottom of any pane — closing the window is the only "done".

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module + intent, from `../PRPs/`) |
|---|---|---|
| **B. Toolbar tabs** | Click or ⌃⇥ / ⌘1–3 selects a pane; window resizes to fit; selection persisted so the window reopens on the last pane | App UI only (no engine). Selected-pane index stored in the **settings store** (this PRP, §6). Respects Reduce Motion for the swap. |
| **C-app Theme picker** | User picks a theme → document(s) recolor **immediately**; choice persisted | **HighlightKit (PRP-05):** set the active `Theme`; call `HighlightController.setTheme(_:)` on every open document's controller — recolors from **cached spans, no re-parse** (PRP-05 Step 11). |
| **C-app Match system appearance** | Toggle ON → theme follows light/dark; theme picker reflects/dims; OFF → use the explicitly picked theme | **HighlightKit (PRP-05):** on `NSApp.effectiveAppearance` change, resolve to `Theme.defaultLight`/`defaultDark` and call `setTheme`. App observes appearance (UX-10). |
| **C-app Editor Font + Size** | Pick font / change size → open documents **reflow** to the new editor font live; persisted | **RenderKit (PRP-02/PRP-07):** set the editor font on `DocumentView`; viewport relayouts the **visible range** with the new font metrics; gutter digit width recomputes. Independent of UI font (UX-00 §2). |
| **C-edit Indent using (Spaces/Tabs)** | Switch updates `IndentSettings.useSpaces`; affects future indent/auto-indent/Tab; persisted | **RenderKit/PRP-07:** write `PresentationConfig.indent.useSpaces`. Used by `Indenter` for Tab/Shift-Tab/auto-indent and tab-stop rendering (PRP-07 §4.5). |
| **C-edit Width** | Stepper updates `IndentSettings.width`; tab **display width** and spaces-per-level both update live; persisted | **RenderKit/PRP-07:** write `PresentationConfig.indent.width`. Drives the paragraph-style **tab stops** (visual tab width) and the indent unit. |
| **C-edit Auto-indent** | Toggle copies-previous-line-indent on Return on/off; persisted | **EditKit/RenderKit (PRP-03/PRP-07):** gate `Indenter.autoIndentNewline` so Return inserts leading whitespace only when ON. |
| **C-edit Soft-wrap** | Toggle wrap on/off → visible lines re-wrap / horizontal scroller appears; persisted | **RenderKit/PRP-07:** set `PresentationConfig.softWrap`; `WrapController` reconfigures container width + horizontal scroller (PRP-07 Step 5/6), viewport-only relayout, caret offset preserved. |
| **C-edit Show invisibles** | Toggle draws `·`/`→`/`¬` overlay on/off — **zero** metric change; persisted | **RenderKit/PRP-07:** set `PresentationConfig.showInvisibles`; `InvisiblesRenderer` repaints visible lines (PRP-07 Step 4). Single repaint. |
| **C-edit Highlight current line** | Toggle the gutter band + document row band on/off; persisted | **RenderKit/PRP-07:** flag in `PresentationConfig`; `GutterView`/`DocumentView` current-line band (PRP-07 Step 3) honors it. |
| **C-gen Default encoding** | Pick "Automatic" or a specific encoding; affects new files / fallback only; persisted | **FileKit (PRP-04):** supply the chosen default/fallback encoding to the open/new path; per-file **detection** (PRP-04) still runs and is shown ambiently (UX-08). |
| **C-gen Reopen last window** | Toggle restore-on-launch on/off; persisted | **App lifecycle (PRP-06 / UX-10):** sets the window-restoration preference read at launch (`restorable` / state restoration). |
| **Preview swatch (C-app)** | Re-renders on any theme/font/size change; non-interactive | **HighlightKit + RenderKit:** a tiny embedded read-only render using the same `Theme`/`HighlightSink` paint path so the swatch is truthful (what you see is what the document shows). |

**Global to every block:** each control is **two-way bound** to the persisted settings store
(§6); writing a value (a) persists it and (b) pushes it to the owning module on every open
document — **instant-apply, no Save**. No control here ever blocks the main thread; module work
that is non-trivial (relayout, recolor) is dispatched as the owning PRP already prescribes.

---

## 6. Building the API (no code)

The surface needs one new small thing (a **settings store with live observation**) and the **wiring**
from each control to the module that already owns the behavior. No engine logic is invented here.

### 6.1 The settings store + observation (the heart of instant-apply)

**Job.** Hold every user preference as the single source of truth, persist it durably, and notify
every interested module the instant a value changes — so a change in the Settings window applies
live to all open documents and survives relaunch.

**Inputs.** Reads/writes typed keys: `themeID: String`, `matchSystemAppearance: Bool`,
`editorFontName: String`, `editorFontSize: Double`, `indentUseSpaces: Bool`, `indentWidth: Int`,
`autoIndent: Bool`, `softWrap: Bool`, `showInvisibles: Bool`, `highlightCurrentLine: Bool`,
`defaultEncoding: EncodingChoice` (an enum where `.automatic` is the default), `restoreLastWindow:
Bool`, and the UI-only `selectedSettingsPane: Int`.

**Outputs.** (a) An **observable object** (SwiftUI `@Observable` / `ObservableObject`) the Settings
window binds its controls to directly — two-way bindings, so editing a control writes the store.
(b) A **change notification** per key (Combine publisher / `@Observable` tracking / a typed
delegate) that the per-document presentation layer subscribes to.

**Persistence.** Back the store with **`UserDefaults`** (standard macOS, free iCloud-free
durability, atomic, no file format to invent). On write, persist immediately (instant-apply); on
launch, read defaults, falling back to the engine defaults (`IndentSettings.default`,
`PresentationConfig` defaults, `Theme.defaultLight/Dark`) so a fresh install is sensible.

**Edge / error behavior.** A persisted font that is no longer installed → fall back to **SF Mono**
and leave the stored value (so reinstalling the font restores it). A persisted `themeID` that no
longer exists → fall back to the default theme for the current appearance. An out-of-range
`indentWidth` is clamped to the allowed range (e.g. 1–16). Reading a missing key → engine default.
Never throw into the UI.

**Threading.** The store is **main-actor** (it drives UI and pushes to main-thread render config).
Writes are O(1). Pushing a change to modules **must not block the main thread**: the store sets the
in-memory config (cheap, main-thread) and lets each module's *own* async machinery do the heavy
work — `HighlightController.setTheme` recolors from cached spans (no re-parse, PRP-05 Step 11);
`WrapController`/viewport relayout is **visible-range-only** (PRP-07); the highlight engine actor is
never touched from here.

**Owned by.** This UX PRP introduces the store as app-shell glue (a `SettingsStore`); it contains
**no editor logic** — only persisted values + change fan-out. It is a thin seam over the existing
`PresentationConfig` (PRP-07) and `Theme` (PRP-05), not a replacement.

### 6.2 Applying a setting to every open document (the fan-out)

**Job.** When a stored value changes, reach **all** open document windows and update the matching
module so the change is seen everywhere at once.

**How.** Keep a registry of live document controllers (the app already tracks open windows for
lifecycle, PRP-06). On a settings change, iterate live controllers and call the relevant entry
point:

- theme / match-appearance → each doc's `HighlightController.setTheme(_:)`;
- editor font/size → each doc's `DocumentView` editor-font setter (RenderKit relayout);
- indent/wrap/invisibles/current-line → write each doc's `PresentationConfig` (PRP-07 fields), which
  already trigger the correct viewport-only relayout/repaint;
- auto-indent → the `Indenter` gate flag;
- default encoding / restore-window → app-level (consumed at next open / next launch; no live
  document mutation needed).

**Outputs.** Visible change in every open window within one frame for repaint-class settings
(invisibles, current-line, theme-from-cache); within the relayout budget for font/wrap (still
visible-range-only, never a full-document pass).

**Edge behavior.** No open documents → store the value only; it applies when a document next opens
(documents read the store on creation). A document mid-relayout coalesces the change with its normal
invalidation (idempotent set + `needsDisplay`).

**Threading.** All fan-out runs on the **main actor** setting lightweight config; the actual
parse/layout cost is borne by the modules' existing background actors / viewport-only paths. The
Settings window never awaits engine work.

### 6.3 The live preview swatch

**Job.** Render a small, fixed code sample with the **currently chosen** theme + editor font + size
+ current-line color, truthfully (same paint path as a real document), updating on every change.

**Inputs.** Current `Theme`, editor font/size, highlight-current-line flag. A fixed multi-line
sample string with a known language (e.g. Swift) so its spans are stable.

**Outputs.** A repaint of the swatch on any Appearance change — driven by the same observation in
§6.1; uses `HighlightController.setTheme` semantics (cached spans recolor) so it is visually
identical to what documents will show.

**Threading.** Tiny fixed sample → its one-shot parse + paint is negligible and visible-only; runs
through the normal HighlightKit actor once, then recolors from cache on theme changes (no re-parse).

**Owned by.** UX glue; reuses HighlightKit (PRP-05) + RenderKit (PRP-02) read-only.

---

## 7. Tests to validate

### UX acceptance (looks/feels right, HIG, keyboard, light/dark, VoiceOver)

- **Native Settings idiom.** The window is a standard ⌘ , Settings window: a **toolbar of tabs**
  (General / Appearance / Editor), grouped form rows, **no Save/Cancel/Apply** anywhere; switching
  tabs resizes the window to fit the pane (and instant-swaps under Reduce Motion).
- **Instant-apply.** Changing any control takes effect **without any confirmation button**; closing
  the window does not discard anything (verified by reopening — values persist).
- **Live theme preview.** Changing the Theme picker recolors the **preview swatch immediately**
  (within a frame) and equally recolors any open document behind the window — no flicker, no
  re-parse stall.
- **Keyboard navigation.** Full keyboard: ⌃⇥ (or ⌘1/⌘2/⌘3) moves between toolbar tabs; Tab moves
  between rows; pickers/steppers/toggles are operable by keyboard; focus ring is the system default.
- **Light/dark.** All window chrome adapts automatically; with **Match system appearance** ON,
  toggling the OS between light and dark switches the document theme and the swatch accordingly.
- **VoiceOver.** Every control has a clear label (e.g. "Indent using, Spaces selected, segmented
  control"; "Editor Font, SF Mono, pop-up button"); section headers are announced; the toolbar tabs
  announce selected state.

### Functional (each block does the right thing against its API, and **persists**)

- **Theme** → `HighlightController.setTheme` called for each open document; recolor uses cached spans
  (no re-parse — assert parse count unchanged, mirroring PRP-05 Step 11's test). Persists: relaunch
  reopens with the same theme.
- **Match system appearance** → flipping the OS appearance resolves to default light/dark theme and
  recolors; persisted.
- **Editor font/size** → open documents relayout to the new font (gutter width recomputes); a
  removed font falls back to SF Mono without losing the stored name; persisted across launch.
- **Indent using / Width** → `IndentSettings.useSpaces` / `.width` update; subsequent Tab/auto-indent
  use the new unit and tab stops render the new visual width (PRP-07 Indenter/tab-stop tests);
  width clamps to range; persisted.
- **Auto-indent** → Return copies leading whitespace only when ON; persisted.
- **Soft-wrap / Invisibles / Highlight current line** → each flips the matching `PresentationConfig`
  field and produces the PRP-07 behavior (wrap/horizontal-scroller, `·/→/¬` overlay with zero metric
  change, current-line band on/off); each persists across launch.
- **Default encoding** → "Automatic" leaves per-file detection (PRP-04) intact; a specific choice is
  used as new-file / fallback encoding; persisted.
- **Reopen last window** → ON restores last window/position at next launch; OFF launches to the
  icon-only/empty state (UX-10/PRP-06); persisted.
- **Selected pane** → the window reopens on the last-used tab.

### Felt-performance (the §7 P-targets, as experienced here)

- **Theme switch recolors immediately** — the document (and swatch) repaint within **one frame** of
  the picker change, with **no re-parse** (rides PRP-05 P6 ≈ `< 5 ms` recolor-from-cache); the user
  perceives instant recoloring, not a flash-of-plain-text.
- **Font / wrap change stays fluid** — relayout is **visible-range-only** (PRP-07): typing/scroll
  budgets (P3 `< 8 ms`, P4 60 fps) are unaffected; no full-document layout is triggered by a
  settings change (assert no all-lines pass, per PRP-07's P3 measure).
- **No main-thread block** — toggling any setting never beachballs even with a 1 GB file open behind
  the window: the store's push is O(1) main-thread config; heavy work stays on the modules' existing
  background/visible-only paths.
