# UX-06 — Command Palette (Spotlight modal)

> Inherits everything in [UX-00 — Design System & House Rules](UX-00-design-system.md): principles,
> tokens, the **Floating Panel** component, and the per-surface template (§4). Read UX-00 first.

---

## 1. Header

- **ID:** UX-06
- **Surface:** Command palette — a Spotlight-style floating, centered, blurred panel summoned by
  keyboard, that fuzzy-searches **both** commands and files and runs them by keyboard alone.
- **Appears when:** The user presses the summon shortcut (**⌘⇧P**, baseline menu equivalent; or the
  optional global hotkey ⌘⇧Space), or chooses **View ▸ Command Palette…**, or picks
  "Command Palette…" from the menu-bar **Status Item Menu** (UX-01). Works with any document window
  key — or with no window open at all.
- **Binds to APIs:**
  - `AppShell` ▸ **Palette** (`../PRPs/PRP-09-spotlight-palette.md`) — `CommandRegistry` /
    `PaletteCommand` (the command seam), `FuzzyMatcher` (subsequence scoring), `FileSearchSource` /
    `RecentFilesSource` (streaming file search), `PaletteModel` (ranking + selection),
    `PalettePanel` / `PaletteController` (the prebuilt floating panel + summon path), `HotKeyRegistrar`.
  - `AppShell` (`../PRPs/PRP-08-macos-shell.md`) — menu key equivalent, status-item menu item,
    recent-files list (feeds `RecentFilesSource`), and the document-open path (`openFile`).
- **Status:** Draft

---

## 2. The feature

The user wants to **do anything in the editor without leaving the keyboard or hunting through
menus** — run a command (New, Open, Save, Find, Toggle Wrap…) or jump to a recent file — by
pressing one shortcut, typing a few characters, and hitting Enter. It is the editor's universal
"go anywhere, do anything" entry point.

The Apple-principles intent: this surface is the showcase of **deference + depth**. It must *be*
macOS Spotlight, not resemble it — the same live system blur over the desktop, the same rounded
weightless card floating in the upper third of the screen, the same instant appearance. It steals
no space from the document, demands no decision, and vanishes on Esc. Nothing about it should read
as "our custom UI"; it should read as a system facility the editor happens to host.

---

## 3. Design — Think Apple

**Material (depth, deference).** A **Floating Panel** (UX-00 §3): an `NSPanel`
(`.nonactivatingPanel`, `.hudWindow`) whose entire body is an `NSVisualEffectView` —
`material = .hudWindow`, `blendingMode = .behindWindow`, `state = .active`. This is *real* system
glass: it blurs the desktop and windows behind it (true Spotlight depth), and follows light/dark
automatically through `NSAppearance`. The panel itself draws nothing — it is transparent
(`isOpaque = false`, clear background); the rounded card is the visual-effect view's layer
(`cornerRadius` ≈ 12, system shadow). Because it is `.nonactivatingPanel`, summoning it does **not**
deactivate the document window or shuffle focus — exactly Spotlight's behavior.

**Type (clarity).** The search field uses a **large SF Pro** size (~22 pt), the field of a Mac
person typing into Spotlight. Result titles are SF Pro body; subtitles (file paths / command
detail) are `secondaryLabelColor`. Matched query characters are **bold** within the title so the
person sees *why* a row matched. No custom fonts, no tracking tweaks.

**Color (deference).** Semantic system colors only: `labelColor` for titles,
`secondaryLabelColor` for subtitles and the shortcut hint, `controlAccentColor` /
`selectedContentBackgroundColor` for the selected-row fill. No literal hex anywhere; the blur and
vibrancy carry the look. Light/dark is automatic.

**Symbols (clarity).** A leading **`magnifyingglass`** SF Symbol in the search field — the one
universal "this is search" cue, matched in weight to the field text. Per-row icons are SF Symbols:
`command` for a command row, `doc` / `doc.text` for a file row, rendered in `labelColor`.

**Motion (deference).** Summon = a subtle fade/scale-in via `animationBehavior = .utilityWindow` /
standard `NSAnimationContext`, exactly like Spotlight. No bounce, no bespoke easing. Honor
**Reduce Motion** — when set, appear instantly with no scale. Dismissal is an immediate orderOut.

**What we deliberately DON'T add:**
- **No title bar, no traffic lights, no window chrome** — just the rounded blurred rectangle.
- **No custom background, gradient, border, or drop-shadow styling** — the system material and
  system shadow are the entire look. A flat opaque box would violate the house mantra.
- **No tabs, modes, categories, settings gear, or "scopes" UI** — one field, one ranked list.
  Spotlight doesn't ask you to pick a category first; neither do we.
- **No mouse requirement** — clicking a row is a bonus; the contract is keyboard-only
  (arrows + Enter, Esc). No close button, no resize grip.
- **No spinner / beachball while files load** — commands paint instantly and files stream in
  underneath; the field is typable before any file search returns (UX-00 §5 "never a blank freeze").
- **No persistence of the query** between summons — each open is a clean field (Spotlight-clean).

---

## 4. Layout

ASCII wireframe — centered, upper-third of the active screen, floating over a blurred desktop:

```
              ╔══════════════════════════════════════════════════════════════╗
              ║                                                                ║   ← Floating Panel
              ║   ⌕   Search commands and files…                              ║      (NSPanel, .hudWindow
              ║                                                                ║       system blur, rounded,
              ╟────────────────────────────────────────────────────────────╢       no title bar)
              ║                                                                ║
              ║  ⌘  Open File                                          ⌘O    ║   ← selected row
              ║      Open a file from disk                                    ║      (accent highlight)
              ║                                                                ║
              ║  ⌘  Open Recent…                                              ║
              ║      Reopen a recently used file                              ║
              ║                                                                ║
              ║  ⌘  Save                                               ⌘S    ║
              ║                                                                ║
              ║  ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔  (commands ↑ / files ↓)
              ║                                                                ║
              ║  📄  notes.md                                                 ║   ← file rows stream in
              ║      ~/Documents/notes.md                                     ║      below commands
              ║                                                                ║
              ║  📄  main.swift                                               ║
              ║      ~/Projects/app/Sources/main.swift                       ║
              ║                                                                ║
              ╚══════════════════════════════════════════════════════════════╝
                         (desktop + windows visibly blurred behind)
```

**Block-by-block (top → bottom):**

- **The panel (whole surface).** The Floating Panel itself — fixed content width ≈ 640 pt
  (Spotlight-like), height grows to fit results up to a cap then the list scrolls. Centered
  horizontally on the active screen, top edge ~20–22% down from the top. Rounded corners + system
  shadow come from the visual-effect view; the panel is transparent.

- **Search field (top region, full width).** A borderless, plain `TextField` with a **leading
  `magnifyingglass`** SF Symbol and placeholder "Search commands and files…". Large type (~22 pt),
  generous padding (~16 pt). This is the only text-entry control and the first responder on summon.
  No clear-button chrome, no trailing controls.

- **Divider (under the field).** A faint system `Divider` (low opacity) separating the field from
  the results — the only separator on the surface.

- **Results list (fills the rest, scrollable).** A `ScrollView` + `LazyVStack` of ranked rows.
  **Commands rank above files** at equal score, so the common actions sit at the top; a subtle
  visual break (or simply ordering) marks where file rows begin. The list auto-scrolls to keep the
  selected row visible during arrow navigation. When empty-query, it lists all commands (then recent
  files). When no row matches, it shows a quiet "No results" line — never a blank void.

  - **Each row (left → right):**
    - **Leading icon** — SF Symbol: `command` (command) or `doc`/`doc.text` (file), in `labelColor`.
    - **Title** — primary `labelColor` text; the **matched query characters are bold**
      (`AttributedString` driven by `FuzzyMatch.matchedIndices`).
    - **Subtitle** (second line, dimmed) — the command's detail line, or the file's full path in
      `secondaryLabelColor`. Truncates middle for long paths.
    - **Right-aligned shortcut hint** (trailing) — for commands that have a standard key equivalent,
      a dimmed glyph string (e.g. `⌘O`, `⌘S`) so the person learns the direct shortcut. Files have
      none. Rendered `secondaryLabelColor`, never competing with the title.
    - **Selected-row highlight** — the row at the current selection is filled with
      `selectedContentBackgroundColor` / accent, rounded to match Spotlight's pill.

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module ▸ intent) |
|---|---|---|
| **Panel summon** | Shortcut / menu / status-menu item → panel fades in centered-upper, field focused & typable; previously active window keeps its place | `PaletteController.toggle()/show()` (PRP-09) ▸ order the **prebuilt** panel front, center on active screen, make key, focus the field — O(1), < 50 ms (P12). `.nonactivatingPanel` keeps the doc window's place. Summon binding: menu `⌘⇧P` (PRP-08) + optional `HotKeyRegistrar` global hotkey (PRP-09). |
| **Search field** | Empty → all commands then recent files; typing → live re-rank; backspace/clear → re-rank; never stalls | `model.query` set → `PaletteModel.updateResults()` (PRP-09, debounced ~30 ms) ▸ synchronously rank commands via `FuzzyMatcher.best(query:in: [title]+keywords)` and publish instantly; reset selection to row 0. |
| **Command ranking** | Commands matched & ordered by score; commands always above files at equal score | `FuzzyMatcher.match/best` (PRP-09) ▸ subsequence scoring with contiguous / boundary / earliness / shortness bonuses; returns matched index ranges for bolding; non-matches dropped. |
| **File search (streaming)** | File rows appear under commands and merge in as they arrive; field stays typable throughout | `FileSearchSource.search(query)` → `RecentFilesSource` default (PRP-09) ▸ `AsyncStream<FileHit>` on a background `Task`; each hit fuzzy-matched on name then full path; merged keeping commands-first/score order. Seam: a later `mdfind`/tree source attaches here without changing callers. |
| **Selection** | ↓/↑ move highlight (clamped at ends); list auto-scrolls to keep selection visible; mouse hover/click selects | `PaletteModel.moveSelection(±1)` (PRP-09) ▸ clamp into `0..<results.count`; SwiftUI `ScrollViewReader` scrolls to `selection`. Nav keys are routed at the **panel** (`PalettePanel.keyDown`) so they work regardless of SwiftUI focus quirks. |
| **Run selection** | Enter on a command runs it & dismisses; Enter on a file opens it & dismisses; click does the same | `PaletteModel.runSelected()` (PRP-09) ▸ `.command` → `PaletteCommand.action()`; `.file` → injected `openFile(url)` (PRP-08 document-open path). Then `onRun` → `controller.hide()`. |
| **Dismiss** | Esc closes with no action; closing also clears the query/results | `PalettePanel.keyDown` (`kVK_Escape`) / `cancelOperation(_:)` → `controller.hide()` (PRP-09) ▸ `orderOut` + `model.reset()` so the next summon is clean. |
| **Light/dark + Reduce Motion** | Material, text, accent follow appearance live; summon animation respects Reduce Motion | `NSVisualEffectView` + semantic colors (auto via `NSAppearance`); `NSWorkspace…shouldReduceMotion` gates the fade/scale (UX-00 §2 Motion). |

---

## 6. Building the API (no code)

Each item names the job, inputs, outputs, edge behavior, threading, and the owning engineering PRP.
Describe — **do not** write code.

- **Command registry as a seam — `CommandRegistry` / `PaletteCommand`** *(PRP-09 ▸ AppShell/Palette)*.
  A single main-actor registry holding `(id, title, optional subtitle, optional keywords, action)`
  entries. *Inputs:* `register(...)` calls (built-in commands at launch; later layers add their own —
  this is the documented extension point). *Outputs:* the ordered list the model ranks over.
  *Edges:* registering a duplicate `id` replaces in place (count unchanged, latest wins);
  `unregister` removes and re-indexes. *Threading:* main-actor only (actions touch UI); registration
  is cheap and done at launch so the list is pre-indexed before any summon.

- **Subsequence fuzzy scoring — `FuzzyMatcher`** *(PRP-09)*. A pure function scoring a query against a
  candidate. *Inputs:* lowercased query + candidate. *Behavior:* a query matches if every query
  character appears **in order** (not necessarily contiguous); among matches, reward **contiguous
  runs**, **word-boundary** hits (string start, or after space/`_`/`-`/`/`/`.`, or a camelCase hump),
  **earliness** (front of the candidate), and **shortness** (less noise); penalize gaps between
  matched characters. *Outputs:* a score plus the **matched index list** (so the UI bolds those
  characters), or `nil` for no match (filtered out). `best(query:in:)` returns the strongest of a
  command's `[title] + keywords`. *Edges:* empty query → score 0, no indices, everything matches (so
  the empty field lists all commands). Case-insensitive. *Threading:* pure/synchronous — cheap enough
  to run on the main thread for the whole command list and for each streamed file batch.

- **Streaming file search — `FileSearchSource` / `RecentFilesSource`** *(PRP-09, consuming PRP-08
  recents)*. A protocol whose `search(query)` returns an **`AsyncStream<FileHit>`** (`FileHit` =
  url + display name). *Inputs:* the query; the recent-files list (injected from PRP-08's status item
  as a closure). *Behavior:* yield recents whose name or full path fuzzy-matches; empty query yields
  all recents, most-recent first. *Outputs:* a stream consumed by the model and merged in under the
  commands. *Edges:* no recents / no match → the stream simply finishes (empty). The `AsyncStream`
  shape is deliberate so a later directory walker or `mdfind`/Spotlight-backed source can stream
  lazily **without changing any caller** (the file-search seam). *Threading:* runs on a background
  `Task`; results are hopped to the main actor to update `@Published results` — **never blocks** the
  field becoming typable (this is the part that could be slow, so it is the part that streams).

- **Ranking + selection model — `PaletteModel`** *(PRP-09)*. A main-actor `ObservableObject` holding
  `query`, `results`, `selection`. *Job:* on each query change (debounced ~30 ms) synchronously rank
  commands and publish them **immediately** (list never blank), reset selection to 0, cancel any prior
  file `Task`, then start a new one that merges streamed file hits keeping **commands-first /
  score-desc / title-asc** order. `moveSelection(±)` clamps; `runSelected()` dispatches command
  action or file-open then asks the controller to hide; `reset()` clears state on dismiss.
  *Threading:* `@MainActor`; only the file scan is off-main.

- **Prebuilt-panel summon path (P12) — `PalettePanel` + `PaletteController`** *(PRP-09)*. The Floating
  Panel and its `NSVisualEffectView` + hosted SwiftUI contents are **constructed once at launch**
  (from PRP-08's `applicationDidFinishLaunching`, which calls `PaletteController.prepare()`), then
  kept resident. *Summon (`show()`):* compute origin on the active screen (centered, ~20% from top),
  `orderFrontRegardless()`, `makeKey()`, make the field first responder, clear the query — all
  O(1)/O(#commands) work, **no view construction**, so key→visible-&-typable lands well under 50 ms
  (P12). The panel overrides `canBecomeKey → true` (so a borderless HUD panel can take keystrokes)
  and routes ↑/↓/Enter/Esc in `keyDown` to the model/controller (keyboard-only guarantee). *Edges:*
  toggling while visible hides; panel identity is stable across summons (assert in tests).
  *Threading:* all on the main actor; the only async work is the file stream.

- **Summon binding — menu + hotkey** *(PRP-08 menu/status item; PRP-09 `HotKeyRegistrar`)*. Required
  baseline: a **View ▸ "Command Palette…"** menu item with key equivalent **⌘⇧P** → `toggle()`
  (works whenever the app is active, no entitlement) and the same action from the **Status Item Menu**
  (UX-01) so it's reachable with no window. Optional seam: a `HotKeyRegistrar` (Carbon
  `RegisterEventHotKey`) for a true global, consumable hotkey even when not frontmost.

---

## 7. Tests to validate

**UX acceptance (looks & feels like macOS Spotlight; HIG conformance):**
- Summoned panel is **rounded, blurred (you can see the desktop/windows through it), with no title
  bar or traffic lights** — reads as system glass, not a flat custom box. Centered, upper-third of the
  active screen.
- Material, text, accent, and selection follow **light ↔ dark** live (toggle System Settings ▸
  Appearance) with **no manual theming**.
- The search field shows a leading **`magnifyingglass`** symbol and the large Spotlight-style field;
  the selected row has the accent pill; **matched characters are bold**; the right-aligned shortcut
  hint shows for commands that have one.
- **Keyboard-only** operation: ↑/↓ move the selection (auto-scrolling to keep it visible), Enter
  runs/opens, Esc dismisses — no mouse needed at any step.
- **Reduce Motion** honored (appears instantly, no scale) and **VoiceOver** reads the field label and
  each row's title + subtitle + role.
- Summoning does **not** make the previously active document window visibly "switch" or lose its
  place (effect of `.nonactivatingPanel`).

**Functional (each block does the right thing against the API):**
- Typing `open` puts the **Open File** command at `results[0]`; recent **files** matching appear
  **below** the commands and stream in without the field stalling.
- Enter on a command **runs it** (verified via the action's effect) and the palette dismisses; Enter
  on a file **opens it** through the PRP-08 document path and dismisses; Esc dismisses with **no
  action**.
- Fuzzy ranking is sane: contiguous/short matches beat spread/long ones; boundary hits beat mid-word;
  non-matching queries produce "No results"; empty field lists all commands then recents; bolded
  indices line up with the actual matched characters.
- Reopening after dismiss shows a **clean, empty** field (query/results reset).

**Felt-performance (P12):**
- **Summon < 50 ms** (key/menu → visible **and** typable), because the panel is prebuilt and `show()`
  is only origin math + `orderFront` + `makeKey` + focus. Measured by `PaletteSummonPerfTests`
  (median < 0.050 s) and confirmed by the manual "press ⌘⇧P — appears with no visible delay" check.
- Panel **instance identity is stable** across repeated summon/hide (no per-summon allocation).
- File search **never blocks** the field: the field accepts keystrokes before any file result returns
  (commands paint synchronously; files merge in under them).
