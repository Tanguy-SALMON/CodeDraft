# PRP P11 — Find & replace

**Section:** Writing & editing  ·  **CoreNG status:** PORTED (difficulty 4/5)

> **Update 2026-07-04 — single find UI (legacy NSTextFinder retired).**
> There used to be *two* find surfaces behind the same magnifyingglass glyph: the toolbar
> button opened the old AppKit **NSTextFinder** bar, while ⌘F opened the new SwiftUI find bar.
> They are now unified on the new bar and the legacy path is deleted:
> - Toolbar Find (`EditorWindowController.showFindBar(_:)`) runs the `find.show` command — the
>   same bar as ⌘F — instead of `surface.performFind()` / `performTextFinderAction`.
> - **⌘G / ⇧⌘G** step next/previous in the new bar (`FindFeature`'s local key monitor →
>   `FindBarController.stepIfActive(forward:)`), replacing the legacy `findNext:` / `findPrevious:`.
>   They only act while the bar is open with matches; otherwise the key passes through.
> - Deleted: `EditingSurface.performFind()` + all 5 implementations (`RichTextSurface` was the
>   only real one, the rest were empty stubs); the duplicate `edit.find` command in `AppDelegate`
>   (it routed to `performFindPanelAction:`); the hidden `MainMenuBuilder.findMenu()` that kept
>   `performFindPanelAction:` / `findNext:` / `findPrevious:` / `useSelectionForFind:` alive as key
>   equivalents; and `usesFindBar` / `isIncrementalSearchingEnabled` on the text view.
> - Commit `bf1e944`. Net −47/+39 lines; grep-verified zero remaining NSTextFinder references.
>
> Note: the "Missing / broken" notes below predate the highlighting/marker seam work
> (`setSearchHighlights` / `setSearchMarkers`) — match highlighting, next/prev pulse, minimap
> markers, and the status-island metrics all ship now. This section is kept for history.

## 1. What it is (user-facing)

> "Live match count, regex support, replace that keeps your capital letters. Find All opens a clickable list of every match with line number — click to jump, arrows to walk through."

A collapsible find/replace bar (⌘F) with a live match count, case/whole-word/regex toggles, all matches highlighted in the document (current match distinct), ⌘G / ⇧⌘G to walk next/previous with a pulse, a **case-preserving** replace (`Foo`→`Bar`, `FOO`→`BAR`, `foo`→`bar` from one replacement), and **Find All** that opens a clickable results list (line number + context) to jump straight to a match.

## 2. Legacy (v1) implementation (real paths/symbols)

- `CodeDraft/Sources/Text Finder/TextFinder.swift` — the v1 find engine; `TextFinderSettings.swift`.
- `CodeDraft/Sources/Text Finder/Views/FindBarView.swift`, `FindProgressView.swift` — v1 bar UI.
- `FindResult+Localization.swift`, `TextFind.Error+Localization.swift`.
- Note: v1 mentioned case-preserving replace as a PRP-19 goal but **never shipped it** — so this is a true new build, not a port.

## 3. Current state in CoreNG (real files/symbols; exists vs missing)

**Exists:**

- `Features/Find/FindFeature.swift` — `FindFeature` registers `Command(id: "find.show")` (⌘F) + key monitor; `FindBarController` mounts `FindBarView` as `ctx.surfaces.mount(view, in: .overlay(anchor: "top"))`. `FindBarModel` carries `query`, `replacement`, `caseSensitive`, `useRegex`, `wholeWord`, `matchCount`.
- **Live match count works** — `startSearch()` runs `ctx.search.find(query, caret: 0)` and publishes `update.count` to `model.matchCount`.
- **Safe Replace-All, single undo** — `replaceAll()` calls `ctx.search.previewReplaceAllWithBuffer(q, template:buffer:)`, builds `[EditCommand]` (sorted high→low to preserve offsets), and applies via `ctx.editor.applyEdit(_, provenance: .programmatic(tag: "find.replace-all"), undoName: "Replace All", emittingTo: ctx.changes)`. Good.
- `SearchKit`: `SearchQuery`/`SearchOptions` (`isRegex`, `caseSensitive`, `wholeWord`, `wrapAround`, `scope`), `SearchSession` actor with `find(_:caret:)→AsyncStream<SearchUpdate>`, `next()`, `previous()`, `previewReplaceAll`, `replaceOne`, and `Replacer.expand(template:isRegex:groupBytes:)` (handles `$1`/`${1}`/`\n`/`\t`).
- `Features/FindResults/FindResultsFeature.swift` — `FindResultsController` mounts `FindResultsView` as `.inspector` (260 pt). `search(_:)` does a two-pass scan: count via `find`, then `collectMatchRanges(session:query:)` looping `session.next()` to get `anchor..<head` ranges, then builds `[FindResult]` (id, byteOffset, line via `buffer.lineColumn`, ±30-byte context). `navigate(to:)` flashes a `.background` decoration for 800 ms. This panel is **richer than v1**.

**Missing / broken (this is the gated feature):**

- **CRITICAL — match highlighting is a dead stub.** `FindBarController.paintMatchDecorations(query:decorations:model:)` (line ~157) starts two throwaway `SearchSession` scans, never populates `ids`, and **never calls `ctx.decorations.add(...)`**. No matches are ever highlighted.
- **CRITICAL shared blocker — DecorationStore is UNWIRED.** Even if `paintMatchDecorations` added decorations, nothing renders: `DecorationDraw.decorationSource` (RenderKit) is **set nowhere** and `DecorationClickRecognizer` (defined at the bottom of `AppShell/EditorWindowController.swift`, ~line 648) is **never instantiated**. So `DecorationStore` mutations never reach the renderer. This gates match-highlight, the current-match pulse, **and** FindResults' click-flash.
- **No next/prev (⌘G / ⇧⌘G).** `SearchSession.next()/previous()` exist but no Command/shortcut drives them and the viewport is never scrolled to the hit.
- **No case-preserving replace.** No `CaseShape`/`preserveCase` anywhere; `Replacer` is a plain template expander.
- **No escape-sequence parsing** in the literal (non-regex) query path (`\t`, `\n` in the *find* field).
- **History is write-only** — `FindHistoryStore` (in `FindMultiFeature.swift`) is pushed to but no dropdown UI reads it.
- **No find pulse** on the current match.
- **FindResults is orphaned** — `FindResultsController.search(_:)` is never called; `FindFeature` has no link to it (no shared query, no "Find All" button).

## 4. Implementation plan to parity

### Step 0 — Fix the DecorationStore wiring (shared blocker, do FIRST; also unblocks P14)

1. In the viewport build path (`AppShell/ViewportSurface.swift` / `EditorWindowController`), set `DocumentView`'s `decorationSource` to the adapter that reads `ctx.decorations` (`DecorationStore`). Subscribe `DocumentView` to `DecorationStore.invalidations` so each `add/remove/replace` triggers a redraw of the visible range via `decorations(in: visibleRange)`.
2. Instantiate `DecorationClickRecognizer(documentView:onHit:)` on the `DocumentView` in the same surface and route `onHit` to the decoration's `revert` (or, for find, to "select this match"). Confirm `DocumentView.decoration(at:)` hit-test resolves.
3. Smoke-test with FindResults' existing 800 ms flash decoration — once wired, clicking a row should visibly flash.

### Step 1 — Real match highlighting

4. Rewrite `paintMatchDecorations`: after `find` completes, loop `session.next()` to collect ranges (mirror `FindResultsController.collectMatchRanges`), then for each range `ctx.decorations.add(Decoration(id: "find.match.\(i)", range:, kind: .background(tint: themeMatch)))`, recording ids in `activeMatchIDs`. `clearMatchDecorations()` already removes by id. Distinguish the current match with a stronger tint.

### Step 2 — Next/prev + pulse (CommandRegistry + viewport)

5. Add `Command(id: "find.next", ⌘G)` and `find.previous (⇧⌘G)` → `SearchSession.next()/previous()`; scroll the viewport to the returned `Selection`, set it as the primary selection, and flash a brief pulse decoration (now that Step 0 renders).

### Step 3 — Case-preserving replace (SearchKit)

6. Add a `CaseShape` enum (`lower`, `upper`, `title`, `mixed`) + `CaseShape.detect(_ matchedBytes:)` and `apply(to replacement:)` in `SearchKit/Replacer.swift`. Gate it behind a `preserveCase` flag on `SearchOptions` / a bar toggle. Apply per-match in the replace path so `Foo→Bar`, `FOO→BAR`, `foo→bar`.

### Step 4 — Escape parsing + history dropdown

7. Parse `\t`/`\n`/`\\` in the literal find field before building the `SearchQuery` (regex path already supports them).
8. Add a history dropdown to `FindBarView` that reads `FindHistoryStore.shared.entries`; push the query on submit.

### Step 5 — Wire Find All → FindResults (StatusContributions / surfaces)

9. Add a "Find All" affordance to `FindBarView` that calls `FindResultsController.search(buildQuery())`. Share one query: either give `FindResultsFeature` a reference to the active `FindBarModel`, or post the query through a small shared object so both features stay decoupled but synchronized. Row click → `navigate(to:)` (now renders after Step 0) + scroll viewport + select.

## 5. Test scenarios

1. ⌘F, type a term → live count updates; **every** match is highlighted; current match is visually distinct.
2. ⌘G / ⇧⌘G walks forward/back through matches, scrolling into view with a pulse; wraps at the ends.
3. Replace-All with `caseSensitive` off and `preserveCase` on: `Foo`/`FOO`/`foo` each keep their case after replacing with `bar`; single undo restores all.
4. Regex `(\w+)@(\w+)` → `$2.$1` rewrites all matches; one undo.
5. Literal find for `\t` matches actual tab characters (escape parsing), not the two literal chars.
6. "Find All" opens the results inspector; clicking a row jumps + flashes (proves DecorationStore wiring); arrow/next walks rows.
7. History dropdown shows recent queries; selecting one re-runs the search.
8. Decoration regression: open file, run find, type to insert text before matches → highlight ranges shift correctly (DecorationStore.applyEdit anchor shift).
