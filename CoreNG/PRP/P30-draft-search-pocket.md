# P30 — Draft Search "Pocket" (two-pane modal + live preview)

**Status:** Planned — spec for review, code after approval.
**Goal:** Port the legacy app's Draft Search modal **exactly** onto CoreNG's already-ported search engine — a Spotlight-style floating panel with a **results column on the left** and a **live syntax-highlighted preview on the right**, full keyboard control, and premium micro-animations. Reuse the legacy design, code, and behaviour 1:1; add a few tasteful upgrades.

> CoreNG already has the hard part: `DraftSearchEngine` (a faithful port of the legacy ensemble ranking) and `DraftStore` (the archive reader). Today's `DraftSearchPanel` is a **single-pane list only**. This PRP replaces that panel with the legacy **two-pane "Draft Pocket"** experience.

---

## 1. The experience (what the user sees & does)

**Summon.** `⌘⇧K` (command `drafts.search`) drops a **floating, centered, frosted panel** above everything — no title bar, no traffic lights, movable by its background. Press `⌘⇧K` again or `Esc`, or click away, to dismiss.

**On open (empty query).** The panel is **compact** and shows the search field with a large light-weight placeholder *"Search your drafts…"*, and below it a **"Recents"** list — the 50 newest drafts, newest first. The search field is already focused; you can just type.

**As you type.** Results rank live (120 ms debounce). Each result row is **two lines**:
- **Line 1:** a `doc.text` glyph · the **draft title** (matched letters tinted in the theme accent, semibold) · a soft **`≈`** glyph when the match was fuzzy (typo/stem/prefix) · a **relative date** ("2h ago") on the trailing edge.
- **Line 2:** a one-line **snippet re-centered on the match** so you see *why* it matched.

**Selecting reveals the preview.** The moment results appear, the panel **springs wider** and a **preview pane slides in on the right**: a header (title · language capsule · date · #tags), then the **full draft body, syntax-highlighted** exactly like the editor, in a scrollable monospaced view. Arrowing through results updates the preview live (80 ms debounce, cached so arrow-spamming never stutters).

**Keyboard-first (the whole point).**
- **↑ / ↓** move the selection (wraps top↔bottom); the selection highlight **glides** between rows and the preview follows.
- **↩ Return** opens the selected draft in the editor and closes the panel.
- **Esc** closes.
- Typing always goes to the search field even while arrowing (a local key monitor intercepts ↑/↓/↩/Esc before the field).

**Footer.** A quiet status line: **match count** (animated number) on the left; key hints **`↑↓` navigate · `↩` open · `esc` close** on the right.

**Apple feel.** Frosted glass, no hard cuts — every state (recents→results→searching→no-results) cross-fades; the preview pane spring-expands; the selection capsule uses `matchedGeometryEffect` to glide, not jump; the language capsule pops with a scale; the match count uses `contentTransition(.numericText())`. Nothing blocks typing — all reads are off-main and debounced.

---

## 2. Layout (exact geometry — copy the legacy)

```
NSPanel (borderless, .clear bg, .floating, frosted)   ← FloatingSearchPanel
└─ NSHostingView → DraftSearchView : HStack(spacing 0)
   ├─ SEARCH COLUMN  (width 460 when preview shown; else fills)
   │  ├─ Search field : HStack[ 🔍(doc.text.magnifyingglass, secondary) · TextField(.plain, size 20, weight .light) ]   pad 12
   │  ├─ Divider
   │  ├─ Results : ScrollView → LazyVStack(spacing 6, hpad 10)   ← per state (recents/results/searching/none)
   │  │     row = DraftResultRow  (pad v5/h10, rounded selection @6pt)
   │  └─ Footer : HStack[ match count · spacer · ↑↓ / ↩ / esc ]   pad h12/v6
   ├─ Divider                      (only when preview visible)
   └─ PREVIEW PANE  (fills remaining width; only when showPreview)
      ├─ Header : HStack[ title(callout, medium) · language capsule · #tags · relative date ]   pad h14/v8
      ├─ Divider
      └─ DraftPreviewView : NSScrollView + read-only NSTextView (monospaced 12, transparent, inset 14×12)
```

**Panel size (dynamic, spring `.response 0.36`):**
- **Compact** (no preview): `680 × 460`.
- **With preview:** `1320 × 880`.
- Clamp each dimension to **94 % of the visible screen**; resize symmetrically around the current center; **re-center** on show.

*(Legacy puts the preview on the **right**. The request said "preview on the side" — right-side matches the legacy 1:1 and reads pick-left → preview-right. Flag at review if you want it mirrored.)*

---

## 3. How each block works + API it links to

CoreNG already exposes everything the panel needs. Wiring:

| Block | Data / API |
|---|---|
| Summon / toggle | `DraftSearchFeature` registers command **`drafts.search`** (⌘⇧K) → `DraftSearchPanelController.toggle()` (existing). |
| Recents (empty query) | `DraftStore.shared.list()` → `[DraftRecord]`, take first 50. |
| Search | `DraftSearchEngine.search(query, in: DraftStore.shared.list())` → `[Result]`, off-main via `Task.detached(.userInitiated)`, 120 ms debounce, `Task.isCancelled` guarded. |
| Row title/date | `DraftRecord.title`, `.modified` (relative-format). |
| Row snippet / ≈ glyph / highlight | `Result.snippet`, `Result.matchedTerm`, `Result.isFuzzy` — **new fields** (see §5.1). |
| Preview body | `DraftStore.shared.bodyText(for: record)` → `String?` (mtime-cached), 80 ms debounce + per-session cache. |
| Preview language | `Language.forExtension(record.url.pathExtension)` (HighlightKit) → drives the capsule + highlighting. |
| Preview highlighting | `makeHighlighter(for: language).tokenize(bytes)` → apply token colours to the NSTextView's `NSTextStorage` (same recipe as `CodeEditorView.applyHighlight`). |
| #tags | `DraftRecord.tags` (e.g. `["#python"]`) — chips in the preview header. |
| Open a draft | `model.onOpen(record.url)` → wired to `FeatureServices.openURL` in `DraftSearchFeature` (existing); close panel first so the opened window becomes key. |
| Theme (accent, token colours) | `AppContext.theme` (`ThemeProvider`): read `.current`, subscribe to `.changes`; inject into the model so the accent, matched-term tint, ≈ glyph, and preview colours are theme-driven and retint live. |

---

## 4. Premium upgrades (invited — keep them tasteful)

1. **Syntax-highlighted preview** via HighlightKit (legacy used its own SyntaxController; here reuse the editor's `makeHighlighter`) so the preview looks identical to the editor, themed.
2. **Match excerpt in preview** — after load, scroll the preview to the first occurrence of `matchedTerm`/query and briefly tint that range (a soft accent flash) so the hit is obvious in a long file.
3. **#tags as chips** in the preview header (legacy didn't surface tags; CoreNG's `DraftRecord.tags` already carries them).
4. **Live theme retint** — subscribe to `theme.changes`; accent, selection capsule, matched-term highlight, and preview colours update instantly on theme switch.
5. Keep every legacy micro-interaction: `matchedGeometryEffect` selection glide, spring resize, numeric-text count, language-capsule scale-in, fuzzy-glyph opacity, hover fade, glass material.

---

## 5. Implementation plan (no code yet — for the coder after review)

**Reuse, don't rebuild:** engine, store, feature command, and panel-controller shell already exist. Work is the SwiftUI two-pane view + preview + a small engine result extension + controller resize.

### 5.1 Engine — surface match metadata (`DraftSearch/DraftSearchEngine.swift`)
- Extend `Result` with **`matchedTerm: String?`**, **`isFuzzy: Bool`**, **`snippet: String`** (re-centered around the hit). The internal scorer already computes the winning draft token + exact/fuzzy flag (it's the legacy ensemble port) — thread those out instead of returning `score` only, mirroring the legacy `DraftFile.matchedTerm`/`isFuzzyMatch`/`snippet`.
- Empty-query path: `snippet` = `record.preview`, `isFuzzy` = false, `matchedTerm` = nil.
- This is a **Feature-tier** file (not the perf core) — safe to edit.

### 5.2 Preview view — new `DraftSearch/DraftPreviewView.swift`
- `NSViewRepresentable` wrapping `NSScrollView` + read-only `NSTextView` (port `DraftPreviewPane.swift`): non-editable/selectable, monospaced 12, `drawsBackground = false`, inset 14×12, wraps, overlay scrollers, scroll-to-top on new draft.
- Highlight by mapping `record.url.pathExtension` → `Language` → `makeHighlighter(...).tokenize(...)`, applying token → theme colour onto the text storage (same approach as `CodeEditorView.applyHighlight`; reuse its UTF-8→UTF-16 range mapping).
- Rebuild the highlighter only when the language changes; re-tint on theme change.

### 5.3 Panel view — rewrite `DraftSearch/DraftSearchPanel.swift` → the two-pane `DraftSearchView`
- `@MainActor @Observable Model` holding: `input`, `results: [Result]`, `selection: Result.ID?`, `previewText`, `previewLanguage`, `showPreview`, plus injected `theme` + `onOpen`. Port the legacy `Model` logic verbatim (activate/search/moveSelection(wrapping)/loadPreview with token guard + per-session cache; 120 ms search / 80 ms preview debounce; phase = recents/results/searching/noResults/emptyArchive).
- Build the view tree from §2. Port `DraftResultRow` (two-line, `matchedGeometryEffect("selection")`, hover, `highlighted()` attributed-string helper using `matchedTerm ?? query`, accent semibold), the recents header, placeholder states, and the footer with numeric-text count + key hints.
- Apply the frosted material + theme accent tint at the root; drive all colours from the injected `theme`.

### 5.4 Controller — `DraftSearch/DraftSearchPanelController.swift`
- Keep `FloatingSearchPanel` + local key monitor (↑ 126 / ↓ 125 / ↩ 36,76 / Esc 53) and `toggle/show/hide`.
- Replace fixed `620×420` with **dynamic sizing**: compact `680×460` ↔ preview `1320×880`, clamped to 94 % screen, animated (`.response 0.36`), re-centered; observe `model.showPreview` to re-apply size. Make the search field first responder one runloop after show. Close on `resignKey`.

### 5.5 Feature — `DraftSearch/DraftSearchFeature.swift`
- Inject `app.theme` into the controller/model (constructor param). Keep the `drafts.search` command + `FeatureServices.openURL` wiring for `onOpen`.

**Touch only** `Features/DraftSearch/*` (+ read `DraftStore`, `HighlightKit`, `AppContext.theme`). No core modules. Build + launch after each step; grep `: error:`.

---

## 6. Test scenarios (acceptance)

1. **Summon/dismiss** — ⌘⇧K opens centered & focused; ⌘⇧K / Esc / click-away closes. ✅
2. **Recents** — empty query lists newest 50, newest first, with snippets. ✅
3. **Live search** — typing ranks results; exact/phrase hits above fuzzy; a typo (`transalte`) still finds `translate` with the **`≈`** glyph and the matched token tinted. ✅
4. **Preview** — selecting a draft slides in the right pane with the **full body, syntax-highlighted**, correct language capsule + #tags + date; arrowing updates it live with no stutter (cache + debounce). ✅
5. **Keyboard** — ↑/↓ wrap and glide the selection; ↩ opens the draft in the editor and closes the panel; focus stays in the field while arrowing. ✅
6. **Open** — opened draft becomes the key window; a draft already open is revealed, not duplicated. ✅
7. **Resize** — panel springs compact↔preview; never exceeds 94 % of the screen; re-centers. ✅
8. **Theme** — switch theme with the panel open → accent, selection capsule, matched-term tint, and preview colours retint live. ✅
9. **Perf** — 1–2k drafts: open < 100 ms to recents; keystroke → ranked results with no main-thread stall; preview reads off-main. ✅
10. **No regression** — engine `search(_:in:)` numeric ranking unchanged (only new metadata fields added). ✅
