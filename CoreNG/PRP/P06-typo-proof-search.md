# PRP 06 — Typo-Proof Search

**Section:** Draft features  ·  **CoreNG status:** PARTIAL (difficulty 3/5)

## 1. What it is (user-facing)

Type a few rough, even misspelled words and CodeDraft still finds the right draft. Runs fully offline.

## 2. Legacy (v1) implementation

**File:** `CodeDraft/Sources/Models/DraftManager.swift` — inner actor `DraftSearchIndex`

5-signal weighted ensemble operating on **both title and full body content**:
- Exact match: weight 1.0
- Prefix match: weight 0.9
- Stem match: weight 0.8
- Typo/Damerau match (`isTypoNeighbor`): weight 0.75
- Trigram Jaccard overlap: weight 0.7, gate 0.5

Additional tuning: `scoreFloor = 0.45`, `titleBoost = 1.15`, `phraseBonus = 0.2`, `prefixMinLength = 3`.

Per-file cache: `Entry { draft, content?, titleIndex, bodyIndex? }` — invalidated by mtime. `DraftTokenizer` produces tokens, stems, trigrams, and overlap metrics. Full body content is loaded and cached for active search sessions.

PRP 27 specced a 4th **semantic embedding** signal (on-device embeddings, lexical-gated); v1 `SemanticMemory` module partially integrated but not wired into `DraftSearchIndex` ranking.

## 3. Current state in CoreNG

**File:** `CoreNG/Editor/Sources/Features/DraftSearch/DraftSearchEngine.swift`

Operates on `[DraftRecord]` (each record has `title` + `preview: String` — first 200 chars, whitespace-collapsed).

Current 7-point scoring on title + preview:
1. Exact title match: +100
2. Title prefix: +60
3. Title contains: +40
4. Token prefix (any `-`-split word in title starts with query): +30
5. Subsequence compactness (query chars in order in title): +20 × compactness
6. Preview contains: +15
7. Trigram Jaccard overlap on title: +20 × (intersection / union)

`normalize()` = `lowercased().trimmingCharacters(in: .whitespaces)`
`trigrams()` = 3-char sliding window

**What works:**
- Fast, fully offline, zero-dependency
- Registered and wired in `FeatureBootstrap` (`DraftSearchFeature`)
- Trigram handles minor typos implicitly

**Gaps vs v1 and the product promise:**
- **No Damerau / edit-distance typo signal** — a 1-char swap (`pytohn` vs `python`) scores 0 in the title and nothing in the preview unless the trigram overlap is sufficient
- **Body content not searched** — CoreNG only indexes the 200-char `preview`; v1 loads and caches full body content for token/stem/typo matching. A draft whose title is unrelated but whose body contains the search term is missed.
- **No stem matching** — `running` won't find drafts titled `run`
- **Semantic embedding signal not wired** — `SemanticFeature` computes embeddings but they are not consulted by `DraftSearchEngine`

## 4. Implementation plan to parity

**Step 1 — Add Damerau edit-distance typo signal**
Add a function `damerauDistance(_ a: String, _ b: String) -> Int` (standard O(n²) DP, cap at 3 to bound cost). In the scoring loop, for each `-`-split token in the query, check each title token: if `damerauDistance(queryToken, titleToken) == 1`, add +25 per match. Gate on `queryToken.count >= 4` to avoid false positives on short words.

**Step 2 — Full-body indexing**
Add `bodyText: String?` to `DraftRecord` (lazy-loaded). In `DraftSearchEngine.search`, when the title+preview score is below a threshold (e.g. < 30) or when the query length > 4, load `DraftStore.shared.load(id: record.id)` and run token/stem/typo matching against the full body. Cache loaded bodies in a session dictionary keyed by `record.id`; evict on next search pass.

Alternatively (simpler, lower memory): extend `DraftStore.previewString(of:)` from 200 to 2000 chars. This covers most drafts without full load.

**Step 3 — Stem matching**
Add a lightweight English stemmer (Porter or Snowball, ~100 lines pure Swift). In the scoring loop, compare `stem(queryToken)` vs `stem(titleToken)` — match adds +20. No external dependency; implement inline in `DraftSearchEngine`.

**Step 4 — Semantic embedding signal (deferred, wire when ready)**
`SemanticFeature` stores per-draft embedding vectors. When `DraftSearchEngine.search` is called, check if `SemanticFeature.shared.queryEmbedding(for: query)` returns a vector. If so, compute cosine similarity against each record's stored embedding; add `+40 × similarity` where `similarity > 0.6`. This is the PRP-27 semantic gate. Mark as `// TODO: wire when SemanticFeature exposes a synchronous embedding lookup`.

**Step 5 — Score floor and result cap**
Add `scoreFloor = 10.0` — drop results below this to avoid noise. Cap results at 50 (currently unbounded). Sort by score descending, then mtime descending for ties.

**HostKit seams used:** `WindowSurfaces` (search panel UI, already wired in `DraftSearchFeature`), `CommandRegistry` (⌘⇧K already registered), `OpenRouter` (none — pure offline).

## 5. Test scenarios

- Search `pytohn` (1-char swap) → drafts about Python rank in top 3.
- Search `runng` → drafts titled `running-tests` or `run-server` surface.
- Search a word that appears only in the body (not title or preview) → draft appears in results (post step 2).
- Search `run` → drafts titled `running` also match (post step 3 stem).
- Empty query → all drafts returned, newest first, no crash.
- 500-draft corpus, search fires in < 100 ms on M-series (measure in a unit test).
- Score floor: a draft with no signal against the query does not appear in results.
