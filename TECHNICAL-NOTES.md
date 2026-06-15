diant# CodeDraft — Technical Notes

How the non-obvious parts actually work, and why they're built that way. Aimed at
anyone evaluating or extending the app. All claims below are verified against the
source (file references included); nothing here is aspirational.

A recurring theme: **everything runs on-device and offline.** No part of these
features calls a network service, ships your text to a server, or needs an account.
The one exception is the AI Chat panel, which is an explicit, user-driven subprocess
to a CLI you installed yourself.

---

## Draft Smart Search — a model-free similarity ensemble

**Where:** `CodeDraft/Sources/Models/DraftManager.swift` (the `DraftSearchIndex`
actor) and `CodeDraft/Sources/Models/Draft/DraftTokenizer.swift`.

Draft Search does **not** work the way most "search" does. It is:

- **Not a substring/`contains` filter** — it tolerates typos, word-order, partial
  words, and inflections, which a literal match can't.
- **Not an inverted-index / TF-IDF / bag-of-words ranker** — there are no term
  frequencies, no document-frequency statistics, no relevance model to train.
- **Not vector / embedding / "semantic" search** — there are no embeddings, no
  vector database, no nearest-neighbour index, no cosine similarity anywhere in the
  search path.

Instead, every candidate draft is scored by a **weighted ensemble of five lexical
similarity signals**, and the signals are blended into one number:

| Signal | Weight | What it catches |
|--------|--------|-----------------|
| **Exact** | `1.0` | query token equals a draft token |
| **Prefix** | `0.9` | query (≥3 chars) is the start of a draft token (`fetch` → `fetchUser`) |
| **Stem** | `0.8` | same lemma after lemmatisation (`running` ↔ `run`) |
| **Typo** | `0.75` | within Damerau-Levenshtein edit distance 1 (`recieve` ↔ `receive`) |
| **Trigram** | `0.7 × overlap` | character 3-gram overlap, applied only above a `0.5` gate |

Then:

- The per-draft score is the **mean of the best per-query-token scores**.
- A **title match** is boosted **×1.15** (a hit in the name matters more than in the body).
- An exact literal **phrase** match adds a flat **+0.2**.
- Anything below the **score floor `0.45`** is dropped as "no match".

### How the signals are computed

- **Tokenisation** (`DraftTokenizer.tokens(in:)`): Apple's **NaturalLanguage
  `NLTokenizer(unit: .word)`** segments text, then each token is **sub-split on
  camelCase boundaries and separators** (`_ . / - :`) — so `fetchUserProfile` and
  `fetch_user_profile` both yield `fetch`, `user`, `profile` *and* the whole
  identifier. This is what makes code identifiers searchable by their parts.
- **Stemming** (`DraftTokenizer.stem`): Apple's **NaturalLanguage `NLTagger` with
  the `.lemma` scheme** — a real on-device lemmatiser, not a hand-rolled suffix
  chopper. Deliberately skipped for code-identifier-shaped tokens (the lemmatiser
  mangles them); falls back to identity when no lemma exists.
- **Typo** (`DraftTokenizer.isTypoNeighbor`): a hand-written, allocation-free
  **Damerau-Levenshtein ≤ 1** check (substitution, insertion/deletion, adjacent
  transposition) — no DP matrix, gated to tokens ≥4 chars with length diff ≤1.
- **Trigrams** (`DraftTokenizer.trigrams` / `overlap`): true **character 3-grams**
  held in a `Set<String>`; similarity is the **overlap coefficient**
  `|A ∩ B| / min(|A|, |B|)` (not Jaccard) — chosen so a short query fully contained
  in a longer token scores 1.0.
- **Prefilter:** before scoring, any draft sharing **no trigrams** with the query is
  skipped entirely, so the expensive scoring only runs on plausible candidates.

### Why this design, here

- **Model-free & deterministic** — no model to download, version, warm up, or get
  wrong; the same query always ranks the same way, which makes the behaviour
  debuggable and the results explainable signal-by-signal.
- **Instant & light** — pure string math over a personal-scale archive; no embedding
  index to build, persist, or invalidate when a draft changes, and nothing to keep
  in sync as the corpus grows.
- **Private & offline** — your drafts never leave the machine; there is no service to
  be down, rate-limited, or to bill you.
- **Tuned for code, not prose** — sub-word splitting + identity-preserving stemming +
  trigrams handle `camelCase`, `snake_case`, paths, and typos far better than a
  prose-oriented embedding model, which is exactly the content drafts hold.

The native-frameworks point, stated precisely: the linguistic pieces (`NLTokenizer`,
`NLTagger` lemmas) come from Apple's **NaturalLanguage** framework and run fully
on-device — but NaturalLanguage is a *modern* Apple framework (Core ML-era), **not**
a NeXTSTEP-era one. The genuine NeXTSTEP lineage in this app is the editor itself —
**AppKit / Foundation / TextKit** (see below) — descended from NeXT's AppKit. Worth
keeping the two straight when describing it.

### Lexical vs. semantic vs. morphological — and why we chose the middle path

There are three broad ways to find text, and they answer three different questions:

- **Lexical** ("does this *string* appear?") — exact match, substring, keyword,
  inverted index / TF-IDF. Fast and exact, but brittle: it misses typos, inflections
  (`run` vs `running`), reordering, and sub-words (`fetchUser` when you typed
  `user`). It matches *characters*, not *words*.
- **Semantic** ("does this *mean* the same thing?") — embed text into vectors with a
  trained model and rank by vector distance (cosine / nearest-neighbour). Catches
  synonyms and paraphrase that share no characters (`car` ≈ `automobile`). This is the
  current industry default for "agent memory" and RAG.
- **Morphological** ("is this the same *word/form*, allowing for variation?") — work on
  the structure of words: lemmas, sub-word segmentation, character n-grams, edit
  distance. Catches typos, inflections, partial words, and `camelCase`/`snake_case`
  parts — **without a model**. This is what CodeDraft's ensemble is.

**Why so many agents do semantic memory retrieval online.** Conversational/agent
memory is usually a *large, growing, prose* corpus where the user recalls things by
*meaning*, not exact wording ("what did we decide about pricing?"). Embeddings are the
right tool there — and because the embedding models and vector stores are heavy, they
typically live behind a hosted API: you send text up, get vectors/neighbours back.
That trend is sound *for that problem*.

**Why we deliberately don't follow it.** CodeDraft's draft archive is the opposite
problem on almost every axis, so the trade flips:

- **Corpus shape.** It's a *personal* archive of *short, code-heavy* snippets —
  hundreds to a few thousand items — not a sprawling prose knowledge base. Semantic
  retrieval's strength (meaning over a huge prose set) is mostly wasted here, while its
  weakness (mangling identifiers) bites hard. Embedding models are trained on natural
  prose; `fetchUserProfile`, file paths, and `snake_case` are out-of-distribution and
  embed poorly.
- **You recall drafts by *form*, not meaning.** People find a draft by a word or
  fragment they remember of its name/content ("that *fetch user* thing", "the one with
  the typo `recieve`"), which is exactly what morphology nails — and exactly where a
  meaning-vector can *hurt* by ranking a semantically-similar-but-differently-named
  draft above the one you literally typed.
- **Privacy.** Online retrieval ships your drafts to a server. On-device morphology
  never lets them leave the machine — a non-negotiable for a personal scratch store.
- **No index to rot.** Embeddings need a vector index that must be built, persisted,
  and *re-embedded every time a draft changes*; it drifts and goes stale. The
  morphological signals are computed live from current text — nothing to invalidate,
  nothing to migrate when a model version changes.
- **Determinism, latency, cost, availability.** Same query → same ranking, explainable
  signal-by-signal and debuggable; results are instant (pure string math); there's no
  API to be down, rate-limited, slow, or to bill you.

**Morphological over lexical** is the cheap, obvious win: keep lexical's exactness and
speed, but add stem + typo + prefix + trigram so inflections, typos, and sub-words stop
slipping through — all still on-device and model-free.

**Morphological over semantic** is the deliberate, less-obvious call: for a private,
code-heavy, recall-by-fragment store, matching *word form* beats matching *meaning* on
relevance, *and* wins outright on privacy, cost, determinism, and maintenance. We're
not claiming semantic search is worse in general — for large prose memory it's the
right choice. We're claiming it's the wrong fit *here*, and picking the tool that fits
the corpus instead of the one that's trending.

---

## Edit provenance & change markers — TextKit temporary attributes

**Where:** `CodeDraft/Sources/Document Window/Text View/EditorTextView+ChangeMarkers.swift`,
`ChangeTracker.swift`, `LineNumberView.swift`.

Changed lines (AI edits by default; your own edits opt-in) get a gutter bar + inline
highlight you can click to revert. The mechanism:

- Provenance is stored as **`NSLayoutManager` temporary attributes**
  (`addTemporaryAttribute` / `temporaryAttribute(_:atCharacterIndex:…)`), **not** as
  attributes on the `NSTextStorage`. That's the key trick: temp attributes are a
  pure *rendering* layer — they **never enter the undo stack, the autosave, or the
  saved file**, so marking a line can't pollute the document or the diff baseline.
- Markers are **baked at the end of each Claude turn** (`bakeChangeMarkers`) by
  diffing a pre-turn snapshot against the current buffer with Foundation's
  **`CollectionDifference`** (`currentLines.difference(from: baseLines)`); a
  shared-prefix/suffix ratio ≥ 0.5 decides whether a remove+insert pair is a
  *modified* line vs. an unrelated delete + add.
- A whole Claude file-edit is applied as **one** `NSTextView.replace(…actionName:)`
  call → a **single undo entry** ("Claude Edit"), not one-undo-per-keystroke.

**TextKit / AppKit / Foundation here are the real NeXTSTEP-heritage frameworks** —
`NSTextView`, `NSLayoutManager`, `NSDocument`, the responder chain. Temporary
attributes are an NSLayoutManager feature that long predates any ML tooling.

---

## TCC responsibility disclaim — `posix_spawn` + a private symbol

**Where:** `CodeDraft/Sources/Document Window/Inspector/DisclaimedProcess.swift`.

This build runs with the App Sandbox disabled so the AI Chat panel can spawn the
`claude` CLI. macOS attributes any privacy (TCC) request made by a child — or its
descendants — to the **responsible top-level app**, so a tool the CLI runs could make
a dialog appear in CodeDraft's name ("CodeDraft would like to access Apple Music…").

`Foundation.Process` exposes no hook for this, so the launcher drops to **`posix_spawn`**
and sets the **`responsibility_spawnattrs_setdisclaim`** attribute, resolved at runtime
via `dlsym(RTLD_DEFAULT, …)` (trying both the bare and `_np` spellings, best-effort —
if the private symbol is ever unavailable, launch proceeds without it). The child then
becomes its **own** TCC-responsible process, so such requests attribute to the CLI
(never granted → they fail quietly) instead of prompting under the editor's identity.
The type otherwise mirrors only the slice of `Process` the chat uses (the three pipes,
`run`/`waitUntilExit`/`terminationStatus`/`terminate`).

---

## Other notable implementations

- **Content-based language detection** (`DraftLanguageGuesser.guess`,
  `Models/DraftLanguageGuesser.swift`) — a hand-rolled, priority-ordered signal
  cascade over the first 8 KB for ~17 languages; uses `JSONSerialization` as a
  reliable oracle for JSON, otherwise pure `contains`/`hasPrefix` heuristics. No NLP
  model; conservative — returns nil rather than guess wrong. Powers Paste-to-Draft.
- **Office / binary extraction** (`OfficeDocumentReader.swift`,
  `BinaryFileExtractor.swift`) — OOXML (`.docx`/`.xlsx`/`.pptx`) unzipped with
  `/usr/bin/ditto -xk` then parsed with Foundation **`XMLParser`**; legacy OLE via
  `/usr/bin/textutil`; PDF via **`PDFKit.PDFDocument`**; gzip/tar via `/usr/bin/tar`.
  All subprocesses go through `ProcessRunner`.
- **Minimap** (`MinimapView.rebuildOverviewImage`) — walks `NSTextStorage` attribute
  runs to get the per-character `foregroundColor`, collapses to per-line colour runs,
  and renders solid `CGRect` blocks into an offscreen `NSImage`. Row height clamped to
  [1, 4] pt, retina-aware, density-capped (samples every Nth line past 50 000 lines).
- **AI Chat event stream** (`ClaudeService.swift`) — spawns `claude --output-format
  stream-json` via `DisclaimedProcess`, reads stdout with **`FileHandle.bytes.lines`**
  (`AsyncLineSequence`), parses each newline-delimited JSON with `JSONSerialization`,
  and republishes as a typed **`AsyncStream<ClaudeEvent>`** (text deltas, tool
  start/finish, result, usage).
- **Multi-cursor** (`NSTextView+MultiCursor.swift`) — batches all cursor replacements
  inside one `NSTextStorage.beginEditing()`/`endEditing()` pair (single layout pass),
  shifting each range by a running offset so earlier edits don't invalidate later ones.

---

## Correction on record: PRP 27 (semantic memory) is not in this tree

The PRP index in `CLAUDE.md` lists **PRP 27 — Draft Semantic Memory & Auto-Tags
(on-device embeddings as a 4th search signal + auto #tags)** as *Done*. A full source
sweep of the `feat/next` working tree found **no embedding code** — no `NLEmbedding`,
no vector/cosine path, no auto-tag derivation, no lexical-gate hook in the search.

So, as the code actually stands today, **Draft Search is purely the lexical ensemble
described above — there is no semantic/vector signal.** If PRP 27 was built, it lives
on another branch or was never merged here; the `CLAUDE.md` status should be treated
as inaccurate for this tree until that code is located or re-implemented.
