# PRP 05 — Auto-Tags & Classify

**Section:** Draft features  ·  **CoreNG status:** PARTIAL (difficulty 3/5)

## 1. What it is (user-facing)

The app reads each draft on your Mac and adds tags by itself, so notes sort into groups.

## 2. Legacy (v1) implementation

Auto-tags are a CoreNG-first feature. There is no direct v1 equivalent.

V1 `DraftManager` carries `DraftFile` records with `title`, `snippet`, and `modifiedAt` — no tag field. V1 `DraftSearchIndex` provides lexical scoring but no semantic or topic-classification layer. PRP 27 (v1 side) specced "auto-tags" but the implementation landed in CoreNG only.

## 3. Current state in CoreNG

**File:** `CoreNG/Editor/Sources/Features/SemanticMemory/AutoTagger.swift`

`AutoTagger.extractTags(from content: String) -> [String]`:
- Scans first 4 KB of content
- Uses `NLTagger` with `.lemma + .lexicalClass`; keeps tokens with class `.noun/.verb/.adjective/.otherWord`
- Scores by frequency × position weight (`1.0 + 1.0 / (1 + wordIndex * 0.01)`)
- `minWordLength = 4`, `maxTags = 6`, `stopWords: Set<String>` (large built-in list)
- Returns hash-prefixed strings: `["#python", "#parsing", "#error"]`
- Falls back to `simpleFrequency()` when `NLTagger` produces no output (CI / sandboxed environments)

**Current wiring in `SemanticFeature`:**
Tags are computed inside `embedAndTag()` alongside the embedding pass, but the result is discarded:
```swift
let (didEmbed, tagLine, context) = ...
_ = (didEmbed, tagLine, context)  // tags computed but not persisted or surfaced
```

**What exists and works:**
- Tag extraction logic: complete and tested
- Integration point (`SemanticFeature.embedAndTag`): identified

**What is missing:**
- Tag persistence — no field in `DraftRecord` or on-disk sidecar
- Tag surfacing — no UI in search results, draft list, or inspector
- Tag-based search signal — `DraftSearchEngine` does not filter or boost by tags
- Tag update on draft edit — `embedAndTag` is called once (on demand or background pass); no re-tag on content change

## 4. Implementation plan to parity

**Step 1 — Persist tags in `DraftRecord`**
Add `tags: [String]` to `DraftRecord` in `DraftStore.swift`. Persist as a `.tags` sidecar file alongside each draft (`<slug>.draft.tags`, one tag per line) or as an xattr (`com.codedraft.tags`). Sidecar is simpler and survives copy/backup. `DraftStore.list()` reads sidecar if present, sets `tags`; otherwise `tags = []`.

**Step 2 — Write tags from `SemanticFeature`**
In `SemanticFeature.embedAndTag()`, after `AutoTagger.extractTags(from:)`, call a new `DraftStore.shared.saveTags(_:for:)` that writes the sidecar. Remove the `_ = ...` discard.

**Step 3 — Tag-based boost in `DraftSearchEngine`**
In `DraftSearchEngine.search(_:in:)`, after computing the existing score, check if any tag in `record.tags` contains the normalized query token. Add e.g. `+25` per matching tag. This makes `#python` searchable via the word "python" even if it doesn't appear in the title or preview.

**Step 4 — Surface tags in search results UI**
`DraftSearchFeature` renders `DraftRecord` rows. Add a tag strip below the title: small rounded-rect chips per tag (max 3 visible, `+N` overflow). Use `ThemeProvider` accent for chip background.

**Step 5 — Re-tag on content change**
In `SemanticFeature`, observe `DocumentLifecycle` `.didSave` / `autosaveTick` events and schedule a debounced background re-tag (1 s debounce). Skip re-tag if content hash matches the last-tagged hash.

**Step 6 — Background tag pass on launch**
On app start, `SemanticFeature.wireApp` enumerates `DraftStore.shared.list()`, finds records with no sidecar, and enqueues them for `embedAndTag` in a low-priority background task.

**HostKit seams used:** `DocumentLifecycle` (re-tag trigger), `TextChangeStream` (content reads), `DecorationStore` (none), `WindowSurfaces` (tag chips in search UI), `StatusContributions` (none).

## 5. Test scenarios

- Open a Python draft → within a few seconds a `.tags` sidecar appears with `#python`, `#function`, etc.
- Search "python" → drafts with `#python` tag rank higher even if "python" not in title/preview.
- Edit a draft to add new content → tags update after next autosave tick.
- Draft with no NLTagger output (numbers-only content) → `simpleFrequency` fallback; sidecar written.
- Search result row shows tag chips; max 3 shown, `+N` for overflow.
- Delete a draft → sidecar is also deleted (or absence is gracefully handled on next `list()` call).
- Launch with 50 untagged drafts → background pass completes without blocking the UI.
