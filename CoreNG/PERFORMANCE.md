# CoreNG Performance Log — Huge Files

Running log of performance work on opening/viewing very large files (100 MB – multi-GB).
Newest entries first. Each entry: **problem → technique studied → what changed → measured result.**

## 2026-07-02 — Overlapping/garbled text on a 3.2 GB file (coordinate compression bug)

**Problem.** The 3.2 GB / 13.9M-line file opened and scrolled smoothly (prior fixes), but text
rendered as dense, garbled vertical striping — confirmed via copy/paste that the underlying text
was fine; only the on-screen *positions* were wrong.

**Root cause.** `ViewportMetrics.frameY(forLine:scrollScale:)` compresses the spacing *between*
lines by `scrollScale` so a multi-GB file's total virtual height still fits the ~10M-point CALayer
cap (`maxLayerHeight`) — correct for the scrollbar's notion of where a line sits, but every draw
site (`DocumentView.drawBody`, `drawSelection`, `caretRect`, `GutterView`) was using that same
*compressed* position as the line's on-screen Y, while still drawing each line's glyphs at the
**full, uncompressed `lineHeight`**. At this file's `scrollScale ≈ 37.6`, consecutive lines sat
only `lineHeight/37.6` apart on screen (≈0.6pt) while each was drawn ~23pt tall — so ~37 lines
visually stacked on the same pixels. This is a pre-existing property of the compressed-scrollbar
scheme (not introduced this session) — it only needed a file large enough (`scrollScale > 1`,
roughly >370K lines at this line height) to become visible, and this file's compression is
extreme enough to make it severe.

**Fix — `DocumentView.localY(forLine:)`:** anchor the small on-screen window (the ~30–90 lines in
`currentVisible`) to the *compressed* position of its first line, then step by the **natural**
(uncompressed) `lineHeight` for lines within that window. Mathematically identical to the old
`frameY` when `scrollScale == 1` (small/medium files — anchor offset is always 0), so there is no
behavior change for any file below the compression threshold; only the huge-file case is
corrected. Replaced every per-line draw/hit-test call site (`drawBody`, `drawSelection`,
`caretRect`, `rect(forLines:)`, `invalidateSelectionChange`, `byteOffset(forPoint:)` via a new
`line(atLocalY:)`, and `GutterView`'s line-number draw) to use it instead of raw `frameY`.

**Two follow-up regressions found and fixed while verifying (both via a `ViewportLayoutTests`
harness that drives `DocumentView` headlessly at the file's real `lineCount`/`scrollScale` —
no screen automation needed):**
1. *Runaway jump.* `localY` naively extrapolating natural spacing across millions of lines (e.g.
   right after Cmd+End, before the view has scrolled) produced Y ≈ 376,500,000 — wildly outside
   the real ~10M-point frame, so `scrollToVisible` had nothing valid to act on and the view never
   moved. Fixed by falling back to the compressed `frameY` estimate whenever the target line is
   more than `localWindowMargin` (1000) lines from the currently-loaded window — enough to get a
   distant jump roughly on-screen and trigger a reload; once `currentVisible` catches up, precise
   local spacing takes over.
2. *Fell short of the true end.* Bounding `visibleLineRange`/`lineRange(intersecting:)` to a
   natural-height row count (needed so `ensureVisibleLinesLoaded` doesn't fetch scrollScale× too
   many lines) meant that even scrolled all the way to the bottom, the computed window landed
   ~1,100+ lines short of the file's actual last line — an inherent side effect of compression: the
   clip view can only scroll until its bottom edge reaches the document's capped height, so its top
   edge is a whole screen short of that edge, and at high compression that missing screen
   represents far more real lines than fit legibly. Fixed with a boundary special case in
   `ViewportMetrics.naturalRange`: when scrolled to the very bottom (`maxY >= totalHeight - 1`),
   anchor the window backward from `lineCount` instead of forward from the undershooting estimate.
   This then exposed a THIRD wrinkle — anchoring `localY` forward from that bottom-aligned window's
   *start* line made the natural-height block overshoot the frame's bottom edge by ~935pt (pushing
   the last ~40 lines below the document view's own bounds, i.e. never drawn) — fixed by anchoring
   `localY` backward from the frame's bottom edge specifically when `currentVisible` reaches
   `cachedLineCount`.

**Verification.** `ViewportLayoutTests.test_localY_neverOverlaps_atExtremeCompression` (consecutive
lines exactly one `lineHeight` apart at `scrollScale≈32`) and
`test_endOfHugeDocument_scrollsAndReachesTrueLastLine` (Cmd+End-equivalent jump stays within the
capped frame; the bottom-scrolled window reaches the true last line) — both new, both pass. Full
RenderKit suite (109 tests) + BufferKit suite (33 tests) pass, no regressions. Visually confirmed
on the real 3.2 GB file: scrolled to the true end (gutter `13944720`–`13944739`, caret status
`Ln 13944740`), text is evenly spaced and fully legible.

Sources for the general technique (anchor a small natural-scale window within a compressed
scrollbar coordinate space) — this is the same idea recommended for virtualized/huge-content views
generally: render only what's on screen at true scale, and use a *separate*, coarser coordinate
system purely for the scrollbar/thumb position. See the "virtualized viewport" and "lazy indexing"
rows in the Techniques & sources table below.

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

## Techniques & sources

Each trick, why it helps, and where it's documented / who does it:

| Technique | What / why | Source |
|---|---|---|
| **Memory-mapped file (`mmap`, demand paging)** | Map the file into the address space; the OS pages it in on access and evicts under pressure. Open uses ~0 RAM regardless of size; a 3.2 GB file never lives in RAM. | mmap demand paging — <https://en.wikipedia.org/wiki/Mmap> · <https://en.wikipedia.org/wiki/Memory-mapped_file> · macOS `man 2 mmap` |
| **`memchr` (SIMD) newline scan** | libc's `memchr` scans for `\n` using vectorized word-at-a-time / SIMD — ~50–100× a per-byte Swift loop over `Data`. Used for counting + the bounded line scans. | glibc `memchr` is word-parallel; Rust `memchr` crate docs (SIMD) — <https://docs.rs/memchr> · zero-copy parsing w/ memchr — <https://oneuptime.com/blog/post/2026-01-25-parse-large-files-zero-copy-rust/view> |
| **Sparse checkpoint line index (`LineIndexer`)** | Store the byte offset of every Nth line (here every 2048). Line↔offset = binary-search the checkpoints then a bounded ≤N-line scan → O(log C + stride). <1 MB index even for 100 GB. | Rust `large-text-viewer` — hybrid full/sparse LineIndexer — <https://github.com/acejarvis/large-text-viewer> |
| **Lazy / incremental indexing (the `less` model)** | Never scan the whole file before showing anything. Render the top instantly; index the rest in the background; report an estimated line count that refines. `vim`, by contrast, loads the whole file — the anti-pattern. | `less` streams pages, doesn't pre-count — <https://www.greenwoodsoftware.com/less/faq.html> · <https://man7.org/linux/man-pages/man1/less.1.html> · Vim large-file caveats — <https://www.baeldung.com/linux/vim-large-files-performance> |
| **Piece table over the mmap'd bytes** | Original bytes stay in the read-only mmap; edits append to a small "add" buffer and are stitched by an AVL/piece tree. No large copies on edit; the huge original is never duplicated. | VS Code text-buffer reimplementation (piece tree) — <https://code.visualstudio.com/blogs/2018/03/23/text-buffer-reimplementation> |
| **Virtualized viewport (windowed rendering)** | Draw only the visible lines; fetch them on demand and evict lines that scroll far off-screen (`lineCache`/`lineStartOffsets`). Cost is O(screen), not O(file). | Standard virtual-scrolling; same idea as `less` paging (above). |
| **macOS font smoothing (stem darkening)** | On dark backgrounds, grayscale AA alone renders light text too thin; Core Graphics "font smoothing" darkens stems / gamma-adjusts for legibility. `setShouldSmoothFonts(true)` + subpixel positioning. (Subpixel/ClearType AA was removed in macOS Mojave.) | CGContext `setShouldSmoothFonts` / `setShouldSubpixelPositionFonts` (Core Graphics); macOS dropped subpixel AA in 10.14. |

---

## 2026-07-01 — Viewport text was "awful" (washed-out + thin)

**Problem.** 3.2 GB file was almost smooth but rendered badly.

**Root causes.**
1. The active themes set `.other` = `#b8ccb8` (a muted gray-green). Because the viewport is
   monochrome (no syntax colours), *every* character used that low-contrast tint on `#121212`
   → washed-out.
2. `setShouldSmoothFonts(false)` — on a dark background, grayscale AA without stem-darkening
   renders light text thin/undersmoothed.

**Change.**
- Viewport base text = a **high-contrast colour derived from the background luminance**
  (near-white on dark, near-black on light), not the theme's stylised `.other`.
- Enable **font smoothing** + subpixel positioning (see Techniques table) to match AppKit legibility.

**Result.** Crisp near-white monospaced text on the theme background; matches the small-file editor.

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
