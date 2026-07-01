# CoreNG Performance Log — Huge Files

Running log of performance work on opening/viewing very large files (100 MB – multi-GB).
Newest entries first. Each entry: **problem → technique studied → what changed → measured result.**

## Architecture (how huge files are handled)

- **Memory-mapped** original bytes (`Data(contentsOf:, .mappedIfSafe)`) — the file is never
  slurped into RAM; the OS demand-pages it. A 3.2 GB file uses ~0 RAM at open.
- **Piece-table** (`BufferKit`) over the mmap'd backing; edits go to a small "add" buffer.
- **Two rendering tiers** (`SurfaceRouter`): small files → `RichTextSurface` (NSTextView, full
  syntax highlighting); large files → `ViewportSurface` (`RenderKit` `DocumentView`, draws only
  the visible lines, streams from the buffer).
- **Sparse line index** on the backing: `memchr` (SIMD) newline scanning + one checkpoint per
  2048 lines (<1 MB even for 100 GB). Line↔offset lookups jump to the nearest checkpoint then a
  bounded scan — **O(log C + stride)**, never a whole-file copy.

Prior art studied: `less` (never counts all lines upfront; streams pages lazily), `vim`
(loads whole file — the anti-pattern to avoid), `mmap` demand paging, rope/piece-table viewers,
Rust `large-text-viewer` (mmap + memchr + sparse `LineIndexer`).
Sources: less FAQ / greenwoodsoftware, Baeldung "Vim large files", acejarvis/large-text-viewer.

---

## 2026-07-01 — Instant open for multi-GB files (incremental indexing)

**Problem.** Opening a 3.2 GB SQL dump was not smooth — an empty window for many seconds.

**Root causes.**
1. `startIndexing()` ran a **full synchronous `memchr` scan** of the whole file on the buffer
   actor. `DocumentView.updateFrameSize()` does `await buffer.lineCount`, which queued **behind**
   that scan (actors serialize) → first paint waited for the entire file to be scanned.
2. Line navigation needed the piece-tree's newline count to be *finalized* (end of full scan),
   so nothing rendered until indexing completed.
3. Bug found while probing: at open the line-count estimate was **1**, so `read(lineRange: 0..<40)`
   saw `40 < 1 == false` and read to EOF — **22.6 s reading the whole 3.2 GB** as "40 lines".

**Technique (the `less` model).** Instant top + background incremental index + estimated total
that refines; answer line-nav directly from the mmap'd backing so it works with a *partial* index.

**Changes.**
- `OriginalBacking.indexChunk(maxBytes:)` — resumable chunked scan (`indexedBytes` cursor);
  `estimatedLineCount` extrapolates from avg line length seen so far.
- `DocumentBuffer`: **direct-backing mode** for a single unedited original piece — `lineCount`,
  `byteOffset(ofLine:)`, `lineColumn`, `read(lineRange:)` route straight to the backing's sparse
  index. Indexing is now `incrementalIndex()`: 32 MB chunks with `await Task.yield()` between them
  (actor stays responsive; reads interleave), publishing progress per chunk. First edit finalizes
  the index and leaves direct mode (piece-tree path).
- **Seed at open**: `init(url:)` scans the first 4 MB synchronously (sub-ms) so the estimate and
  top-of-file lookups are correct *immediately* (fixes the read-to-EOF bug).
- `ViewportSurface` observes `buffer.progress()` → `DocumentRenderView.refreshLineCount()` so the
  scrollbar grows as background indexing refines the count.

**Measured (3.2 GB / 13.9 M lines).**
| | before | after |
|---|---|---|
| open (mmap + seed) | — | **1.1 ms** |
| read top 40 lines | 22,583 ms (read whole file) | **0.1 ms** |
| `lineColumn` near top | — | **0.01 ms** |
| line-count at open | 1 (then blocked full scan) | **estimate 134 k, instant** (→ exact 13.9 M in bg) |
| full index (background, non-blocking) | blocked first paint | ~2–11 s (cold), yields throughout |

**Known follow-ups.** The open estimate can be ~100× off when the file head (short schema lines)
isn't representative of the body (long INSERTs); it self-corrects as indexing runs. Could sample
head+middle+tail for a better initial estimate. Jumping (scrollbar) far into a not-yet-indexed
region triggers a bounded forward scan of that gap (same as `less`).

---

## 2026-07-01 — No whole-piece copies in line/range ops (earlier)

**Problem.** 231 MB file opened slowly and scrolled "15 lines at a time".
**Root cause.** `byteOffset(ofLine:)` and `readRange` materialized the entire piece
(`Array(data[wholePiece])`) — and the viewport calls them per visible line. ~GBs copied per screen.
**Change.** `memchr` newline scanning + sparse checkpoint index; line lookups and range reads
touch only the needed slice.
**Measured (231 MB / 1 M lines):** index 73 ms (was seconds), `byteOffset(ofLine:)` ~45 µs at
line 1 M (was hundreds of ms), read 40 lines near EOF 0.21 ms (was 66 ms).

---

## Readability (viewport tier)

- Background = active theme background (`#121212`), matching the window + small-file editor.
- Line spacing 1.45×, text vertically centered in the line box.
- Font: shared with the editor via `EditorFontStore`; ⌘+/⌘−/⌘0 and ⌘-scroll resize live.
- Glyph AA: grayscale (`setShouldSmoothFonts(false)`) + subpixel positioning for crisp mono text.
- Syntax highlighting is intentionally **off** in the huge-file tier (was laggy, low value).
