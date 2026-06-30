# PRP-06 — SearchKit: Streaming Find & Replace

| Field | Value |
|---|---|
| **ID** | PRP-06 |
| **Title** | SearchKit — streaming find/replace (literal + regex) over huge files |
| **Module(s)** | `SearchKit` (new). Calls into `BufferKit` (PRP-01) and `EditKit` (PRP-03). |
| **Depends on** | **PRP-01 (BufferKit)** — required. **PRP-03 (EditKit)** — required for replace-all-as-one-undo-step. |
| **Status** | TODO |

---

## 2. Objective

Deliver `SearchKit`: find-and-replace for the editor core. It supports literal and regular-expression
search with case-sensitivity, whole-word, and wrap-around; it reports a live match count and current
position, navigates next/previous (jumping and selecting each match), and can be scoped to the current
selection. Replace handles one-or-all with regex capture-group substitution, applies replace-all as a
**single** EditKit undo step, and previews/counts changes before applying. Crucially, find-all and
replace-all run on a background actor over mmap chunks and **stream** matches via `AsyncStream` so a
≥1 GB file never freezes the UI and navigation works before the scan finishes.

---

## 3. Contract coverage

This PRP fully satisfies `../PRP.md` §5 ("Search — behavior"):

- **Find** — literal AND regex search; case-sensitive toggle; whole-word; wrap-around. → Steps 2, 3, 6, 7, 8.
- **Find feedback** — live match count + current position; next/previous navigation jumps and selects
  each match; scope-to-selection. → Steps 4, 8, 9.
- **Replace** — replace one or all; regex capture-group replacement (`$1` / `\1`); replace-all as a
  single undo step (via EditKit); preview/count before applying. → Steps 10, 11, 12.
- **Scales** — find-all/replace-all on ≥1 GB files without freezing; background actor over mmap chunks;
  results stream via `AsyncStream` as found; navigation works before the full scan finishes. → Steps 5, 6, 7, 9, 11.

Performance targets (`../PRP.md` §7):

- **P7** — find-all of a common term in a 1 GB file: first results < 200 ms, full < 2 s, streaming. → Steps 5, 6, 7; Tests T-P7.
- **P8** — replace-all (10k matches) as one undo step < 500 ms. → Steps 11, 12; Tests T-P8.

Seam left for later layers: `MatchProvider`/`SearchScope` protocols so find-results can drive gutter
markers, the command palette, or multi-file search later — no higher-level logic added here.

---

## 4. Background the executor needs

Assume the executor does not know AppKit, Swift Concurrency internals, or the byte layout of the buffer.
Spell it out.

### 4.1 What BufferKit (PRP-01) gives us

`SearchKit` never reads the file itself — it asks the buffer. From PRP-01 the `DocumentBuffer` actor
exposes (names are fixed by PRP-01; if they differ, adapt the call, not the contract):

- `var byteCount: Int { get async }` — total UTF-8 byte length of the current document content.
- `func bytes(in range: Range<Int>) async -> [UInt8]` — copy a byte slice. For the literal fast path we
  want zero-copy access, so PRP-01 also exposes:
- `func withContiguousBytes<R>(in range: Range<Int>, _ body: (UnsafeRawBufferPointer) throws -> R) async rethrows -> R`
  — calls `body` with a pointer to the requested range. For a clean mmap'd original piece this is the
  mapped memory directly (no copy); for ranges that cross piece boundaries the buffer assembles a small
  contiguous staging copy for just that range. SearchKit only ever requests **chunk-sized** ranges
  (see §4.4), so the staging copy is bounded.
- `func line(forOffset offset: Int) async -> Int` and `func offset(forLine line: Int) async -> Int` —
  via the order-statistic line index, for reporting "match at line N".

**Offsets are UTF-8 byte offsets** (PRP-00 §6). Every match SearchKit produces is a
`Range<Int>` of UTF-8 byte offsets into the buffer. The UI / EditKit converts byte offsets to grapheme
caret steps when it selects — SearchKit stays in byte space end-to-end.

### 4.2 What EditKit (PRP-03) gives us

Replace must be **one** undo step. PRP-03 exposes a batch edit API on the editor's command stack:

- `func applyBatch(_ edits: [Edit], label: String) async throws` where
  `struct Edit { let range: Range<Int>; let replacement: [UInt8] }`. The batch is pushed as a **single**
  coalesced command (one undo/redo). Edits in a batch must be **non-overlapping** and are applied by the
  command in **descending start-offset order** so earlier edits don't shift later offsets. SearchKit
  produces the `[Edit]` list; EditKit owns atomicity and undo.
- After `applyBatch` the buffer content changes, so any in-flight scan offsets are stale — SearchKit
  invalidates its result set on edit (Step 12).

### 4.3 Two search engines, two code paths

| Path | When | Mechanism |
|---|---|---|
| **Literal fast path** | pattern is a plain string, no regex | Boyer–Moore–Horspool / `memmem(3)` over raw mmap bytes. No decoding. Fastest; this is what P7 (1 GB) must hit. |
| **Regex path** | user enabled "regex" OR whole-word/case-insensitive over non-ASCII | `NSRegularExpression` (mature, well-tested capture groups) over **decoded** chunks. Slower; correctness over raw speed. |

Why split: decoding 1 GB to `String` to run a regex is the freeze we are avoiding. A literal term needs
no decoding — we scan bytes directly. Whole-word and ASCII case-insensitivity can stay on the byte path
(see Step 8); only true regex or non-ASCII case-folding needs the decode path.

**`memmem`** is a libc function: `void *memmem(const void *haystack, size_t hlen, const void *needle,
size_t nlen)` — finds the first occurrence of a byte needle in a byte haystack. It is available on macOS.
We call it via the `Darwin` module. Boyer–Moore–Horspool is the fallback / our own implementation when we
need case-folding or want to control restart after a match.

### 4.4 Chunked scanning and the overlap window (the critical detail)

We must not load 1 GB into memory. We scan in **chunks** of `chunkSize` bytes (default 4 MiB). The danger:
**a match that straddles a chunk boundary is missed** if we scan each chunk in isolation. Fix: scan
**overlapping** windows.

- Let `M = maxMatchByteLength` — an upper bound on how many bytes one match can span.
  - Literal path: `M = needle.count` (a literal match is exactly the needle length).
  - Regex path: there is no exact bound, so we cap with `overlap = max(needleHint, 64 KiB)` and document
    that a single match longer than `overlap` is not guaranteed across a boundary (acceptable: such
    matches are pathological for an interactive find). Default `overlap = 64 KiB`.
- Window `k` covers bytes `[k*stride, k*stride + windowLen)` where `windowLen = chunkSize + overlap` and
  `stride = chunkSize`. Consecutive windows overlap by `overlap` bytes.
- **De-dup at the seam:** a match found inside the overlap region of window `k` will also be found at the
  start of window `k+1`. To emit each match exactly once, **only accept a match whose start offset is
  `< (k*stride + chunkSize)`** (i.e. starts in this window's *owned* region, not its trailing overlap).
  The trailing overlap exists solely to let a match that *starts* in the owned region but *ends* past
  `chunkSize` complete. This yields exactly-once emission with full cross-boundary coverage.

```
window k:   [============ owned (chunkSize) ============|== overlap ==]
window k+1:                                    [============ owned ============|== overlap ==]
accept here: start ∈ owned region only ───────^
```

- **UTF-8 boundary safety (regex path):** when decoding a window to `String`, the window edges may split a
  multi-byte UTF-8 sequence. Trim the window to the nearest UTF-8 character boundaries *before* decoding,
  but keep the original byte offset of the trimmed start so match offsets map back exactly (Step 7).

### 4.5 Background actor + AsyncStream

The scan runs inside an `actor SearchEngine` task, never on the main thread. Results are published through
an `AsyncStream<Match>`: the engine yields each `Match` as it is found; the UI/coordinator consumes the
stream and updates the count + lets the user navigate immediately. The scan task is cancellable
(`Task.isCancelled` checked each window) so a new search supersedes an old one cheaply.

```swift
struct Match: Sendable, Equatable {
    let range: Range<Int>          // UTF-8 byte offsets into the buffer
    var groups: [Range<Int>?]      // regex capture-group ranges (group 0 == range); empty for literal
}
```

### 4.6 Known gotchas

- **Empty / zero-width matches** (regex like `^`, `\b`, `a*`): must advance by at least one character to
  avoid an infinite loop. Step 7 handles this.
- **`$` vs `\n` in chunked regex:** anchoring `^`/`$` per chunk is wrong (a chunk start isn't a line
  start). Use `.anchorsMatchLines` only meaningfully and **align chunk windows to line boundaries** for
  the regex path so `^`/`$` semantics hold (Step 7 extends windows to the surrounding `\n`s).
- **Whole-word boundaries across chunks:** a word boundary check needs the byte just before and just
  after the match; because windows carry `overlap` bytes, those neighbors are present except at the very
  document edges (treated as boundaries). Step 8.
- **Selection scope:** scoping to selection just clamps the scan range to the selection's byte range;
  wrap-around then wraps within that sub-range (Step 9).

---

## 5. Files

Create under `Editor/Sources/SearchKit/`:

- `Editor/Sources/SearchKit/SearchQuery.swift` — query value type + options.
- `Editor/Sources/SearchKit/Match.swift` — `Match`, `MatchProvider` seam.
- `Editor/Sources/SearchKit/LiteralScanner.swift` — Boyer–Moore–Horspool / `memmem` byte scan.
- `Editor/Sources/SearchKit/RegexScanner.swift` — `NSRegularExpression` over decoded windows.
- `Editor/Sources/SearchKit/ChunkPlanner.swift` — window math (owned region, overlap, line alignment).
- `Editor/Sources/SearchKit/SearchEngine.swift` — `actor`, owns the scan task + `AsyncStream`.
- `Editor/Sources/SearchKit/MatchCursor.swift` — next/previous/wrap navigation over found matches.
- `Editor/Sources/SearchKit/Replacer.swift` — capture-group template expansion + EditKit batch build.
- `Editor/Sources/SearchKit/SearchSession.swift` — façade tying engine + cursor + replacer together.

Modify:

- `Editor/Package.swift` — add the `SearchKit` library target (deps: `BufferKit`, `EditKit`) and a
  `SearchKitTests` test target.

Create tests under `Editor/Tests/SearchKitTests/` (see §7).

---

## 6. Steps

### Step 1 — Create the module and wire dependencies

**Goal:** `SearchKit` exists as an SPM target depending on `BufferKit` and `EditKit`, and compiles empty.

**Do:**
1. In `Editor/Package.swift`, add a `.target(name: "SearchKit", dependencies: ["BufferKit", "EditKit"])`.
2. Add `.testTarget(name: "SearchKitTests", dependencies: ["SearchKit", "BufferKit", "EditKit"])`.
3. Create `Editor/Sources/SearchKit/SearchQuery.swift` with the `SearchQuery` and `SearchOptions` types.

**Code sketch:**
```swift
// SearchQuery.swift
public struct SearchOptions: Sendable, Equatable {
    public var isRegex = false
    public var caseSensitive = true
    public var wholeWord = false
    public var wrapAround = true
    public var scope: Range<Int>? = nil   // nil == whole document; else byte range (selection)
    public init() {}
}

public struct SearchQuery: Sendable, Equatable {
    public let pattern: String
    public var options: SearchOptions
    public init(_ pattern: String, options: SearchOptions = .init()) {
        self.pattern = pattern; self.options = options
    }
    /// True when the literal byte fast-path can serve this query.
    public var usesLiteralPath: Bool {
        !options.isRegex && (options.caseSensitive || pattern.allSatisfy(\.isASCII))
    }
}
```

**Acceptance check:** `swift build --target SearchKit` succeeds; `swift test --filter SearchKitTests`
runs (0 tests). `SearchQuery("foo").usesLiteralPath == true`; `SearchQuery("foo", options: regexOpts)
.usesLiteralPath == false`.

---

### Step 2 — Define `Match` and the `MatchProvider` seam

**Goal:** A stable result type and an extension seam later layers attach to, with no product logic.

**Do:**
1. Create `Match.swift` with `struct Match` (§4.5).
2. Add `public protocol MatchProvider` exposing a read-only async stream of matches and a current count —
   this is the seam the palette / gutter will later read.

**Code sketch:**
```swift
// Match.swift
public struct Match: Sendable, Equatable {
    public let range: Range<Int>
    public var groups: [Range<Int>?]   // [0] == range; empty for literal matches
    public init(range: Range<Int>, groups: [Range<Int>?] = []) {
        self.range = range; self.groups = groups
    }
}

/// Seam: later layers (gutter markers, palette, multi-file search) consume matches through this.
public protocol MatchProvider: Sendable {
    func stream() -> AsyncStream<Match>   // live, in document order
    var matchCount: Int { get async }     // count found so far
}
```

**Acceptance check:** Code compiles; a unit test constructs a `Match(range: 3..<6)` and asserts
`groups.isEmpty`.

---

### Step 3 — `ChunkPlanner`: window math with overlap & owned-region rule

**Goal:** Deterministic window planning so cross-chunk matches are found and emitted exactly once.

**Do:**
1. Create `ChunkPlanner.swift` with `struct ChunkPlanner`.
2. Implement `windows(totalBytes:scope:overlap:chunkSize:)` returning an array (or lazy sequence) of
   `Window { let index: Int; let start: Int; let len: Int; let ownedEnd: Int }`.
3. `ownedEnd = min(start + chunkSize, scopeEnd)`; `len = min(start + chunkSize + overlap, scopeEnd) - start`.
   Acceptance rule used downstream: **accept a match iff `match.start < window.ownedEnd`.**

**Code sketch:**
```swift
// ChunkPlanner.swift
struct Window: Sendable { let index: Int; let start: Int; let len: Int; let ownedEnd: Int }

struct ChunkPlanner {
    let chunkSize: Int      // default 4 << 20
    let overlap: Int        // literal: needle.count; regex: max(needleHint, 64<<10)

    func windows(totalBytes: Int, scope: Range<Int>?) -> [Window] {
        let lo = scope?.lowerBound ?? 0
        let hi = scope?.upperBound ?? totalBytes
        var out: [Window] = []; var start = lo; var i = 0
        while start < hi {
            let ownedEnd = min(start + chunkSize, hi)
            let end = min(start + chunkSize + overlap, hi)
            out.append(Window(index: i, start: start, len: end - start, ownedEnd: ownedEnd))
            start += chunkSize; i += 1
        }
        return out
    }
}
```

**Acceptance check:** Unit test: with `chunkSize=10, overlap=3, totalBytes=25`, windows are
`{start:0,ownedEnd:10,len:13}`, `{start:10,ownedEnd:20,len:13}`, `{start:20,ownedEnd:25,len:5}`; for every
byte offset `o < 25` exactly one window has `o < ownedEnd && o >= start` within its owned region.

---

### Step 4 — `MatchCursor`: navigation + count + current position over a growing set

**Goal:** Next/previous/wrap navigation and "match N of M" that work while the set is still filling.

**Do:**
1. Create `MatchCursor.swift` with `actor MatchCursor` holding an ordered `[Match]` (in document order;
   the engine appends in order) and a `currentIndex: Int?`.
2. `func append(_ m: Match)` — engine calls this as matches stream in.
3. `func next(wrap: Bool) -> Match?`, `func previous(wrap: Bool) -> Match?` — advance/retreat
   `currentIndex`; wrap to 0 / last when enabled; return the now-current match.
4. `func position() -> (current: Int?, total: Int)` — 1-based current index for "N of M"; `total` is the
   count found **so far** (updates live as scan continues).
5. `func nearest(toOffset:)` — for initializing the cursor at the caret so the first "next" goes forward
   from where the user is.

**Code sketch:**
```swift
actor MatchCursor {
    private var matches: [Match] = []
    private var currentIndex: Int?
    func append(_ m: Match) { matches.append(m) }
    func next(wrap: Bool) -> Match? {
        guard !matches.isEmpty else { return nil }
        let n = (currentIndex ?? -1) + 1
        if n >= matches.count { guard wrap else { return nil }; currentIndex = 0 }
        else { currentIndex = n }
        return matches[currentIndex!]
    }
    func previous(wrap: Bool) -> Match? { /* symmetric */ }
    func position() -> (current: Int?, total: Int) {
        (currentIndex.map { $0 + 1 }, matches.count)
    }
    func nearest(toOffset o: Int) { /* binary search; set currentIndex to first match.start >= o, -1 */ }
}
```

**Acceptance check:** Unit test feeds matches at offsets 5, 20, 40; `next/next/next` lands 5→20→40;
fourth `next(wrap:true)` returns 5; `position()` returns `(1,3)`. Append a 4th match then `position()`
reflects `total:4` without resetting `currentIndex`.

---

### Step 5 — `SearchEngine` actor: scan task + AsyncStream skeleton (path-agnostic)

**Goal:** A cancellable background scan that walks planned windows and yields matches via `AsyncStream`,
dispatching each window to the literal or regex scanner.

**Do:**
1. Create `SearchEngine.swift` with `actor SearchEngine`, holding a weak/owned ref to the `DocumentBuffer`.
2. `func start(_ query: SearchQuery) -> AsyncStream<Match>` — cancels any prior task, builds an
   `AsyncStream`, spawns a `Task` running `scan(query:continuation:)`.
3. `scan`: get `byteCount`; build `ChunkPlanner` (overlap from query: literal → `needleBytes.count`,
   regex → 64 KiB); iterate windows; for each, check `Task.isCancelled`, fetch bytes via
   `buffer.withContiguousBytes(in:)`, call the path scanner, and `continuation.yield(match)` for each
   accepted match. Finish the continuation at the end or on cancel.
4. Track count so `matchCount` (MatchProvider) is queryable.

**Code sketch:**
```swift
actor SearchEngine: MatchProvider {
    private let buffer: DocumentBuffer
    private var task: Task<Void, Never>?
    private(set) var matchCount = 0

    func start(_ q: SearchQuery) -> AsyncStream<Match> {
        task?.cancel()
        return AsyncStream { cont in
            let t = Task { await self.scan(q, cont) }
            self.task = t
            cont.onTermination = { _ in t.cancel() }
        }
    }

    private func scan(_ q: SearchQuery, _ cont: AsyncStream<Match>.Continuation) async {
        matchCount = 0
        let total = await buffer.byteCount
        let needle = Array(q.pattern.utf8)
        let overlap = q.usesLiteralPath ? max(needle.count, 1) : 64 << 10
        let planner = ChunkPlanner(chunkSize: 4 << 20, overlap: overlap)
        for w in planner.windows(totalBytes: total, scope: q.options.scope) {
            if Task.isCancelled { break }
            let found: [Match] = await buffer.withContiguousBytes(in: w.start ..< (w.start + w.len)) { raw in
                q.usesLiteralPath
                    ? LiteralScanner.scan(raw, window: w, needle: needle, options: q.options)
                    : RegexScanner.scan(raw, window: w, query: q)   // see Step 7
            }
            for m in found where m.range.lowerBound < w.ownedEnd {   // owned-region de-dup
                matchCount += 1
                cont.yield(m)
                if Task.isCancelled { break }
            }
        }
        cont.finish()
    }
}
```

**Acceptance check:** With a stub buffer of `"abcXabcXabc"` and literal `"abc"`, consuming the stream
yields matches at byte 0, 4, 8 in order; cancelling mid-stream stops yields (assert via a buffer that
counts `withContiguousBytes` calls).

---

### Step 6 — `LiteralScanner`: Boyer–Moore–Horspool / `memmem` over raw bytes

**Goal:** The literal fast path — scan a window's raw bytes, returning byte-offset matches (P7 driver).

**Do:**
1. Create `LiteralScanner.swift` with `enum LiteralScanner` and a static
   `scan(_ raw: UnsafeRawBufferPointer, window: Window, needle: [UInt8], options: SearchOptions) -> [Match]`.
2. Case-sensitive ASCII/binary: loop calling `memmem` from the last hit + 1 to find **all** occurrences;
   convert each in-window index to an absolute offset `window.start + i`.
3. Case-insensitive ASCII: lower-case-fold both needle and the compared bytes during a Boyer–Moore–Horspool
   match (precompute the bad-character shift table over folded bytes). (True non-ASCII case-insensitivity
   is routed to the regex path by `usesLiteralPath`, so it never reaches here.)
4. Apply whole-word filtering here too if set (delegates to Step 8's boundary test).
5. Return matches with `groups: []` (literal has no capture groups; group 0 is the range itself).

**Code sketch:**
```swift
enum LiteralScanner {
    static func scan(_ raw: UnsafeRawBufferPointer, window: Window,
                     needle: [UInt8], options: SearchOptions) -> [Match] {
        guard !needle.isEmpty else { return [] }
        var out: [Match] = []
        let base = raw.baseAddress!
        if options.caseSensitive {
            var from = 0
            while from + needle.count <= raw.count {
                guard let hit = needle.withUnsafeBytes({ n in
                    memmem(base + from, raw.count - from, n.baseAddress!, needle.count)
                }) else { break }
                let i = base.distance(to: hit)          // index within window
                let abs = window.start + i
                if !options.wholeWord || WordBoundary.isWholeWord(raw, at: i, len: needle.count,
                                                                  window: window) {
                    out.append(Match(range: abs ..< abs + needle.count))
                }
                from = i + 1                              // overlapping-safe restart
            }
        } else {
            out = bmhFolded(raw, window: window, needle: needle, options: options)
        }
        return out
    }
}
```

**Acceptance check:** Unit test on `"aXaXa"` needle `"a"` → offsets 0,2,4. `"aaaa"` needle `"aa"` →
overlapping 0,1,2. Case-insensitive `"FooFOO"` needle `"foo"` → 0,3. A match straddling a window edge
in a two-window plan is emitted exactly once.

---

### Step 7 — `RegexScanner`: `NSRegularExpression` over decoded, line-aligned, UTF-8-safe windows

**Goal:** The regex path with capture groups, correct `^`/`$`, no split UTF-8, no missed cross-chunk
matches, no zero-width infinite loops.

**Do:**
1. Create `RegexScanner.swift`. Build `NSRegularExpression` once per query (cache on `SearchEngine`);
   options: `.caseInsensitive` if `!caseSensitive`, `.anchorsMatchLines` always.
2. For each window, **expand** the byte range outward to the previous `\n` (or scope start) and the next
   `\n` (or scope end) so line anchors are valid; record `decodeStart` = the expanded start byte offset.
3. **Trim** the expanded range to UTF-8 character boundaries (advance start forward past any continuation
   bytes `0x80–0xBF`, retract end back to a boundary), then decode that slice to `String`.
4. Run `enumerateMatches`. Map each `NSRange` (UTF-16 units in the decoded `String`) back to absolute
   **byte** offsets: maintain a UTF-16-index→byte-offset map for the decoded slice (build by walking the
   string once, accumulating `utf8.count` per scalar), then `absoluteByte = decodeStart + byteOffsetOf(utf16Index)`.
5. For each capture group, map its `NSRange` the same way into `groups`. Group 0 is the whole match.
6. **Zero-width guard:** if a match has length 0, advance the search position by one **character** to
   avoid looping.
7. Apply the **owned-region** acceptance (`match.start < window.ownedEnd`) — note the engine also filters,
   but filtering here avoids building `Match`es we'll drop. Whole-word for regex: wrap pattern or post-filter
   via Step 8 (post-filter is simpler and chosen here).

**Code sketch:**
```swift
enum RegexScanner {
    static func scan(_ raw: UnsafeRawBufferPointer, window: Window, query: SearchQuery) -> [Match] {
        let (decodeStart, slice) = decodeUTF8Safe(raw, window: window)   // line-aligned + UTF-8 trimmed
        guard let re = query.compiledRegex else { return [] }
        let s = slice as NSString
        var out: [Match] = []
        let u2b = Utf16ToByteMap(slice)                                  // utf16 index -> byte offset
        re.enumerateMatches(in: slice, range: NSRange(location: 0, length: s.length)) { res, _, _ in
            guard let res else { return }
            func abs(_ r: NSRange) -> Range<Int>? {
                guard r.location != NSNotFound else { return nil }
                let lo = decodeStart + u2b.byte(at: r.location)
                let hi = decodeStart + u2b.byte(at: r.location + r.length)
                return lo ..< hi
            }
            guard let whole = abs(res.range) else { return }
            let groups = (0..<res.numberOfRanges).map { abs(res.range(at: $0)) }
            if !query.options.wholeWord || WordBoundary.isWholeWordString(slice, res.range) {
                out.append(Match(range: whole, groups: groups))
            }
        }
        return out
    }
}
```

**Acceptance check:** Unit tests: pattern `\d+` on `"a12b345"` → `1..<3`, `4..<7`. Capture groups
`(\w)(\d)` on `"a1"` → group1 `0..<1`, group2 `1..<2`. A multi-byte string `"héllo"` with pattern `l+`
returns byte offsets that select exactly `"ll"` when applied to the buffer (proves UTF-8→byte mapping).
Pattern `^x` over a two-window split where `x` is at a line start in window 2 is found once. Pattern `a*`
on `"aaa"` terminates and yields finite matches (zero-width guard).

---

### Step 8 — Whole-word boundary test (shared, cross-chunk safe)

**Goal:** Correct `\b`-style whole-word matching for both paths, valid across chunk seams.

**Do:**
1. Create `WordBoundary` in `Match.swift` or its own file.
2. `isWholeWord(_ raw:at:len:window:)` — a match `[i, i+len)` within a window is whole-word iff the byte
   before (`raw[i-1]`) and the byte after (`raw[i+len]`) are **not** word characters (`[A-Za-z0-9_]`),
   treating document/scope edges as boundaries. Because windows carry `overlap` bytes, the neighbor byte
   is present unless the match is at the very document edge.
3. Provide `isWholeWordString` for the regex path operating on the decoded `String` (use the char before
   and after the `NSRange`).

**Code sketch:**
```swift
enum WordBoundary {
    static func isWordByte(_ b: UInt8) -> Bool {
        (b|0x20) >= 0x61 && (b|0x20) <= 0x7a || (b >= 0x30 && b <= 0x39) || b == 0x5f
    }
    static func isWholeWord(_ raw: UnsafeRawBufferPointer, at i: Int, len: Int, window: Window) -> Bool {
        let beforeOK = i == 0 ? true : !isWordByte(raw[i-1])     // edge-of-window handled by overlap
        let afterIdx = i + len
        let afterOK = afterIdx >= raw.count ? true : !isWordByte(raw[afterIdx])
        return beforeOK && afterOK
    }
}
```

**Acceptance check:** `"cat category"` whole-word `"cat"` → match at 0 only (not inside "category").
`"_cat_"` whole-word `"cat"` → no match (underscore is a word char). A whole-word match straddling a
chunk seam still resolves its neighbor bytes via the overlap and matches/rejects correctly.

---

### Step 9 — `SearchSession` façade: scope, wrap, live count, navigation wiring

**Goal:** One object the UI talks to: run a query, get a live count + position, navigate (selecting each
match), scope to selection, wrap-around.

**Do:**
1. Create `SearchSession.swift` with `actor SearchSession`, owning a `SearchEngine` and a `MatchCursor`.
2. `func find(_ query: SearchQuery, caret: Int) async -> AsyncStream<SearchUpdate>` — starts the engine,
   forwards each `Match` into the cursor, and emits `SearchUpdate { count, current }` so the UI updates
   "N of M" live; initializes the cursor near `caret` via `nearest(toOffset:)`.
3. `func next() async -> Selection?` / `func previous() async -> Selection?` — ask the cursor (honoring
   `options.wrapAround`), return a `Selection` (the match byte range) the UI installs as the current
   selection (the "jumps and selects" behavior). Returns nil when no matches.
4. Scope: pass `options.scope = currentSelectionRange` so the scan and wrap stay inside the selection.
5. Expose `MatchProvider` conformance by delegating to the engine (the seam).

**Code sketch:**
```swift
public struct SearchUpdate: Sendable { public let count: Int; public let current: Int? }
public struct Selection: Sendable, Equatable { public let range: Range<Int> }

public actor SearchSession: MatchProvider {
    private let engine: SearchEngine
    private let cursor = MatchCursor()
    private var wrap = true

    public func find(_ q: SearchQuery, caret: Int) -> AsyncStream<SearchUpdate> {
        wrap = q.options.wrapAround
        let matches = engine.start(q)
        return AsyncStream { cont in
            Task {
                await self.cursor.reset(); await self.cursor.nearest(toOffset: caret)
                for await m in matches {
                    await self.cursor.append(m)
                    let p = await self.cursor.position()
                    cont.yield(SearchUpdate(count: p.total, current: p.current))
                }
                cont.finish()
            }
        }
    }
    public func next() async -> Selection? {
        (await cursor.next(wrap: wrap)).map { Selection(range: $0.range) }
    }
    public func previous() async -> Selection? {
        (await cursor.previous(wrap: wrap)).map { Selection(range: $0.range) }
    }
}
```

**Acceptance check:** Integration test against a small in-memory buffer: `find("ab")` over `"ab_ab_ab"`
streams `count` 1→2→3; `next()` returns selections `0..<2`, `3..<5`, `6..<8`, then wraps to `0..<2`.
Scoped to `3..<8`, count is 2 and navigation stays within scope.

---

### Step 10 — `Replacer`: capture-group template expansion + per-match replacement bytes

**Goal:** Turn a replacement template into the actual replacement bytes for a match, supporting `$1`/`\1`
group refs (regex) and literal escapes.

**Do:**
1. Create `Replacer.swift` with `enum Replacer`.
2. `expand(template:for:in:) -> [UInt8]` — parse the template; for `$0…$9` / `${n}` (and `\1…\9` accepted
   as aliases) substitute the matched group's bytes (read from the buffer via the group's byte range);
   `$$`/`\$` → literal `$`; `\n`,`\t` → newline/tab; everything else literal. For literal (non-regex)
   replace, the template is used verbatim (no group expansion) except `\n`/`\t` escapes.
3. Group bytes come from the buffer: `await buffer.bytes(in: groupRange)`.
4. Out-of-range group ref (e.g. `$3` when only 2 groups) expands to empty (document this).

**Code sketch:**
```swift
enum Replacer {
    /// Build the replacement bytes for one match. `groupBytes[i]` is the captured bytes for group i.
    static func expand(template: String, isRegex: Bool, groupBytes: [[UInt8]]) -> [UInt8] {
        guard isRegex else { return expandEscapesOnly(template) }
        var out: [UInt8] = []; var it = template.unicodeScalars.makeIterator()
        var pending = Array(template.unicodeScalars)
        var i = 0
        while i < pending.count {
            let c = pending[i]
            if (c == "$" || c == "\\"), i+1 < pending.count, pending[i+1].properties.numericType != nil {
                let n = Int(String(pending[i+1]))!         // simple single-digit; ${nn} handled separately
                if n < groupBytes.count { out += groupBytes[n] }
                i += 2; continue
            }
            // handle $$ / \$ / \n / \t ... then default: append utf8 of c
            i += 1
        }
        return out
    }
}
```

**Acceptance check:** Unit tests: template `"[$1]"` with group1 bytes `"x"` → `"[x]"`. `\1` alias works.
`"$$"` → `"$"`. `"\n"` → newline byte. Out-of-range `$5` → empty. Literal mode: `"a$1b"` → verbatim
`"a$1b"` (no expansion).

---

### Step 11 — Replace-all: preview/count, then a single EditKit batch (P8)

**Goal:** Replace-all that previews/counts before applying and applies as **one** undo step under 500 ms
for 10k matches.

**Do:**
1. In `SearchSession`, `func previewReplaceAll(_ q: SearchQuery, template: String) async -> ReplacePreview`
   — runs (or reuses) the scan to completion, building `[Edit]` (each `Edit(range: match.range,
   replacement: Replacer.expand(...))`) and a count + sample diffs, **without applying**.
2. `ReplacePreview { let count: Int; let edits: [Edit]; let sample: [(Range<Int>, String)] }` — UI shows
   "Replace N occurrences?" and a few examples.
3. `func applyReplaceAll(_ preview: ReplacePreview) async throws` — sort `edits` by descending start,
   verify non-overlap (matches in document order are inherently non-overlapping for non-zero-width;
   guard against zero-width adjacency), then call `EditKit.applyBatch(edits, label: "Replace All")` — a
   **single** coalesced undo command.
4. `func replaceOne(at match: Match, template:) async throws` — single `applyBatch` of one edit, label
   "Replace", also one undo step; then advance the cursor to the next match.

**Code sketch:**
```swift
public struct ReplacePreview: Sendable {
    public let count: Int
    public let edits: [Edit]                       // EditKit.Edit
    public let sample: [(Range<Int>, String)]
}

extension SearchSession {
    public func previewReplaceAll(_ q: SearchQuery, template: String) async -> ReplacePreview {
        var edits: [Edit] = []; var sample: [(Range<Int>, String)] = []
        for await m in engine.start(q) {
            let gb = await groupBytes(for: m)      // [] for literal
            let rep = Replacer.expand(template: template, isRegex: q.options.isRegex, groupBytes: gb)
            edits.append(Edit(range: m.range, replacement: rep))
            if sample.count < 5 { sample.append((m.range, String(decoding: rep, as: UTF8.self))) }
        }
        return ReplacePreview(count: edits.count, edits: edits, sample: sample)
    }

    public func applyReplaceAll(_ p: ReplacePreview) async throws {
        let ordered = p.edits.sorted { $0.range.lowerBound > $1.range.lowerBound } // descending
        try await editKit.applyBatch(ordered, label: "Replace All")               // ONE undo step
    }
}
```

**Acceptance check:** Functional: replace-all `"x"`→`"yy"` over `"x_x_x"` yields `"yy_yy_yy"`; a single
EditKit `undo()` restores `"x_x_x"` exactly (proves one undo step). Regex `(\w+)@`→`$1#` over
`"a@ b@"` → `"a# b#"`. Preview returns `count == 3` and ≤5 samples **before** any buffer change.

---

### Step 12 — Invalidate on edit; final P7/P8 perf harness hooks

**Goal:** Keep results correct after edits, and expose the hooks the perf tests assert on.

**Do:**
1. `SearchSession` subscribes to EditKit's "did apply edit" notification (a seam PRP-03 provides) and on
   any edit not originating from its own replace, cancels the engine and clears the cursor (offsets are
   stale). Replace-all/one re-run or clear the session afterwards.
2. Add a `metrics` hook: the engine records `firstMatchAt` (time of first yield) and `finishedAt` so the
   perf test can assert P7 (< 200 ms first, < 2 s full) without instrumenting the test itself.
3. Document the seam: `SearchSession` conforms to `MatchProvider`; later layers read `stream()` for gutter
   markers / palette — no product logic added.

**Code sketch:**
```swift
extension SearchEngine {
    struct Metrics: Sendable { var firstMatchAt: DispatchTime?; var finishedAt: DispatchTime? }
    // set firstMatchAt on first yield, finishedAt in cont.finish()
}
```

**Acceptance check:** After `find`, applying an unrelated EditKit edit cancels the stream and
`matchCount` resets. Metrics expose non-nil `firstMatchAt` < `finishedAt`. P7/P8 tests (below) read these.

---

## 7. Tests

Create under `Editor/Tests/SearchKitTests/`. One `XCTestCase` per type under test (PRP-00 §6).

- `ChunkPlannerTests.swift` — window math; owned-region partition covers every offset exactly once
  (Step 3 acceptance).
- `LiteralScannerTests.swift` — all-occurrences, overlapping needles, case-insensitive ASCII fold,
  whole-word, **cross-window match emitted exactly once** (Step 6, 8).
- `RegexScannerTests.swift` — `\d+`, capture groups, UTF-8 byte mapping on `"héllo"`, `^/$` across a
  two-window split, zero-width `a*` termination (Step 7).
- `WordBoundaryTests.swift` — `cat`/`category`/`_cat_`; seam-straddling boundary (Step 8).
- `MatchCursorTests.swift` — next/previous/wrap, live `position()` with `total` growing (Step 4).
- `SearchSessionTests.swift` — streaming count, navigation selections, scope-to-selection, wrap (Step 9).
- `ReplacerTests.swift` — `$1`/`\1`, `$$`, escapes, out-of-range group, literal verbatim (Step 10).
- `ReplaceAllTests.swift` — replace-all correctness + **single undo restores original** + preview count
  before apply + regex group replacement (Step 11).
- `InvalidationTests.swift` — edit cancels in-flight scan and clears results (Step 12).
- `SearchPerfTests.swift` — **P7 / P8 perf assertions** against the reference corpus
  (`Editor/Bench/corpus/huge.log`, PRP-00 §8):
  - **T-P7:** find-all of a common literal term in `huge.log` (1 GB): assert `firstMatchAt < 200 ms`,
    `finishedAt < 2 s`, and that matches arrive incrementally (count > 0 well before finish). Skip
    gracefully (`XCTSkip`) if the corpus file is absent so CI without the 1 GB file still passes.
  - **T-P8:** generate a buffer with 10k occurrences; `previewReplaceAll` + `applyReplaceAll` completes
    `< 500 ms`; one `undo()` restores; assert it is exactly one undo command on the EditKit stack.

Use a lightweight in-memory `DocumentBuffer` test double for functional tests (real BufferKit for perf).

---

## 8. Definition of done

- [ ] `SearchKit` target builds under Swift 6 strict concurrency with no warnings; `swift test
  --filter SearchKitTests` is green.
- [ ] Find supports literal AND regex, case-sensitive toggle, whole-word, wrap-around (`../PRP.md` §5).
- [ ] Live match count + "N of M" current position update as the scan streams; next/previous jump and
  **select** each match; search scopes to current selection.
- [ ] Replace-one and replace-all work; regex capture-group replacement (`$1`/`\1`) works; replace-all
  previews/counts before applying.
- [ ] Replace-all and replace-one each land as a **single** EditKit undo step (verified by one `undo()`
  restoring the original).
- [ ] Find-all/replace-all run on a background actor over mmap chunks, stream via `AsyncStream`, and
  navigation works before the full scan finishes; UI never blocks.
- [ ] Cross-chunk matches are found (overlap window) and emitted exactly once (owned-region rule); regex
  windows are UTF-8-safe and line-aligned for `^`/`$`.
- [ ] Byte offsets map back to selections correctly, including in multi-byte text.
- [ ] **P7** asserted (first < 200 ms, full < 2 s, streaming) and **P8** asserted (10k matches one undo
  step < 500 ms) by `SearchPerfTests`.
- [ ] `MatchProvider` seam present and documented; no higher-level product logic in the module.

---

## 9. Manual verification

Run from the repo root (`Editor/`):

1. **Build + unit tests:**
   ```
   swift build --target SearchKit
   swift test --filter SearchKitTests
   ```
   Proof: build succeeds; all non-perf tests pass.

2. **Streaming + P7 on the 1 GB corpus** (requires `Editor/Bench/corpus/huge.log` from PRP-01):
   ```
   swift test --filter SearchPerfTests/testP7_findAll_1GB
   ```
   Proof: printed `firstMatchAt` < 200 ms, `finishedAt` < 2 s, and an intermediate count line showing
   matches arriving before finish (streaming). If `huge.log` is missing the test prints an `XCTSkip`.

3. **P8 replace-all single undo:**
   ```
   swift test --filter ReplaceAllTests SearchPerfTests/testP8_replaceAll_10k
   ```
   Proof: replace-all of 10k matches completes < 500 ms; a single `undo()` restores the original buffer
   bytes (asserted equal); the EditKit stack shows exactly one command added.

4. **Cross-chunk correctness (sanity):**
   ```
   swift test --filter "LiteralScannerTests/testCrossWindowEmittedOnce RegexScannerTests/testAnchorAcrossWindow"
   ```
   Proof: a match placed exactly on a chunk boundary is found exactly once on both paths.
