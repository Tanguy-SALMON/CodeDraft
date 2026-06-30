# UX-02 — Document Window: Chrome & Layout

> Inherits everything in [`UX-00-design-system.md`](./UX-00-design-system.md): the three Apple
> principles, the look-&-feel tokens (§2), the shared component vocabulary (§3), and the per-surface
> template (§4). This file follows that template **exactly**.

---

## 1. Header

| Field | Value |
|---|---|
| **ID** | UX-02 |
| **Surface** | Document window — chrome & layout (the editing *stage*) |
| **Appears when** | A document is opened (File ▸ New/Open, drop on the menu-bar icon, Open Recent, reopen-from-dock, window restoration). One window per document; multi-window supported. |
| **Binds to APIs** | `RenderKit` — `DocumentRenderView` host, `DocumentView` viewport, caret/selection model (PRP-02); `RenderKit/Presentation` — `GutterView`, `PresentationConfig`, current-line band (PRP-07); `AppShell` — `EditorWindowController`, native chrome, light/dark, full-screen, lifecycle (PRP-08); `FileKit` — encoding / EOL / read-only metadata for the Status Strip (PRP-04); `BufferKit` — `lineCount`, `position(ofByteOffset:)` for line:column (PRP-01). |
| **Status** | Draft |

> **Scope boundary.** This surface owns the *window and its frame* — title bar, gutter rail, the
> content area where the text view lives, the Inline Banner slot, scrollbars, and the bottom Status
> Strip. It does **not** own the *typing interactions* (caret/selection/multi-cursor mechanics →
> **UX-04**), opening flows (**UX-03**), find (**UX-05**), or the mode chip's deeper meaning
> (**UX-08**). Here we build the stage; other surfaces direct the play on it.

---

## 2. The feature

The user has a file and wants to **read and edit it**, with nothing between them and their text. The
document window is the room that holds the work: a real Mac window with a real title bar, the text
filling almost all of it, line numbers down the left, a thin strip at the bottom that quietly answers
"where am I, what is this file," and — only when something is worth saying — a one-line banner under
the title bar.

**Apple-principles intent:**

- **Clarity** — the editing surface is the hero. Every other region is sized to the minimum that does
  its job and no more. The text never competes with chrome for attention.
- **Deference** — this is a *system* window: native title bar, native scrollers, native full-screen,
  automatic light/dark. We add no custom window styling. A user cannot tell our window from
  TextEdit's except by what's inside it.
- **Depth** — the document is the base plane. The Inline Banner and Status Strip are thin shelves at
  the edges using system materials, present but recessive; transient surfaces (palette, find,
  sheets) float *above* this window (their own UX files), never carving into it.

---

## 3. Design — Think Apple

**Material.** The document content area is opaque and theme-owned (the editor background color from
the active **Theme**, the only place literal colors live per UX-00 §2). The chrome around it is
system: the title bar is the native `.titled` window title bar (no custom toolbar in this core); the
**Inline Banner** uses `.underWindowBackground`; the **Status Strip** sits on
`controlBackgroundColor` separated by a hairline `separatorColor`. We do **not** paint a flat opaque
rectangle where a system material belongs.

**Type.** All chrome text is **SF Pro** via `.preferredFont(forTextStyle:)` honoring Dynamic Type.
The **gutter numerals** and the **line:column** field in the Status Strip use **monospaced digits**
(`.monospacedDigitSystemFont`) so numbers don't jitter as the caret moves or the file grows. The
editor text itself is **SF Mono** (user-overridable), owned by RenderKit's Theme — independent of the
UI font.

**Color.** Chrome uses **semantic system colors only** — `labelColor` / `secondaryLabelColor` for
Status Strip text, `separatorColor` for the hairlines, `controlAccentColor` for any interactive chip
state. Never a literal hex in chrome. The window sets **no** `appearance`, so it follows the system
light/dark automatically (UX-00 §2 "Automatic light/dark").

**Symbols.** SF Symbols, weight-matched to adjacent SF Pro text, in `labelColor`: `lock.fill`
(read-only) and `arrow.triangle.2.circlepath` (changed-on-disk) in the Inline Banner; the mode chip
uses `bolt.fill` (Fast) / `eye.slash` (Scan) per UX-00 §2 — its detail belongs to UX-08, here it is
just a tappable chip.

**Motion.** None of our own. Full-screen uses the system `toggleFullScreen:` animation; light/dark
crossfades via `NSAppearance`; the Inline Banner appears/dismisses with a standard
`NSAnimationContext` slide and honors **Reduce Motion** (appear instantly when set). Scrolling is
RenderKit's virtualized scroll at the display's native refresh.

**What we deliberately DON'T add.** No custom title-bar toolbar, no tab bar, no traffic-light
restyling, no custom scrollbars, no sidebar (the gutter is *not* a sidebar — it's a ruler), no
decorative chrome, no persistent panels. The window is mostly text on purpose. Anything that wants
the user's attention floats above as a transient surface; anything ambient lives in the two thin
shelves.

---

## 4. Layout

### Wireframe — full window

```
┌──────────────────────────────────────────────────────────────────────────┐
│ ○ ○ ○   report.log — ~/logs                                    [native    │ ← native title bar
│         (proxy icon + path on hover)                            title bar] │   (.titled, light/dark auto)
├──────────────────────────────────────────────────────────────────────────┤
│ ⟳  This file changed on disk.                      [Reload] [Keep Mine] ✕ │ ← Inline Banner slot
├────────┬─────────────────────────────────────────────────────────────┬───┤   (UX-00 §3; hidden by default)
│      1 │ import Foundation                                            │ ▲ │
│      2 │                                                              │ ║ │
│  ►   3 │ struct Document {            ← current-line band            │ ║ │ ← document content area
│      4 │     let url: URL                                            │ ║ │   (the hero: RenderKit text view)
│      5 │     var encoding: Encoding   |  ← caret                     │ ║ │
│  gutter│                          text view (SF Mono, theme bg)      │ ▼ │
│  rail  │                                                            ◄─────►│ ← vertical + (wrap-off) horizontal
│        │                                                             │   │   overlay scrollers
├────────┴─────────────────────────────────────────────────────────────┴───┤
│ Ln 3, Col 18    ·    UTF-8    ·    LF    ·    Swift    ·    [⚡ Fast]      │ ← bottom Status Strip
└──────────────────────────────────────────────────────────────────────────┘
   ^line:col       ^encoding   ^EOL    ^language        ^mode chip (UX-08)
   (mono digits)   (popover)   (popover)(popover)        (popover)
```

### Block-by-block placement

1. **Native title bar (top).** The standard macOS `.titled` title bar. **Leading:** traffic lights
   (close/minimize/zoom — system, never restyled) and the document **proxy icon** + title. **Title**
   shows the file name; the represented URL gives the native title-path popover and drag on
   Cmd-click. A modified document shows the standard close-button dot (`isDocumentEdited`). No custom
   toolbar items in this core.

2. **Inline Banner slot (below title bar, full width).** The shared **Inline Banner** (UX-00 §3).
   **Hidden by default** — it takes zero height when there's nothing to say. When present:
   leading SF Symbol, a one-line `secondaryLabelColor` message (left), and at most one–two trailing
   text-style buttons + an optional dismiss `✕` (trailing). It pushes the content area down; it never
   overlays text and never blocks input.

3. **Gutter rail (leading edge of the content area).** A narrow, left-pinned rail (RenderKit's
   `GutterView`, an `NSRulerView`). **Top-aligned, right-aligned numerals** in monospaced digits;
   width auto-grows with the document's digit count. A reserved **marker lane** sits to the left of
   the numbers (empty in this core — a documented seam). The rail scrolls vertically in lockstep with
   the text but never scrolls horizontally. The **current-line** number gets a subtle band.

4. **Document content area (center, dominant).** The RenderKit `DocumentRenderView` — the text view
   inside its `NSScrollView`. Theme background, SF Mono glyphs, blinking caret, selection band, and
   (optional) the full-width current-line band aligned to the gutter's. This region gets all
   remaining space; everything else is sized to leave it as large as possible.

5. **Scrollbars (trailing + bottom of the content area).** Native **overlay scrollers**
   (`NSScroller`, legacy style respected if the user set it). Vertical scroller always available;
   horizontal scroller appears only when **soft-wrap is off** and a line overflows. We do not draw or
   style these — they are the system's.

6. **Status Strip (bottom, full width).** The shared **Status Strip** (UX-00 §3). A slim bar on
   `controlBackgroundColor` above a `separatorColor` hairline. **Leading → trailing**, dot-separated:
   **Ln N, Col M** (monospaced digits) · **encoding** (e.g. UTF-8) · **EOL** (LF/CRLF/CR) ·
   **language** (e.g. Swift) · **mode chip** (`⚡ Fast` / `Scan`). Each metadata field is a click
   target opening a small **Popover** (encoding/EOL/language pickers, mode detail — those flows live
   in UX-03/UX-08; here the strip just *hosts* the targets). The strip is keyboard-focusable last in
   the window's key loop.

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module → intent) |
|---|---|---|
| **Title bar** | Shows file name + proxy icon; modified-dot when dirty; title-path popover on Cmd-click; drag proxy to move/copy file. Follows light/dark. | `AppShell.EditorWindowController` → set `window.title`, `window.representedURL`, `window.isDocumentEdited`; native `.titled` chrome with **no** `appearance` override so light/dark is automatic (PRP-08 Step 6). |
| **Inline Banner slot** | Hidden when empty (0 height). Shows read-only (`lock.fill`), changed-on-disk (`arrow.triangle.2.circlepath` + Reload/Keep), detected-encoding, or Fast-mode notice. Auto- or user-dismiss; never blocks input. | Visibility/content driven by `FileKit` events — read-only flag, external-change watch (kqueue/FSEvents, event-driven), encoding guess (PRP-04 §3); Fast/Scan tier from `ProfileKit`/RenderKit degradation (PRP-07/PRP-10). Banner *content authoring* is UX-07/UX-08; this surface only **reserves and lays out the slot**. |
| **Gutter rail** | Draws 1-based numbers for the **visible** logical-line range only; width grows as `lineCount` crosses powers of ten; current line banded; continuation rows blank under soft-wrap; marker lane reserved (empty). | `RenderKit.GutterView.drawHashMarksAndLabels(in:)` reading the shared `Viewport.visibleLineRange()` + `yPosition(ofLine:)`; line count + offsets from `BufferKit.LineIndex` (`lineCount`, `offset(ofLine:)`); current line from `lineIndex.line(atOffset: primaryCaret.offset)` (PRP-07 Steps 2–3, PRP-01). |
| **Document content area** | Renders only visible lines; smooth virtual scroll on huge files; caret/selection draw; current-line band; honors theme + light/dark live. (Typing/caret *mechanics* are UX-04.) | `RenderKit.DocumentRenderView` / `DocumentView` viewport draw + `ensureVisibleLinesLoaded()`; async line reads from `BufferKit.DocumentBuffer.lines(_:)`; theme colors from RenderKit Theme (PRP-02 Steps 4–6). |
| **Scrollbars** | Native overlay scrollers; vertical always; horizontal only when wrap-off + overflow; follow system scroller preference. | `RenderKit.RenderHost` `NSScrollView` — `hasVerticalScroller = true`, `hasHorizontalScroller = !softWrap` from `PresentationConfig.softWrap` (PRP-02 Step 6, PRP-07 Step 5). No custom drawing. |
| **Status Strip — line:column** | Live updates as caret/selection moves; monospaced digits so it doesn't jitter; shows selection length when a range is selected (e.g. "(42 selected)"). | Reads the primary caret's byte offset from `RenderKit` selection model → `BufferKit.DocumentBuffer.position(ofByteOffset:)` → `(line, columnByte)`; column rendered as a 1-based **grapheme** count for that line (PRP-01, PRP-02). Updates on the `selectionDidChange` delegate signal. |
| **Status Strip — encoding** | Shows detected/active encoding; click → encoding **Popover** to reopen-as. | `FileKit` open result exposes the chosen encoding; the reopen action is UX-03's flow calling `FileKit` reopen-with-encoding (PRP-04 §3). |
| **Status Strip — EOL** | Shows LF/CRLF/CR; click → **Popover** to convert document EOL. | `FileKit` line-ending detection + convert-to-style (PRP-04 §3). |
| **Status Strip — language** | Shows detected language (or "Plain Text"); click → language **Popover**. | Language id from the syntax layer's detection (PRP-05); display only here. |
| **Status Strip — mode chip** | Shows `⚡ Fast` / `Scan` / (normal = no chip or "Full"); click → **Popover** explaining why (UX-08). | Tier from `ProfileKit` capabilities / RenderKit auto-degradation (PRP-10 / PRP-07). Display + popover anchor only. |

---

## 6. Building the API (no code)

Everything below is a *description* an engineer can implement; **no code**. All main-thread work is
display-only; every read that could be large is `async` off the main thread (UX-00 §5 "Never a blank
freeze," PRP §7 P3/P4).

### 6.1 The Status Strip view-model (the new piece this surface introduces)

A small, observable **`StatusStripModel`** that the bottom strip renders from. It holds: `caretLine`,
`caretColumn`, `selectionLength` (0 when collapsed), `encodingName`, `eolStyle`, `languageName`,
`modeTier`, and `isReadOnly`. Owned by `AppShell.EditorWindowController` (per document) and bound to
RenderKit/FileKit:

- **Job:** be the single source of truth the Status Strip reads, so the strip view itself contains no
  logic — it just formats fields.
- **Inputs / how it's fed:**
  - *Caret & selection* — subscribe to RenderKit's `selectionDidChange` (PRP-02 delegate seam). On
    each change, take the **primary** caret's byte offset and, on a background task, ask
    `BufferKit.DocumentBuffer.position(ofByteOffset:)` for `(line, columnByte)`, then convert
    `columnByte` to a **1-based grapheme column** using the line's string (so "Col" matches one
    visible character = one step, consistent with UX-04). `selectionLength` is the grapheme count of
    the selected range (or byte-cheap line/char count, computed off-main for large selections).
  - *File metadata* — `encodingName`, `eolStyle`, `languageName`, `isReadOnly` are set once from the
    `FileKit` open result and updated when the user reopens-as / converts EOL, or when the syntax
    layer reports a language.
  - *Mode tier* — set from `ProfileKit`/RenderKit's degradation decision; updated if the file crosses
    the auto-degrade threshold while open.
- **Outputs:** published, formatted strings: `"Ln 3, Col 18"` (monospaced digits), `"UTF-8"`, `"LF"`,
  `"Swift"`, and a mode chip token. When a selection exists, line:column shows the active end and
  appends the selection length.
- **Threading:** offset→position conversion and grapheme counting run on a background `Task`; the
  model publishes results back on the main actor. The strip **never** blocks on a buffer read; until a
  value lands it shows the last value (no flicker, no spinner) — caret feels instant (P3).
- **Edge behavior:** empty document → `Ln 1, Col 1`; unknown encoding → "Unknown (shown as bytes)";
  binary/safe-readable file → encoding reads "Binary", mode chip shows the safe-view tier; no
  language detected → "Plain Text". Read-only flips `isReadOnly` true, which *also* triggers the
  Inline Banner (`lock.fill`).
- **Owner:** **PRP-08 (AppShell)** builds and owns `StatusStripModel` and the strip view; it consumes
  PRP-01 (positions), PRP-02 (selection signal), PRP-04 (file meta), PRP-05 (language), PRP-10 (tier).

### 6.2 How the window composes gutter + text + banner + strip

`AppShell.EditorWindowController` (PRP-08 Step 6) assembles the content view as a **vertical stack**
inside the native `.titled` window:

1. **Inline Banner slot** at the top — a zero-height container by default; when `FileKit`/tier events
   request a banner, it expands to one line and pushes the content down (no overlay). Hidden again on
   dismiss.
2. **Content row** in the middle — the `RenderKit.DocumentRenderView` (its `NSScrollView` already
   hosts the **gutter** as the scroll view's `verticalRulerView`, PRP-07 Step 2, and the native
   scrollers, PRP-02 Step 6). AppShell does **not** re-implement the gutter or scrollers — it hosts
   the RenderKit view whole.
3. **Status Strip** at the bottom — a slim bar bound to `StatusStripModel`.

The window sets **no** `appearance` (light/dark automatic), `isRestorable = true` with a stable
identifier and `setFrameAutosaveName` (restore last position/size), `representedURL` + `title` for the
native proxy/title, and updates `isDocumentEdited` from the EditKit dirty flag. Full-screen is the
system `toggleFullScreen:`; the stack simply re-lays-out to the larger frame — banner and strip keep
their heights, the content area absorbs the rest (the document stays the hero). Job: compose native
regions; never block the main thread; let RenderKit own the heavy viewport.

### 6.3 Light/dark + full-screen handling

- **Light/dark:** purely automatic. Chrome uses semantic system colors and the window leaves
  `appearance == nil`, so `NSAppearance` switching repaints chrome for free. The **only** colors that
  must switch deliberately are RenderKit's **Theme** (editor bg/syntax/caret/selection), which the
  Theme layer already keys to the effective appearance (UX-00 §2; PRP-05). On an appearance change the
  window does nothing special; RenderKit re-resolves theme colors and redraws the visible range.
- **Full-screen:** wired to the View menu's Enter/Exit Full Screen (`toggleFullScreen:`, PRP-08
  Step 5/Menu). On enter, the title bar auto-hides per system behavior; the vertical stack relayouts —
  the document content area grows, the Status Strip and (any) Inline Banner stay pinned to bottom/top.
  Nothing custom; we honor the system's full-screen presentation. Reduce Motion is respected because
  we use only system animations.
- **Window restoration / multi-window:** each window owns its own `StatusStripModel`; restoring a
  window (PRP-08 Step 7) rebuilds the stack and re-binds the model from the reopened `FileKit`
  document, so the strip is correct on relaunch.

---

## 7. Tests to validate

### UX acceptance (does it look/feel right — HIG, light/dark, full-screen, the document is the hero)

- **HIG window conformance.** The window has a real native `.titled` title bar with system traffic
  lights, proxy icon, title-path on Cmd-click, and modified-dot — indistinguishable from a stock Mac
  app window. No custom toolbar, no restyled chrome.
- **The document is the hero.** With a typical file open, the content area occupies the overwhelming
  majority of the window; gutter, banner (when shown), Status Strip, and scrollers are each as thin
  as their content requires. Nothing permanently steals space the user didn't ask for (banner is
  0-height when idle).
- **Automatic light/dark.** Toggle System Settings ▸ Appearance: title bar, gutter chrome, Status
  Strip, and separators flip instantly with no code path of ours; the editor area switches via the
  Theme. No hard-coded chrome color anywhere (audit: only Theme holds literals).
- **Full-screen.** Enter/Exit Full Screen: content area grows to fill, Status Strip stays pinned at
  bottom, banner (if any) at top, title bar auto-hides/returns; no layout jump, no orphaned chrome.
  Reduce Motion makes transitions instant.
- **Type & numerals.** Chrome text is SF Pro honoring Dynamic Type; gutter numerals and line:column
  use monospaced digits and do **not** shift horizontally as values change; editor text is SF Mono.
- **Keyboard & VoiceOver.** The whole window is operable keyboard-only; Status Strip fields are
  reachable in the key loop and expose VoiceOver labels (e.g. "Line 3, column 18", "Encoding: UTF-8,
  button"); the gutter and content area are properly labeled.

### Functional (does each block do the right thing against the API)

- **Status Strip stays in sync.** Move the caret (click, arrow, word/line jump) → "Ln/Col" updates to
  the correct **grapheme** column on each move, including around emoji/accents (one visible char = one
  column step). Select a range → selection length appears; collapse → it disappears.
- **Gutter ↔ text alignment.** Every visible line number sits exactly at its text row's y; scrolling
  to line 500,000 shows correctly aligned numbers; inserting a newline at the top shifts all following
  numbers by one (numbers derive from `LineIndex`, no stale cache). Current-line band tracks the
  primary caret across scroll and soft-wrap.
- **Metadata fields read real file meta.** Open a UTF-16/CRLF fixture → encoding shows "UTF-16", EOL
  shows "CRLF"; a Swift file → language "Swift"; a read-only file → `isReadOnly` true, Status Strip
  and Inline Banner both reflect it. Clicking encoding/EOL/language opens the correct Popover anchor.
- **Banner slot behavior.** With nothing to report the slot is 0-height and the content area is
  maximal; a simulated changed-on-disk event expands the banner with Reload/Keep buttons and pushes
  content down without overlaying text; dismiss restores full height.
- **Scrollers.** Vertical scroller present; horizontal scroller appears only with soft-wrap **off** on
  an overflowing line and disappears when wrap is turned on.

### Felt-performance (the relevant P-targets as the user experiences them)

- **P4 — scroll feel (primary).** Flick a 1,000,000-line file top→bottom: the gutter numbers and text
  track the scroller with sustained 60 fps (120 on ProMotion), **no blank frames**, no number
  jitter, and the thumb reaches the true last line. Cmd-Down jumps to the end with no layout jump
  (RenderKit virtual scroll + viewport-only gutter; PRP-02 §13, PRP-07 §6).
- **P3 — caret/typing feel via the strip.** While typing at 1 M lines, the Status Strip's line:column
  updates within a frame and never lags or blocks the keystroke (offset→position conversion is async;
  the strip shows last value until the new one lands — no spinner, no freeze).
- **Light footprint.** Idle window (no scrolling/typing) adds no polling: no repeating timers in the
  strip or banner; external-change awareness is event-driven (kqueue/FSEvents), consistent with P10's
  "good citizen" idle.
