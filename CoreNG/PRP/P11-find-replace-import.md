# P11 — Find & Replace: import the v1 feature onto v2's engine

**Status:** planned (2026-07-04). Supersedes the thin `P11-find-replace.md` with a full plan.

**One line:** v2's search *engine* (SearchKit) is strong; its find/replace *presentation* is broken.
v1's find/replace is rich and well-integrated. This PRP imports v1's UX + behaviour onto v2's
engine — a **wiring + UX port, not an engine rewrite**.

---

## Why

The v2 find/replace feels low-quality: it gives a live match **count** and Replace-All on the rich
tier, but **no highlight, no next/prev, no single-replace, no history UI, no in-selection**, and it
doesn't work on the viewport/huge tiers. The v1 app's find/replace is comprehensive and polished.
Reuse v2's genuinely-strong SearchKit; port v1's *behaviour and delight*.

---

## v1 feature inventory (the target)

### Core operations
- Find / Find Next / Find Previous (⌘F / ⌘G / ⇧⌘G)
- Find All (line no. + context snippet per match)
- Replace / Replace & Find Next / Replace All (Replace-All = **one undo step**)
- Select All Find Matches (every match → a cursor)
- Use Selection for Find / Replace (⌘E / ⇧⌘E; auto-disables regex when pulling a selection)
- Highlight All / Remove Highlights; count shown as "M of N"

### Search options (toggles)
- Regex, Match Case, Whole Word, In-Selection scope, Wrap-around
- Interpret escapes (`\n \t`), Preserve-case on replace, All open documents
- ~9 more engine-backed sub-options (diacritic/width-insensitive, regex singleline/multiline/
  unicode-boundaries…) — surfaced as accent-tinted icon toggles with ⌥⌘-letter shortcuts

### Regex
- `NSRegularExpression`, `$1` capture-group references in replacement
- Live invalid-pattern feedback (no beep while typing); regex quick-reference popover; a
  syntax-highlighting regex field

### Match navigation & display
- "M of N" count; bar tints **red on zero results**
- Highlight-all as rounded theme-accent blocks; per-capture-group colours in Find All
- Current-match **pulse animation**, scroll-to + center; wrap HUD + a11y "Search wrapped"
- Auto-clear highlights on window blur

### Replace niceties
- **Case-preserving replace** (`foo→bar`, `Foo→Bar`, `FOO→BAR`), per-match
- Safe Replace-All = single undo, editing locked during pass
- Transient "Replaced N" **toast** (not a modal); button pre-shows count "All (N)"

### History & ergonomics (the nice integrations)
- History dropdown on both fields (last ~12, "Clear Recent"); **↓ arrow** opens history in an empty field
- Incremental/live search (debounced ~0.2 s)
- **System pasteboard `.find` sharing** (find term shared with other macOS apps)
- Seed-from-selection: single-line → find string; **multi-line → auto-enable In-Selection**
- Collapsible replace row (spring), ultra-thin material, theme tint
- Progress sheet for Find/Replace-All on big files (cancellable)

### Beyond the bar
- Folder / multi-file find (recursive, grouped tree, click-to-open, draggable rows, live re-map)
- Multi-cursor: ⌘D select-next (wraps, beeps when done), ⇧⌘L select-all
- Find Results list (never surfaced in v1 either — engine computes it)

---

## v2 current state (what we build on)

### Strong — reuse as-is
- **SearchKit engine**: chunked/streaming 4 MiB-window scan (huge-file safe), literal
  (memmem / Boyer-Moore-Horspool + ASCII fold + whole-word), regex (`NSRegularExpression`,
  group capture, UTF16↔byte map). `SearchSession` actor wraps it. (`Sources/SearchKit/*`)
- Replace **primitives exist**: `SearchSession.previewReplaceAllWithBuffer`, `applyReplaceAll`
  (one undo), `replaceOne`, `Replacer.expand` (`$1/${1}/$$`, `\n`, `\t`) — but mostly **unused**.
- `FindBarView` SwiftUI overlay (find + replace rows, toggles, count) — real, not placeholder.
- `FindHistoryStore` (MRU, UserDefaults) — real, but only FindMulti writes it.
- `FindMulti` ⌘D — works (EditKit `addNextOccurrence`, one undo).

### Broken / missing (the work)
- **Highlight-all** — `paintMatchDecorations` computes nothing (discards results).
- **Next / Prev** — no bar caller of `SearchSession.next()/previous()`.
- **Single Replace / Replace & Find Next** — `replaceOne` has zero callers; no button.
- **In-selection, history UI, wrap** — engine/store support, no bar UI.
- **FindResults panel** — `search()` never called; navigation doesn't scroll; decorations don't render.

### The 3 keystone blockers (fix FIRST)
1. **Decorations never reach any view.** `DecorationAdapter` never instantiated,
   `DocumentView.decorationSource` never set, `DecorationStore.invalidations` unobserved; the rich
   `NSTextView` tier has no decoration channel at all. *(Same fix unblocks change-markers, P17.)*
   → `EditorWindowController.swift:~1233` (adapter), `RenderKit/DocumentView.swift:34`,
   `HostKit/Decoration.swift:100`.
2. **`find()` yields counts, not ranges.** Consumers re-run the scan as a workaround. Surface ranges.
3. **Two competing find systems.** Native `NSTextFinder` (rich tier + hidden menu ⌘G) vs the
   SwiftUI bar (local ⌘F monitor); no shared state. Unify on the SwiftUI bar over SearchKit.

---

## Porting strategy

- **Do NOT port v1's engine.** v1's `TextFind` is CotEditor-derived, NSString/NSRange-based; v2's
  byte-level SearchKit is better and huge-file-safe. Reuse SearchKit.
- **Port the pure logic:** v1's `TextFind+CasePreserving.swift` (case-shape detect + apply) is pure
  String logic → port directly into a v2 `Replacer` helper.
- **Reimplement the UI/UX** (bar interactions, toast, pulse, regex quick-ref, history dropdown) on
  SwiftUI/AppKit against SearchKit + the (now-wired) DecorationStore.

---

## Phased plan

**Phase 0 — Foundation (keystone, ~60% of the value, the only hard part)**
- SearchKit: surface match **ranges** from the streaming API (not just counts).
- Wire decorations to the view: instantiate `DecorationAdapter`, set `DocumentView.decorationSource`,
  observe `DecorationStore.invalidations` → redraw (viewport tier). Add a rich-tier highlight path
  (NSTextView rounded-background temp attributes).
- Unify find: retire the native `NSTextFinder` duplicate; the SwiftUI bar drives everything; route
  ⌘G/⇧⌘G to it. *Nothing else works until this lands.*

**Phase 1 — Nav + highlight parity**
- Wire `next()/previous()`; fix `paintMatchDecorations` to add real decorations; current-match
  pulse; "M of N"; scroll-to-match; red-on-zero tint.

**Phase 2 — Replace parity**
- Single Replace + Replace & Find Next; Replace-All via `applyReplaceAll` (drop inline reimpl);
  **port case-preserving**; fix `fetchGroupBytes` so `$1` regex replace works on all paths;
  "Replaced N" toast.

**Phase 3 — Options + ergonomics**
- In-Selection toggle (`SearchOptions.scope`); history dropdown + ↓-key (wire `FindHistoryStore`);
  pasteboard `.find` sharing; seed-from-selection (multi-line→in-selection); debounced incremental
  search; regex quick-ref popover; ⌥⌘-letter toggles.

**Phase 4 — Find Results list (PRP 25 parity)**
- Wire the existing `FindResultsFeature` panel: call `search()`, feed real ranges, scroll/select on tap.

**Phase 5 — Multi-cursor extra**
- ⇧⌘L select-all-matches (FindMulti already has ⌘D).

**Phase 6 — Viewport / huge tiers**
- `ViewportSurface.performFind` entry; `LargeTextSurface` (read-only) find + navigate (search +
  scroll-to-match, no replace).

**Phase 7 — Folder / multi-file find (optional, biggest)**
- Needs project/multi-file scope; defer unless wanted.

---

## Test scenarios (acceptance)
1. ⌘F → type → **every match highlights**; "M of N" updates live; zero results tints red.
2. ⌘G / ⇧⌘G cycle matches with pulse + scroll; wraps with a HUD cue.
3. Replace / Replace & Find Next / Replace-All (one undo); "Replaced N" toast.
4. Case-preserving on: `foo→bar`, `Foo→Bar`, `FOO→BAR` in one pass.
5. Regex `(\w+)@(\w+)` → `$2.$1` substitutes groups; invalid pattern flagged, no beep.
6. In-Selection scope limits matches; multi-line selection auto-enables it.
7. History dropdown lists recents; ↓ opens it in an empty field; pasteboard find shared across apps.
8. Highlight works on the **viewport** tier; find+navigate works on the **huge** tier (no replace).
9. Find Results panel lists matches with context; tap scrolls + selects.

## Guardrails
- Reuse SearchKit; never load a whole huge buffer to search/replace.
- Huge tier stays read-only — find/navigate only, no replace.
- Phase 0's decoration wiring is shared with change-markers (P17) — coordinate.
