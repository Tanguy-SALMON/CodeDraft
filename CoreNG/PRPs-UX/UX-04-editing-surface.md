# UX-04 — The Editing Surface (caret, selection, multi-cursor, live typing)

> Inherits everything in **UX-00** (principles, tokens, component vocabulary, template). This file
> describes *how editing feels and looks* in the text area. Window chrome — title bar, gutter
> width, status strip — is **UX-02**; this surface is the live, breathing content plane: the caret,
> the selection, the carets-plural, the highlight under the current line, the optional whitespace
> glyphs, and the felt instantness of typing, scrolling, and undo.

| Field | Value |
|---|---|
| **ID** | UX-04 |
| **Surface** | The editing surface — the text content plane inside the document window |
| **Appears when** | Any document is open and the text view is first responder (the default state of an open window) |
| **Binds to APIs** | **EditKit** (PRP-03: `EditSession`, `SelectionSet`, `UndoStack`, multi-cursor, grapheme), **RenderKit** (PRP-02: `DocumentView`, `CaretController`, `SelectionModel`, viewport scroll), **RenderKit/Presentation** (PRP-07: current-line band, invisibles, auto-indent / indent / outdent) |
| **Status** | Draft |

---

## 2. The feature

The person is **reading and changing text** — the single most-used moment in the app. Everything
else (open, find, save, palette) exists to deliver them to *this* plane and get out of the way.

What they are trying to do here:

- **Type and have it appear, now.** No lag, no catch-up, even at a million lines (P3).
- **Put the caret exactly where they mean** — between two glyphs, never inside an emoji or an
  accented character; one key-press = one visible character.
- **Edit in many places at once** — drop several insertion points, grab every occurrence of a
  word, or make a tall column of carets, and type once to change all of them.
- **Select with intent** — extend by character, word, line, paragraph; select all; and trust the
  selection to *stay put* while they scroll a huge file.
- **Move through the file fluidly** — flick, drag, jump to end, at a constant 60 fps (P4).
- **Undo a *thought*, not a *keystroke*** — one ⌘Z removes the whole word they just typed, the
  paste they just made, the indent they just applied — one logical action per step.
- **See structure when they ask** — the current line gently lit, whitespace made visible on
  request — and never when they don't.

**Apple-principles intent.** *Clarity:* the text is the hero; the caret and selection are the only
chrome on this plane, and they use system idioms (the standard insertion bar, the system selection
tint). *Deference:* the surface adds nothing decorative — no custom-styled cursors, no animated
flourishes; it behaves exactly as a Mac user's muscle memory expects. *Depth:* the only layering
here is subtle — the current-line band sits *behind* the glyphs, the selection tint sits *behind*
the glyphs, the caret sits *in front* — a quiet three-plane stack that reads instantly.

---

## 3. Design — Think Apple

This surface is where "native" is felt, not seen. The discipline is **restraint**: reproduce the
system text-editing experience so faithfully that the user can't tell our text view from
TextEdit's, then make it fast enough to never break that illusion.

**Responsiveness as a feeling, not a number.** P3 (< 8 ms/keystroke) and P4 (60 fps scroll) are
engineering targets; the *felt* version is "the screen is glued to my fingers." We protect that
feeling with three rules borrowed from the engine PRPs: (a) the keystroke path only mutates the
buffer (O(log n) splice) and pushes one undo command — it never re-highlights or re-wraps inline
(PRP-03 Step 8); (b) the caret blink and single-line edits invalidate **only their own rect**, not
the view (PRP-02 Steps 5, 9); (c) scrolling lays out **only the visible band** with an overdraw
pre-fetch so a flick never shows a blank gap (PRP-02 Step 6). The user never sees a beachball,
never a half-painted line, never a stutter on jump-to-end (UX-00 §5 "never a blank freeze").

**Caret precision.** The insertion bar is the standard 1 pt (2 px on Retina) system bar, in the
theme's caret color, blinking at the macOS default ~530 ms cadence and going **solid** for a beat
after any move (so the eye can find it). It always sits on a **grapheme boundary** — between an
emoji and the next character, never inside the four bytes of `😀`, never between a base letter and
its combining accent (PRP-02 Step 7, PRP-03 Step 2). Click hit-testing snaps to the nearest
boundary. This is the single most important "it feels right" detail on the surface.

**Multi-cursor visual language.** Many carets must read as *obviously plural and clearly primary*.
The convention (matching the platform's modern editors): **every** caret blinks in the caret color;
all carets blink **in phase** (one timer) so the group reads as one tool; the **primary** caret
(the last-added / the navigation anchor for ⌘D's "next occurrence") is the one the viewport keeps
in view. Added-occurrence and column selections show the same system selection tint as a normal
selection — there is no special "multi-cursor color," because to the user it's just "a selection
that happens to be in several places." **Esc collapses to one caret** — always, instantly — so the
user is never stuck in a multi-cursor state they can't escape (PRP-03 `clearSecondaryCarets`).

**Selection.** Uses `selectedTextBackgroundColor` semantics via the active Theme (UX-00 §2) so it
tracks light/dark and the user's accent. When the view is **not** first responder, the band dims
(reduced alpha) exactly as native controls do. Selection is stored as byte offsets, so it is
**pixel-independent**: scrolling a 1 M-line file never disturbs it; only its drawn rectangles
recompute (PRP-02 Step 11).

**Current-line highlight.** A *subtle* full-width band behind the line holding the primary caret,
plus the matching row lit in the gutter (PRP-07 Step 3). Subtle is the point — it orients without
shouting, and it disappears into the page when several carets exist (a band per caret would be
noise; we light only the primary line). Honors Increase Contrast.

**Invisibles.** Off by default. When on, spaces/tabs/newlines draw as dim glyphs (`·` `→` `¬`) in
`tertiaryLabelColor`, as a **pure overlay that changes no metric** (PRP-07 Step 4) — toggling never
nudges the caret or reflows a line.

**What we deliberately DON'T add:** no custom caret animation (no smooth "Cursor-style" glide), no
typewriter-scroll, no minimap, no breadcrumb, no per-caret labels or numbering, no colored
multi-cursor accents, no selection "handles" (this is a Mac, not iOS), no bounce on scroll beyond
the system's own elasticity, no haptics. Motion that exists is the system's; Reduce Motion is
honored by leaning on standard AppKit behavior (UX-00 §2).

---

## 4. Layout

The editing surface is the content rectangle of the document window, to the right of the gutter
(gutter geometry is UX-02/PRP-07; shown here only for alignment). ASCII is approximate — it fixes
*hierarchy and the visual language of caret/selection/invisibles*, not pixels.

### 4.1 The plane at rest — single caret + current-line band

```
┌─────┬──────────────────────────────────────────────────────────┐
│ 11  │ struct Editor {                                           │
│ 12  │     let buffer: DocumentBuffer                            │
│▓13▓▓│▓▓▓▓var caret = 0█  ← single caret (blink), current-line band ▓│   ← band behind glyphs
│ 14  │     func insert(_ s: String) { … }                       │
│ 15  │ }                                                         │
│  ↑  └──────────────────────────────────────────────────────────┘
│  └ gutter (UX-02): current line number lit to match the band
└─────
   █ = the insertion bar (1pt, theme caret color, blinks ~530ms, solid for a beat after a move)
   ▓ = current-line band (subtle, full content width, behind text; mirrored in the gutter)
```

### 4.2 Multiple carets — several insertion points typing at once

```
│ 20  │     let a█= 1                  three carets (all blink in phase)
│ 21  │     let b█= 2                  ↑ added with ⌥-click or ⌃⇧↓ (add caret below)
│ 22  │     let c█= 3                  primary = the last one (kept in view)
```
Typing ` ` here inserts a space at all three carets simultaneously; one ⌘Z removes all three.

### 4.3 Add-next-occurrence (⌘D) — same word selected in several places

```
│ 30  │     ⟦total⟧ = a + b           ⟦…⟧ = system selection tint
│ 31  │     print(⟦total⟧)            ⌘D from the first match added the second
│ 32  │     return ⟦total⟧            ⌘D again added the third (primary = newest)
```
Type to replace every selected `total` at once; ⌘D again grabs the next; ⌘⇧D skips one; Esc → one caret.

### 4.4 Column / block selection — a vertical ribbon across lines

```
│ 40  │     red  ⟦   ⟧= 0xFF0000      ⌥-drag (or ⌥⇧-arrows) makes a column selection:
│ 41  │     green⟦   ⟧= 0x00FF00      one zero/var-width selection per line at the same columns
│ 42  │     blue ⟦   ⟧= 0x0000FF      short lines clamp to their end (no phantom text added)
```

### 4.5 Invisibles ON — whitespace made visible (overlay, no metric change)

```
│ 50  │ ·func·indent()·{¬             · = space   → = tab   ¬ = newline (LF)
│ 51  │ →→return·level¬               drawn dim (tertiaryLabelColor); layout is identical to OFF
│ 52  │ }¬
```

### 4.6 Block-by-block

| Region | Where | What it is |
|---|---|---|
| **Text content plane** | Fills the window content area right of the gutter; flipped (origin top-left) | The scrollable document body. Only the visible line band + overdraw is laid out and drawn (PRP-02). |
| **Insertion bar (caret)** | At the primary caret's grapheme boundary | Standard 1pt/2px system bar, theme caret color, ~530 ms blink, solid-on-move. Drawn *in front* of glyphs. |
| **Secondary carets** | At each additional insertion point | Identical bar, blinking **in phase** with the primary; no distinct color. |
| **Selection band** | Behind glyphs, spanning each selected range per visible line | System selection tint via Theme; full-width to line end on interior lines; dims when not first responder. Survives scroll. |
| **Current-line band** | Behind glyphs, full content width, on the primary caret's logical line | Subtle highlight; mirrored as a lit row in the gutter (PRP-07). Hidden / single only when multi-cursor. |
| **Invisibles overlay** | At each whitespace glyph's x, on visible lines | `·` `→` `¬` in `tertiaryLabelColor`, additive paint only; toggled by View ▸ Show Invisibles. |
| **Vertical scroller** | Trailing edge (system) | Standard `NSScrollView` scroller; thumb size reflects the virtualized full height (PRP-02 §4.2). |
| **Horizontal scroller** | Bottom edge (system), only when soft-wrap is OFF | Appears for long lines when wrap is off (PRP-07 Step 5); the gutter does not scroll with it. |

---

## 5. Blocks — behavior & API binding

Each interaction → the gesture/shortcut the user performs → the API that serves it.

| Interaction | Gesture / shortcut | API it calls (module · intent) |
|---|---|---|
| **Type a character / run** | Any printable key | RenderKit `DocumentView.insertText` forwards to → EditKit `EditSession.insertText(_:)` — one splice per caret, coalesced into the live "Typing" undo run (PRP-03 Step 6). |
| **Delete back / forward** | Delete / Fn-Delete | EditKit `EditSession.deleteBackward()` / `deleteForward()` — removes one **grapheme cluster** per caret (PRP-03 Step 2/6); empty selection coalesces as "Deleting", a selection delete is its own step. |
| **Replace selection by typing** | Type with a non-empty selection | EditKit `insertText` with non-empty `Selection.range` → discrete (non-coalescing) replace (PRP-03 Step 6). |
| **Move caret (char/word/line/doc)** | ← → ↑ ↓ · ⌥← ⌥→ · ⌘← ⌘→ · ⌘↑ ⌘↓ | RenderKit `CaretController` move ops (grapheme/word/line/doc), goal-column preserved on ↑↓ (PRP-02 Step 8). |
| **Click to position** | Single click | RenderKit `CaretController.byteOffset(forPoint:)`, snaps to grapheme boundary; `SelectionModel.collapse(to:)` (PRP-02 Step 10). |
| **Select word / line** | Double-click / triple-click | RenderKit `SelectionModel.selectWord(at:)` / `selectLine(at:)` (PRP-02 Step 10/11). |
| **Drag-select (+auto-scroll)** | Click-drag, past the edge | RenderKit `SelectionModel.extend(to:)` + auto-scroll timer (PRP-02 Step 10). |
| **Extend by char/word/line/para** | ⇧→ · ⇧⌥→ · ⇧⌘→ · ⇧↓ etc. | RenderKit `SelectionModel.extendBy…(dir:)` (PRP-02 Step 11). |
| **Select all** | ⌘A | RenderKit `selectAll` → `anchor=0, head=byteLength` (PRP-02 Step 11). |
| **Add caret above / below** | ⌃⇧↑ / ⌃⇧↓ (and ⌥-click) | EditKit `EditSession.addCaretAbove()` / `addCaretBelow()` — same visual column on the adjacent line, clamped (PRP-03 Step 7). |
| **Add next occurrence** | ⌘D | EditKit `EditSession.addNextOccurrence()` — find next literal match of the primary selection, add it, primary follows (PRP-03 Step 7). |
| **Column / block selection** | ⌥-drag, or ⌥⇧-arrows | EditKit `EditSession.selectColumn(fromLine:toLine:fromColumn:toColumn:)` — one selection per line at the column range, grapheme columns (PRP-03 Step 7). |
| **Collapse to one caret** | Esc | EditKit `EditSession` → `clearSecondaryCarets()` (PRP-03 Step 7). |
| **Scroll** | Trackpad flick / scroller drag / ⌘↓ jump-to-end | RenderKit viewport: `ensureVisibleLinesLoaded()` + `prepareContent(in:)` overdraw pre-fetch (PRP-02 Steps 4, 6). |
| **Undo / redo (one logical step)** | ⌘Z / ⌘⇧Z | EditKit `EditSession.undoLast()` / `redoLast()` over `UndoStack` with the coalescing predicate (PRP-03 Step 5). |
| **Auto-indent on Return** | ↩ | RenderKit/Presentation `Indenter.autoIndentNewline` → EditKit insert of `"\n"+leadingWS`, one coalesced unit (PRP-07 Step 7). |
| **Indent / outdent selection** | ⇥ / ⇧⇥ | `Indenter.indent` / `outdent` → EditKit transaction, selection preserved; single-line/empty ⇥ inserts one unit at caret (PRP-07 Step 7). |
| **Toggle invisibles** | View ▸ Show Invisibles | RenderKit/Presentation `PresentationConfig.showInvisibles.toggle()` → repaint only (PRP-07 Step 4). |
| **Current-line highlight** | (automatic, follows primary caret) | RenderKit/Presentation current-line band keyed on `lineIndex.line(atOffset: primaryCaret)` (PRP-07 Step 3). |

---

## 6. Building the API (no code)

Plain-language build notes for what this surface needs. *No code.* Threading rule throughout: the
keystroke and the per-frame paint **must not block the main thread**; heavy follow-up is deferred.

**Routing an edit to the buffer in < 8 ms (P3) — owner: EditKit (PRP-03).**
AppKit hands keystrokes to RenderKit's `DocumentView` (its `NSTextInputClient`/responder methods).
RenderKit does **not** mutate — it forwards the intent (`insertText`, `deleteBackward`, …) to the
per-document `EditSession`. `EditSession` does only three cheap things synchronously on the main
actor: build one `EditCommand` (splice) per caret, apply each splice to the `DocumentBuffer` (an
actor; each splice is O(log n) on a piece table + line index), and push one `CompoundCommand` onto
the in-memory undo stack. It then recomputes caret offsets by the cumulative byte delta and fires a
single `onApplied` notification. The keystroke path **awaits nothing heavy** — no highlight, no
reflow, no full-buffer scan — which is what keeps it sub-frame at a million lines. *Inputs:* the
string to insert or a delete direction, plus the current `SelectionSet`. *Outputs:* a mutated
buffer, an advanced `SelectionSet`, one undo entry, one change event. *Edge behavior:* delete-back
at offset 0 and delete-forward at EOF are no-ops, not errors.

**Applying an edit at *all* carets — owner: EditKit (PRP-03).**
For N insertion points, build one splice per point, then apply them **right-to-left** (highest
offset first) so earlier edits don't shift later offsets, and recompute each remaining selection by
the cumulative delta of splices before it. N is small (tens), so total cost is O(N log n) — still
sub-frame. The model (`SelectionSet`) is kept **sorted, non-overlapping, deduped**, so two carets
that collide after an edit merge into one (the user never ends up with a hidden duplicate). *Edge:*
a column selection over short lines clamps each to its line end — it never inserts phantom padding.

**Caret precision around emoji/accents — owner: RenderKit + EditKit grapheme helpers.**
Carets are stored as **byte offsets**; movement and hit-testing convert to **grapheme clusters** by
decoding a small bounded window around the offset (never the whole buffer) and stepping by
`Character`. Click hit-testing returns the nearest boundary x→offset; arrow steps land on the next/
previous cluster boundary. This is the same primitive multi-cursor column math and delete use, so
"one visible character" is consistent everywhere. *Threading:* window reads are `async` off the
buffer actor but bounded and tiny; never read in `draw(_:)`.

**Undo coalescing the user feels — owner: EditKit `UndoStack` (PRP-03 Step 5).**
The rule the user perceives: *one continuous action = one ⌘Z.* Concretely, a new "Typing" (or
"Deleting") command merges into the top of the stack only when **all** hold: same kind; within a
~600 ms pause window; the same caret count; and each new splice is *contiguous* with the previous
(caret kept moving the same way). A typed `\n` **seals** the run so the next line is a fresh step
(matches editor muscle memory). Anything discrete — paste, replace-a-selection-by-typing,
find-replace-all, indent/outdent, reflow — pushes as **one non-coalescing** step (the
`applyCompound` seam lets a many-splice operation be a single undo entry). Redo restores
byte-identically because each command stores both removed and inserted bytes. *The felt result:*
⌘Z removes the word you just typed (not one letter), the paste you just made, the indent you just
applied — each in one stroke; ⌘⇧Z brings it back exactly.

**Smooth scrolling with no blank frames (P4) — owner: RenderKit viewport (PRP-02 Steps 4, 6).**
The document view is **virtualized**: its layer height is capped and the scroller remapped, so a
1 M-line file never builds a giant layer. On every scroll the view computes the visible line range
and `async`-fetches only that band (cancelling any in-flight fetch), while `prepareContent(in:)`
pre-fetches an overdraw band one screen beyond the edges so a flick has lines ready before they
appear. A not-yet-loaded line draws at correct height (blank-but-sized) and fills in when its fetch
lands — so there is no layout jump and no white gap, including on ⌘↓ jump-to-end. *Threading:*
fetches are `async`; `draw(_:)` only paints what is already cached.

**Deferred highlight after a typing pause — owner: EditKit `EditDebouncer` → HighlightKit/PRP-07.**
The keystroke path explicitly does **not** recolor or re-wrap. `EditSession.onApplied` feeds an
`EditDebouncer` that coalesces rapid edits and, after a short idle gap (~30 ms), invokes the heavy
follow-up (incremental re-highlight of the changed range, reflow/wrap recompute) over the **union of
changed ranges**. The user perceives instant black-on-background typing, with color/structure
catching up a frame or two later during a micro-pause — never blocking the next keystroke. The
current-line band and gutter row repaint on caret-move (cheap, visible-only).

**Selection that survives scrolling — owner: RenderKit `SelectionModel` (PRP-02 Step 11).**
Selection is byte offsets, independent of pixels; scrolling recomputes only its drawn rectangles
from current viewport geometry, never the logical range. Extend-by-granularity reuses the same
grapheme/word/line primitives as caret movement so behavior is identical to navigation.

---

## 7. Tests to validate

### UX acceptance (does it look and feel right — HIG, keyboard-only, light/dark, VoiceOver)
- **Typing feels instant.** Hold a key on `million.txt`: glyphs keep up with the keyboard with no
  perceptible lag and no beachball; the caret never falls behind the text.
- **Caret lands right around emoji/accents.** Click between `😀` and the next character — the bar
  sits exactly on the boundary; one → steps the whole emoji; one ⌫ removes the whole cluster; same
  for a base+combining-accent pair. Verified on a `"a😀é\u{0301}b"` fixture.
- **Multi-cursor is obvious.** ⌥-click three lines (or ⌃⇧↓): three bars blink **in phase**; typing
  changes all three; ⌘D visibly adds the next occurrence with the system selection tint; **Esc
  always collapses to one caret.** No second "cursor color," no per-caret labels.
- **Restraint holds.** No custom caret animation, no minimap, no flourish; selection tint and
  insertion bar are indistinguishable from a native text view in both light and dark and with the
  user's accent color; current-line band is subtle and honors Increase Contrast.
- **Keyboard-only & VoiceOver.** Every interaction above is reachable by its standard shortcut with
  no mouse; VoiceOver announces caret line/column and the selected text.

### Functional (does each operation do the right thing against the API)
- **Each op correct.** insert / delete-grapheme / replace-by-typing / select-all / extend-by
  {char,word,line,paragraph} / add-caret-{above,below} / add-next-occurrence / column-selection /
  auto-indent / indent / outdent each produce the exact expected buffer + selection (the PRP-03 and
  PRP-07 unit suites: `EditSessionTests`, `MultiCursorTests`, `SelectionTests`, `IndenterTests`).
- **Multi-cursor edits apply at all points.** Two carets typing `"x"` → both positions get `"x"`,
  both advance, **one** undo removes both. Column selection over four lines typed once → all four
  edited at the column range; short lines clamped, no phantom text.
- **Undo = one logical step.** Typing `"hello"` then ⌘Z removes all five letters in one step; a
  ~700 ms pause splits it into two; a typed `\n` seals the run; a paste between typed runs is its own
  step; indent/outdent and find-replace-all each undo as a single step; ⌘⇧Z restores byte-identically
  (`UndoStackTests`, `ApplyTests`).
- **Selection survives scrolling.** Select a range, scroll far, scroll back — the logical range is
  byte-identical and re-renders at the new on-screen position (`SelectionTests`).
- **Invisibles change no metric.** Toggling invisibles leaves every caret x and every line's
  wrapping identical to OFF (`PRP-07` overlay assertion).

### Felt-performance (the P-targets as the user experiences them)
- **P3 — typing latency.** At 1,000,000 lines, mean keystroke < 8 ms and no single keystroke > 16 ms
  (one frame); the heavy follow-up is a no-op in this measurement so only the edit path is timed
  (`PerfTypingTests`). *Felt:* the screen is glued to the fingers.
- **P4 — scroll.** Flick `million.txt` top→bottom: p99 frame interval ≤ 16.67 ms (≤ 8.33 ms on
  ProMotion), **no blank frames**, jump-to-end shows the final lines with no layout jump
  (`ScrollPerfTests`). *Felt:* the file slides like paper.
- **Deferred highlight.** 100 rapid inserts trigger the heavy follow-up only once (coalesced) and no
  `insertText` awaits it (`DebounceTests`). *Felt:* typing is never blocked by coloring.
