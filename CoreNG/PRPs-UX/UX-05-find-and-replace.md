# UX-05 — Find & Replace bar

> Inherits everything in [`UX-00-design-system.md`](./UX-00-design-system.md): the three Apple
> principles, the look-&-feel tokens, the shared component vocabulary, and the §4 template. This
> file follows that template exactly.

---

## 1. Header

| Field | Value |
|---|---|
| **ID** | UX-05 |
| **Surface** | Find & Replace bar — a Safari/Xcode-style find bar that slides in at the top of the document content area |
| **Appears when** | `Cmd-F` (find), `Cmd-Option-F` (find & replace, reveals the Replace row), `Cmd-E` (use selection for find), `Cmd-G` / `Cmd-Shift-G` (next/previous — work even when the bar is hidden once a search exists). Dismissed with `Esc` or the **Done** button. |
| **Binds to APIs** | `SearchKit` (PRP-06: `SearchSession`, `SearchEngine`, `SearchQuery`/`SearchOptions`, `MatchCursor`, `Replacer`, streaming `AsyncStream`) · `EditKit` (PRP-03: `EditSession.applyCompound` / `applyBatch` for replace-as-one-undo, `setSelections` for jump-and-select) · RenderKit (PRP-02 seam: match highlight overlays in the document) |
| **Status** | Draft |

---

## 2. The feature

The user wants to **find text in the open document and optionally replace it** — fast, with honest
feedback, and without ever losing their place or freezing the window on a huge file.

What they are trying to do, in order of frequency:

1. **Locate** every occurrence of a term and step through them (`Cmd-F`, type, `Cmd-G`/`Cmd-Shift-G`),
   each jump scrolling to and **selecting** the match so they can act on it.
2. **Understand the spread** at a glance — "is this term everywhere or nowhere?" — via a live
   **"3 of 128"** count that fills in as the scan streams.
3. **Refine** the match: literal vs regular expression, case-sensitive, whole-word, wrap-around, and
   scope-to-selection.
4. **Replace** one match or all of them — with regex capture-group substitution — and trust that
   replace-all is a **single undo** and that they were shown **how many** changes before committing.

Apple-principles intent:

- **Clarity** — the count is the hero of the bar; it is live feedback, not chrome. The document text
  stays the focus; the bar is a thin strip that recedes.
- **Deference** — this is the *native* find-bar idiom (Safari/Xcode/TextEdit). We invent nothing: a
  system search field, a system slide-in, system toggles, system focus rings. A user should not be
  able to tell it from Apple's own find bar.
- **Depth** — the bar floats just above the document plane with a system material and slides down from
  under the title bar; matches highlight *in* the document below it, the current one emphasized, so the
  two planes (control / content) read as layered, not merged.

---

## 3. Design — Think Apple

**The idiom.** macOS users already know this surface. `Cmd-F` in Safari, Xcode, Pages, and TextEdit
all produce the same thing: a slim find bar that slides in at the **top of the content area** (below
the toolbar/title bar, never a floating modal), pushing the document down a few points rather than
covering it. We reproduce that idiom exactly. The Replace row is the standard second line revealed by
`Cmd-Option-F` or by toggling the disclosure — again the Xcode/TextEdit pattern.

**Why a bar, not a panel or a palette.** Find is *contextual to this document* and the user must keep
seeing the text while they search. A floating panel (that's the command palette, UX-06) would cover
content and break the connection between the query and the highlighted matches. A docked, dismissible
strip keeps the document the hero (UX-00 §1, §5 "the document is the hero").

**Material & type.** The bar uses a system bar material so the document tints faintly through it
(`NSVisualEffectView`, find-bar context — the same material AppKit's `NSTextFinder` bar uses); we do
**not** paint a flat opaque rectangle (UX-00 §2 Materials). The search/replace fields are standard
`NSSearchField`/`NSTextField`. All labels are **SF Pro** in `labelColor`/`secondaryLabelColor`. The
**match-count label uses monospaced digits** (`.monospacedDigitSystemFont`, UX-00 §2 Typography) so
"3 of 128" → "3 of 1,284" doesn't jitter horizontally as the stream grows.

**Symbols.** SF Symbols, weight-matched to adjacent text, in `labelColor` (UX-00 §2 Iconography):
`magnifyingglass` (search field leading), `chevron.up` / `chevron.down` (previous/next),
`textformat` cluster for the option toggles, `arrow.triangle.2.circlepath` for wrap-around,
`chevron.right.2` (or a disclosure triangle) to reveal/hide the Replace row.

**Motion.** The bar **slides** in/out like Safari's find bar — a short, standard
`NSAnimationContext` translate+fade, no bounce, no bespoke easing (UX-00 §2 Motion). Revealing the
Replace row animates the bar's height by one row with the same curve. **Reduce Motion**
(`accessibilityDisplayShouldReduceMotion`) replaces the slide with a cross-fade / instant show.

**Restraint — what we deliberately DON'T add:**

- No custom-styled buttons, gradients, drop shadows, or accent-colored chrome. System controls only.
- No modal blocking. The bar never traps the user; the document stays editable and `Esc` always exits.
- No second window, no separate "results list" panel — navigation *is* the in-document selection
  (UX-00 §5 keyboard-first). The count carries the "how many" so no list is needed.
- No spinner/beachball while a 1 GB scan runs. The count itself is the progress indicator: it ticks
  upward live and the document highlights stream in (UX-00 §5 "never a blank freeze"). At most a
  subtle indeterminate hairline if the field is empty of results but still scanning.
- No always-visible replace fields when the user only asked to find — the Replace row stays collapsed
  until requested, so the bar stays one line tall and steals minimal vertical space.

---

## 4. Layout

### Wireframe — collapsed (find only, after `Cmd-F`)

```
┌──────────────────────────────────────── document title bar ─────────────────────────────────────┐
├──────────────────────────────────────────────────────────────────────────────────────────────────┤
│  ⌄  🔍 [ buffer________________________ ]   [Aa] [“w”] [.*]  3 of 128   ⌃ ⌄    [ Done ] │  ← find bar
├──────────────────────────────────────────────────────────────────────────────────────────────────┤
│   1 │ let buffer = DocumentBuffer()                                                                 │
│   2 │ // scan the ⟦buffer⟧ in chunks            ← current match: emphasized highlight               │
│   3 │ for window in planner.windows { scan(▒buffer▒) }   ← other matches: dim highlight             │
│   …                                                                                                 │
└──────────────────────────────────────────────────────────────────────────────────────────────────┘
```

### Wireframe — expanded (find + replace, after `Cmd-Option-F` or toggling the ⌄ disclosure)

```
├──────────────────────────────────────────────────────────────────────────────────────────────────┤
│  ⌄  🔍 [ buffer________________________ ]   [Aa] [“w”] [.*]  3 of 128   ⌃ ⌄    [ Done ] │  ← Find row
│  ↳    ↻ [ store_____________________ ]            [ Replace ]  [ Replace All ]  [ ⤓ In Selection ] │  ← Replace row
├──────────────────────────────────────────────────────────────────────────────────────────────────┤
│   1 │ let store = DocumentBuffer()                  ← preview of what Replace All will do (count)   │
└──────────────────────────────────────────────────────────────────────────────────────────────────┘
```

> ASCII is approximate (UX-00 §4): it fixes *placement and hierarchy*, not pixels. Heights come from
> native find-bar metrics; the bar is exactly one control-row tall collapsed, two rows expanded.

### Block-by-block

**Find row (always present when the bar is open):**

1. **Disclosure toggle `⌄` (far leading).** A small disclosure chevron/triangle that reveals or hides
   the Replace row. Reflects current state (collapsed/expanded). `Cmd-Option-F` toggles the same state.
2. **Search field (leading, takes the flexible width).** An `NSSearchField` with a leading
   `magnifyingglass` and a trailing clear (✕) button. Holds the query. Placeholder: "Find". This is
   the first responder when the bar opens; existing text is pre-selected so the user can type over it.
3. **Option toggles (after the field, trailing-grouped):** three momentary/segmented push-toggles —
   - **`Aa` — Case sensitive.** On = case-sensitive (`SearchOptions.caseSensitive = true`).
   - **`"w"` — Whole word.** On = whole-word boundaries (`SearchOptions.wholeWord = true`).
   - **`.*` — Regular expression.** On = regex mode (`SearchOptions.isRegex = true`); off = literal.
   A fourth control, **`↻` wrap-around**, lives in the field's overflow/options menu (the `magnifyingglass`
   menu) along with "Insert pattern…" regex tokens; wrap defaults **on**. Each toggle shows a system
   focus ring and an on/off (accented) state; all are reachable by `Tab`.
4. **Match-count label (`3 of 128`).** Monospaced-digit `secondaryLabelColor` text giving
   **current position of total**. Updates **live** as matches stream. Special states: blank field →
   no label; query with zero matches → "No results" (and the field shows the standard not-found tint);
   still scanning → the total keeps climbing (e.g. "3 of 1,284…" with a trailing ellipsis until the
   scan finishes).
5. **Previous / Next chevrons (`⌃` / `⌄`).** Two stepper buttons (`chevron.up` / `chevron.down`).
   Next jumps to and **selects** the following match (wrapping if enabled); Previous the preceding.
   Bound to `Cmd-Shift-G` / `Cmd-G`. Disabled (greyed) when there are zero matches.
6. **Done (far trailing).** A text-style button that dismisses the bar (same as `Esc`). The last query
   and its matches are remembered so `Cmd-G` keeps working with the bar closed.

**Replace row (revealed on demand):**

7. **Indent marker `↳` + Replace field.** An `NSTextField` aligned under the search field, leading
   `arrow.triangle.2.circlepath`-style mode hint, placeholder "Replace". Holds the replacement
   template (supports `$1`/`\1` capture-group refs and `\n`/`\t` escapes when regex mode is on).
8. **Replace button.** Replaces the **current** match and advances to the next. One undo step.
9. **Replace All button.** Replaces **every** match in scope as **one** undo step; first shows a
   preview/count (see §5 / §6). Label may carry the count: "Replace All (128)".
10. **In Selection toggle (`⤓`).** Scopes find & replace to the **current document selection**
    (`SearchOptions.scope = selectionRange`). On = the count, navigation, and replace-all all stay
    inside the selection; wrap wraps within it. Auto-suggested-on when the bar is opened with a
    multi-line selection active (the native behavior).

---

## 5. Blocks — behavior & API binding

| Block | State / interaction | API it calls (module · intent from `../PRPs/`) |
|---|---|---|
| **Search field** (2) | User types / edits the query (debounced ~a few ms) | Build `SearchQuery(pattern, options)` and call `SearchSession.find(query, caret:)` (PRP-06 Step 9) → returns `AsyncStream<SearchUpdate>`; engine picks **literal fast path** or **regex path** automatically via `SearchQuery.usesLiteralPath` (PRP-06 §4.3). Each keystroke **cancels** the prior scan and starts a new one cheaply (`SearchEngine.start` cancels the in-flight `Task`, PRP-06 Step 5). |
| **Search field — clear (✕)** | Empties query | Cancel the engine; clear the cursor; remove all document highlights. |
| **`Aa` / `"w"` / `.*` toggles** (3) | Toggle on/off | Mutate `SearchOptions` (`caseSensitive` / `wholeWord` / `isRegex`); re-issue `find(...)` with the new query. `.*` on routes to the regex path (capture groups become available); off → literal. |
| **Wrap-around (in options menu)** | Toggle (default on) | Set `SearchOptions.wrapAround`; consumed by `MatchCursor.next/previous(wrap:)` (PRP-06 Step 4) — affects navigation only, not the scan. |
| **Match-count label** (4) | Live "N of M", "No results", scanning ellipsis | Consume the `AsyncStream<SearchUpdate>` from `find(...)`; each `SearchUpdate{count,current}` updates the label (PRP-06 Step 9). `count` grows as matches stream → label ticks live; `MatchProvider.matchCount` / scan-finished signal removes the ellipsis (PRP-06 Step 2, Step 12 metrics). |
| **Next / Previous chevrons** (5) + `Cmd-G`/`Cmd-Shift-G` | Jump to & select a match | `SearchSession.next()` / `previous()` → returns a `Selection{range}` (byte range). UI scrolls it into view and installs it as the document selection via `EditSession.setSelections(_, userInitiated:)` (PRP-03 Step 6) — this is "jumps and selects". Works before the scan finishes because the cursor navigates the matches **found so far** (PRP-06 §4.5). |
| **In Selection toggle** (10) | Scope to current selection | Set `SearchOptions.scope = currentSelectionByteRange`; the scan clamps to that range and wrap wraps within it (PRP-06 §4.6, Step 9). |
| **Replace field** (7) | Edit replacement template | Held as the `template` string; passed to `Replacer.expand(...)` at replace time (PRP-06 Step 10). Regex `$1`/`\1`/`$$`/`\n` honored only when `.*` is on; literal mode is verbatim except escapes. |
| **Replace button** (8) | Replace current, advance | `SearchSession.replaceOne(at: currentMatch, template:)` → one `EditSession.applyBatch([edit], label:"Replace")` = **one undo step** (PRP-06 Step 11; PRP-03 §4.2). Then `next()` to advance. The replaced edit invalidates stale offsets; session re-syncs (PRP-06 Step 12). |
| **Replace All button** (9) | Preview count, then apply as one undo | First `SearchSession.previewReplaceAll(query, template:)` → `ReplacePreview{count, edits, sample}` **without mutating** (PRP-06 Step 11). UI shows "Replace N occurrences?" with a few samples; on confirm `applyReplaceAll(preview)` → single `EditSession.applyBatch(edits, label:"Replace All")` (PRP-03 §4.2, PRP-06 Step 11). One `undo()` restores everything (P8). |
| **Document match highlights** | Dim for all, emphasized for current | RenderKit overlay seam (PRP-02): SearchKit is the `MatchProvider`; the renderer reads `stream()` to draw a dim highlight per match (theme selection-like color) and an **emphasized** highlight (stronger accent, the current selection) for the cursor's current match. Highlights stream in with the scan. |
| **Disclosure `⌄` / Replace row reveal** (1) | Show/hide Replace row | Pure UI state + bar height animation; no engine call. `Cmd-Option-F` opens the bar already expanded and focuses the search field. |
| **Done / `Esc`** (6) | Dismiss bar | Slide out; **keep** the last `SearchSession` + cursor so `Cmd-G` still navigates with the bar closed. A subsequent edit unrelated to replace cancels/clears the session (PRP-06 Step 12). |

---

## 6. Building the API (no code)

These are the contracts the bar depends on. They are owned by **PRP-06 (SearchKit)** and
**PRP-03 (EditKit)**; this section restates them as the UX needs them, with the non-negotiable
threading and timing. *No code.*

1. **Streaming find — `SearchSession.find(query, caret)` → live updates.** *Owner: PRP-06.*
   - **Job:** start (or restart, cancelling any prior) a background scan for `query`, seed the match
     cursor at `caret` so the first Next goes forward from where the user is, and emit a stream of
     `{count, current}` updates as matches are found in document order.
   - **Inputs:** the pattern string; the options (case, whole-word, regex, wrap, optional selection
     scope); the current caret byte offset.
   - **Outputs:** an async stream of `SearchUpdate`; matches are byte ranges (the UI maps bytes →
     grapheme selection at the boundary).
   - **First-results contract (P7):** for a common term in a 1 GB file, the **first** match must reach
     the UI in **< 200 ms**, the full scan finish in **< 2 s**, and matches must arrive **incrementally**
     so the count climbs and Next/Previous work *before* the scan completes. The literal fast path
     (no decode, `memmem`/Boyer–Moore over mmap chunks) is what hits this; the regex path is used only
     when needed.
   - **Edge behavior:** empty pattern → no scan, no highlights, blank count. Invalid regex → no crash;
     the field shows an error tint and a tooltip ("Invalid pattern"), no scan runs. Zero matches →
     "No results". A new keystroke supersedes the old scan cheaply (cancellation each window).
   - **Threading:** the scan runs inside the `SearchEngine` actor / a background `Task`, **never on the
     main thread**; only the small `SearchUpdate` deliveries and selection installs touch main.

2. **Options → search behavior.** *Owner: PRP-06.* Each toggle maps to one `SearchOptions` field and
   re-issues the query. `usesLiteralPath` decides the engine path automatically; the UI never picks the
   engine. Wrap-around affects only `MatchCursor` navigation, not the scan, so toggling it is instant
   and needs no rescan.

3. **Match → selection mapping (jump-and-select).** *Owner: PRP-06 cursor + PRP-03 selection.*
   `next()`/`previous()` return the current match's byte range honoring wrap; the UI scrolls it into
   view and installs it through `EditSession.setSelections(_, userInitiated: true)` so it behaves like a
   real selection (and, importantly, breaks edit-coalescing — a find jump is not a typed run). Byte→
   grapheme conversion happens at this boundary; multi-byte matches select exactly the right glyphs.

4. **Replace-all as one undo, with a preview count.** *Owner: PRP-06 + PRP-03.*
   - **Preview first:** `previewReplaceAll(query, template)` runs the scan to completion (or reuses the
     finished set), builds the full `[Edit]` list and a `count` plus a few **sample** before/after
     strings, and returns them **without touching the buffer**. The UI shows "Replace N occurrences?"
     so the user commits with knowledge of the blast radius.
   - **Apply atomically:** `applyReplaceAll(preview)` sorts edits descending by start (so earlier edits
     don't shift later offsets), verifies non-overlap, and pushes them as **one** `applyBatch(_, label:)`
     — a single coalesced undo command. One `undo()` restores the original bytes exactly.
   - **Capture groups:** in regex mode, `Replacer.expand` substitutes `$1`/`\1`/`${n}` from each match's
     captured group ranges; `$$`→`$`, `\n`/`\t` escapes; out-of-range group → empty. Literal mode is
     verbatim except escapes.
   - **Performance (P8):** replace-all of **10k matches** completes in **< 500 ms** and is exactly one
     undo step.
   - **Threading:** preview scan is background; the `applyBatch` mutation is the standard EditKit
     main-thread splice path (O(log n) per edit), fast enough for P8.
   - **Invalidation:** any edit not originating from this replace cancels the in-flight scan and clears
     the cursor (stale offsets), per PRP-06 Step 12 — the bar then re-runs the query on next interaction.

5. **Match highlight feed.** *Owner: PRP-06 `MatchProvider` seam + PRP-02 RenderKit.* The renderer
   consumes the live match stream to draw per-match highlights and an emphasized current-match highlight,
   streaming in with the scan — no extra API, just the documented seam; no product logic added.

---

## 7. Tests to validate

### UX acceptance (look / feel / HIG)

- **Native slide.** `Cmd-F` slides the bar in from under the title bar (standard duration, no bounce),
  pushing the document down — indistinguishable from Safari/TextEdit. **Reduce Motion** replaces the
  slide with an instant/cross-fade.
- **Restraint.** Bar is one row collapsed, two rows expanded; uses a system bar material (document
  tints through), system search field, system toggles, system focus rings — no custom styling. Verified
  in **light and dark** and with **Increase Contrast**.
- **Count as live feedback.** The match-count label uses monospaced digits and does **not** jitter as
  the total grows; "No results" and the scanning ellipsis appear in the right states.
- **Keyboard-only, end to end.** `Cmd-F` → type → `Cmd-G`/`Cmd-Shift-G` to step (each jump scrolls +
  selects) → `Cmd-Option-F` to reveal Replace → `Tab` to the toggles and buttons → `Esc` to dismiss,
  and `Cmd-G` still navigates with the bar closed. No mouse required.
- **VoiceOver.** Search field, each toggle (with on/off state), the count ("3 of 128"), the chevrons,
  and every button have labels; the count change is announced; focus order is logical.
- **Capability-driven.** Regex-only affordances (capture-group hint, "Insert pattern…") are present
  only in regex mode; Next/Previous/Replace are greyed when there are zero matches (UX-00 §5).

### Functional (block ↔ API)

- **Literal find** returns every occurrence in order; `Cmd-G` cycles them; the count matches the true
  number.
- **Regex find** with `\d+`, capture groups `(\w)(\d)`, `^`/`$` line anchors, and a multi-byte string
  (`héllo` + `l+`) all select exactly the right glyphs (byte→grapheme mapping correct).
- **Case-sensitive** toggle: `Foo` matches `foo` only when off. **Whole-word**: `cat` does not match
  inside `category` or `_cat_`. **Wrap-around**: Next past the last match returns to the first only
  when wrap is on; off → stops.
- **Scope-to-selection**: with `In Selection` on, count and navigation stay inside the selection and
  wrap wraps within it; matches outside are ignored.
- **Replace one** replaces the current match, advances to the next, and is one undo step.
- **Replace all** previews the correct count **before** any change, then applies; regex
  `(\w+)@`→`$1#` rewrites groups correctly; a single `undo()` restores the original buffer exactly
  (one undo step).
- **Invalidation**: editing the document elsewhere clears stale matches; the next interaction re-runs
  the query.

### Felt-performance (P-targets as the user experiences them, `../PRP.md` §7)

- **P7 — streaming find on 1 GB.** Typing a common term in a 1 GB file: the **first** highlight + a
  non-zero count appear in **< 200 ms**; the count keeps climbing and `Cmd-G` already jumps to early
  matches while the scan continues; the full scan finishes in **< 2 s**. At no point does the window
  beachball or show a blank freeze — the climbing count *is* the progress.
- **P8 — replace-all is snappy and one undo.** Replace-all of **10k matches** completes in **< 500 ms**
  from confirm to done, and a single `Cmd-Z` reverts all of it in one step.
- **Per-keystroke responsiveness.** Editing the query never stutters: each keystroke cancels the prior
  scan and restarts cheaply; the bar and document stay interactive throughout.
