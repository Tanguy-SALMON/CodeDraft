# PRP-01 — Document Buffer (BufferKit) + Bench Harness

## 1. Header

| Field | Value |
|---|---|
| **ID** | PRP-01 |
| **Title** | Document Buffer: mmap backing + piece table + line index + `DocumentBuffer` actor, and the Bench harness |
| **Module(s)** | `BufferKit` (new), `Bench` (new), `Editor/Package.swift` (new) |
| **Depends on** | Nothing. This is the foundation PRP — it creates the SPM package skeleton every later PRP builds on. |
| **Status** | TODO |

---

## 2. Objective

Deliver the editor's storage foundation: a Swift `actor` `DocumentBuffer` that opens a file by
**mmap** (so a 1 GB file opens without reading 1 GB), stores edits in a **piece table** over the
mmap'd "original" backing plus an append-only "add" buffer (so inserts/deletes are cheap on huge
files), and maintains an **order-statistic B-tree of line-start offsets** for O(log n) line↔byte
conversion. It also delivers the **Bench** harness: a reference-corpus generator (PRP-00 §8) and a
time/memory measurement runner that asserts against the §7 performance targets. This PRP also
creates the `Editor/` SPM package and folder layout (PRP-00 §3) that all later PRPs extend.

---

## 3. Contract coverage

This PRP satisfies the **buffer-level** parts of the `../PRP.md` contract:

- **§2 Text engine — buffer level:**
  - "Typing feels instant … including in very large files and on lines that are extremely long" —
    the piece table gives O(log n) insert/delete with no byte movement (asserted by **P3, P8**).
  - "Never blocks … long work happens without locking the UI" — `DocumentBuffer` is an `actor`;
    all large reads are `async` (PRP-00 §6). Caret/render/edit layers live in later PRPs; this PRP
    provides the non-blocking storage they call.
  - Byte↔line↔column↔grapheme conversion primitives that "one visible character = one caret step"
    (PRP-00 §6) is built on (the grapheme-step helpers here; UI movement lives in PRP-02/03).
- **§3 Files — "open anything", size:**
  - "Open anything … any size (multi-GB) … Opening never freezes" — `open(url:)` mmaps and indexes
    lines incrementally (asserted by **P2**).
  - (Encoding detection, line-ending conversion UI, atomic save, FS watch are **PRP-04**. This PRP
    normalizes only the *internal* line model to byte offsets and exposes raw bytes; it does not
    transcode.)
- **§7 Performance targets asserted here:**
  - **P2** — Open 1 GB file: < 1 s to usable, full nav < 3 s.
  - **P3** — Typing latency at 1,000,000 lines loaded: < 8 ms per `insert`/`delete`.
  - **P8** — Replace-all primitive (10k edits) applied as one batch: < 500 ms.
  - **P9** — Memory while a 1 GB file is open: ≤ 1.5× file size resident.

Targets **P1, P4–P7, P10–P12** are claimed by later PRPs but their measurement *runner* is built
here so those PRPs only add assertions.

---

## 4. Background the executor needs

Assume you do **not** know mmap, piece tables, or SPM. Read this section fully before Step 1.

### 4.1 Swift Package Manager (SPM)

- A **package** is a folder with a `Package.swift` manifest at its root. It declares **targets**
  (a target is one module = one folder under `Sources/`) and **test targets** (under `Tests/`).
- `swift build` compiles; `swift test` runs the test targets; `swift run <executable>` runs an
  executable target. We use these from the command line for the Bench harness and tests.
- Strict concurrency: set the Swift tools version to `6.0` and enable `StrictConcurrency`. This
  makes the compiler enforce that anything crossing an actor boundary is `Sendable`.

### 4.2 mmap (memory-mapped files)

- `mmap(2)` maps a file's bytes into the process's virtual address space. The OS pages bytes in
  **lazily** — touching byte N faults in only the page containing N. So a 1 GB file "opens"
  instantly and resident memory stays small until you actually read regions (**P9**).
- Two ways to do it in Swift:
  1. **Foundation** — `Data(contentsOf: url, options: .mappedIfSafe)`. `.mappedIfSafe` mmaps the
     file when the platform deems it safe; `Data` then indexes into it like a byte array. Simplest;
     use this as the default path.
  2. **Raw POSIX** — `open(2)` → `fstat(2)` for size → `mmap(_:_:PROT_READ:MAP_PRIVATE:fd:0)`.
     More control; needed only if `Data` mapping proves insufficient. Wrap the pointer in
     `UnsafeRawBufferPointer` and `munmap` on deinit.
- **Gotcha:** never assume the whole file is resident. Reading the full file to count lines would
  defeat mmap. We count lines by scanning for `\n` page by page on a background `Task` and report
  progress — the file is "usable" as soon as the first chunk is indexed (**P2**).
- **Gotcha:** mapped `Data` must outlive every pointer into it. The original backing is immutable
  for the buffer's lifetime — we never mutate mapped bytes; edits go to the add buffer.

### 4.3 Piece table

A piece table never moves original bytes. It keeps:

- Two byte stores: **original** (the mmap'd file, read-only) and **add** (an append-only
  `[UInt8]`, grows as the user inserts/pastes).
- An ordered list of **pieces**. Each piece is `(source: .original | .add, start: Int, length: Int)`.
  Concatenating every piece's bytes in order = the current document bytes.

Operations:

- **Read range [a, b):** walk pieces, accumulating lengths, copy the overlapping sub-ranges from
  the right source. O(pieces touched).
- **Insert bytes at offset o:** append bytes to `add`, find the piece containing o, split it into
  `[left]`, `[new add piece]`, `[right]`. O(pieces) naive — we keep pieces in a balanced tree so
  it's O(log n) (see 4.4; we reuse the same order-statistic tree keyed by cumulative byte length).
- **Delete range [a, b):** trim/remove the pieces covering the range; may split end pieces.

For huge files the win is: an insert touches a couple of pieces, never the gigabyte of original
bytes (**P3, P8**).

### 4.4 Order-statistic tree (the shared index)

We need O(log n) for **two** sums: cumulative **bytes** (to find the piece at byte offset o) and
cumulative **line-starts** (to map line N ↔ byte offset). Implement **one** balanced BST node type
augmented with subtree aggregates, and use it twice:

- **Piece tree:** nodes = pieces, augmented with `subtreeByteCount` and `subtreeNewlineCount`
  (newlines in that piece's bytes). This lets `pieceContaining(byteOffset:)` and
  `byteOffset(ofLine:)` both run in O(log n), and edits update aggregates on the way up.
- Because a piece carries its own newline count, the **line index is derivable from the piece
  tree itself** — we do not maintain a second tree. (PRP-00 §2 says "order-statistic B-tree of
  line-start offsets"; we satisfy the *contract* — O(log n) line↔offset — with newline-augmented
  pieces, which is the standard, simpler equivalent. This is an allowed implementation choice, not
  an override of PRP-00.)

Use a **weight-balanced / AVL** BST (any self-balancing scheme). Keep it a plain Swift `struct`
node held by reference via a `final class Node` to allow parent pointers, OR an array-backed tree.
Pick AVL with class nodes — easiest to get correct.

Augmented fields per node (covering its own piece + both subtrees):

```
subtreeBytes    = left.subtreeBytes + piece.length + right.subtreeBytes
subtreeNewlines = left.subtreeNewlines + piece.newlineCount + right.subtreeNewlines
height          = 1 + max(left.height, right.height)
```

`piece.newlineCount` is computed once when the piece is created by scanning its byte slice for
`0x0A`. (Internal model is LF — PRP-00 §2 "normalize to LF internally." This PRP does **not**
transcode CRLF→LF; FileKit/PRP-04 owns transcoding. Here we count `\n` only; a lone `\r` is not a
line break in the internal model. PRP-04 will feed already-normalized bytes for the editable path.)

### 4.5 Byte ↔ line/column ↔ grapheme

- **Offsets are UTF-8 byte offsets** (PRP-00 §6).
- **line/column:** line = number of `\n` before the offset (0-based internally, expose 1-based at
  the edge). column = bytes since the previous `\n`. Use the piece tree's newline aggregate.
- **grapheme steps:** "one visible character = one caret step" means moving the caret advances by a
  Swift `Character` (extended grapheme cluster). To move from byte offset o by ±k graphemes, read a
  small window around o, decode it to a `String`, and walk `String.Index` by `Character`. The
  buffer exposes a primitive `graphemeStep(from:by:)` that the UI layers (PRP-02/03) call; the
  buffer never decides caret policy, just provides the conversion.
- **Gotcha:** a grapheme cluster (emoji + ZWJ + skin tone, or `é` as `e`+combining accent) can be
  many UTF-8 bytes. Never step by `UInt8` or `UnicodeScalar`.

### 4.6 Measuring time & memory

- **Time:** use a monotonic clock. `ContinuousClock().measure { ... }` returns a `Duration`; or
  `let t = DispatchTime.now(); … ; DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds`.
  For async work use `let c = ContinuousClock(); let d = await c.measure { await work() }`.
- **Resident memory:** read the Mach task's `phys_footprint` via `task_info` with
  `MACH_TASK_BASIC_INFO` (`resident_size`) or `TASK_VM_INFO` (`phys_footprint`, preferred — it is
  what Xcode's memory gauge shows). Sample it before/after opening the 1 GB file for **P9**.
- The Bench runner prints one line per scenario: `Pn <name>: <measured> (target <target>) PASS/FAIL`
  and exits non-zero if any required target fails, so CI can gate on it.

---

## 5. Files

Create:

- `Editor/Package.swift` — SPM manifest, tools version 6.0, strict concurrency.
- `Editor/Sources/BufferKit/Piece.swift` — `Piece`, `PieceSource`.
- `Editor/Sources/BufferKit/PieceTree.swift` — AVL order-statistic tree (`Node`, insert/delete/find, aggregates).
- `Editor/Sources/BufferKit/FileBacking.swift` — mmap'd original backing (`OriginalBacking`).
- `Editor/Sources/BufferKit/AddBuffer.swift` — append-only add store.
- `Editor/Sources/BufferKit/LineColumn.swift` — `LineColumn`, byte↔line/column helpers, grapheme step.
- `Editor/Sources/BufferKit/DocumentBuffer.swift` — the `actor` public API + the seam protocols.
- `Editor/Sources/BufferKit/BufferError.swift` — typed errors.
- `Editor/Sources/BufferKit/Memory.swift` — `residentBytes()` helper (Mach task_info).
- `Editor/Sources/Bench/main.swift` — executable: corpus generation + scenario runner CLI.
- `Editor/Sources/Bench/Corpus.swift` — reference corpus generator (PRP-00 §8).
- `Editor/Sources/Bench/Measure.swift` — `time {}`, `peakResident {}`, `Scenario`, assert/report.
- `Editor/Sources/Bench/Signpost.swift` — `os_signpost` wrapper, no-op unless `EDITOR_PROFILE` set.
- `Editor/Tests/BufferKitTests/PieceTreeTests.swift`
- `Editor/Tests/BufferKitTests/DocumentBufferTests.swift`
- `Editor/Tests/BufferKitTests/LineColumnTests.swift`
- `Editor/Tests/BufferKitTests/PerfTests.swift` — P2/P3/P8/P9 assertions (small + corpus-gated).
- `Editor/Bench/corpus/` — output dir for generated corpus (git-ignored; generator creates it).
- `Editor/.gitignore` — ignore `Bench/corpus/` and `.build/`.

Create the empty module folders so later PRPs have a home (PRP-00 §3): add a one-line
`// Reserved for PRP-NN.` placeholder Swift file in each so SPM can declare the target later, **or**
declare only `BufferKit` + `Bench` now and let later PRPs add their targets. **Choose the latter:**
this PRP declares only `BufferKit`, `BufferKitTests`, and the `Bench` executable. Do not create the
other `Kit` folders yet — each later PRP adds its own target to `Package.swift`.

---

## 6. Steps

### Step 1 — Create the SPM package skeleton

**Goal:** A buildable empty `Editor` package with `BufferKit`, its test target, and a `Bench`
executable.

**Do:**
1. Create folder `Editor/`.
2. Write `Editor/Package.swift` (sketch below). Tools version `// swift-tools-version:6.0`.
3. Declare products/targets: library `BufferKit`; executable `Bench` (depends on `BufferKit`);
   test target `BufferKitTests` (depends on `BufferKit`).
4. Enable strict concurrency for every target via `swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]` (or `.swiftLanguageMode(.v6)`).
5. Create the empty source dirs and one trivial file in `BufferKit` so the module compiles.
6. Write `Editor/.gitignore` with `.build/` and `Bench/corpus/`.

**Code sketch (`Package.swift`):**
```swift
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Editor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BufferKit", targets: ["BufferKit"]),
        .executable(name: "Bench", targets: ["Bench"]),
    ],
    targets: [
        .target(name: "BufferKit",
                swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "Bench", dependencies: ["BufferKit"],
                swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "BufferKitTests", dependencies: ["BufferKit"],
                swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
```

**Acceptance check:** `cd Editor && swift build` succeeds with zero warnings; `swift test` runs
(0 tests is fine for now).

---

### Step 2 — Errors and basic value types

**Goal:** Typed errors and the `Piece`/`PieceSource` value types (PRP-00 §6 "errors are values").

**Do:**
1. In `BufferError.swift` define `enum BufferError: Error, Equatable { case cannotOpen(URL), mapFailed, rangeOutOfBounds(Range<Int>), notText }`.
2. In `Piece.swift` define `enum PieceSource { case original, add }` and
   `struct Piece { var source: PieceSource; var start: Int; var length: Int; var newlineCount: Int }`.
3. Add `LineColumn` in `LineColumn.swift`: `struct LineColumn: Equatable { var line: Int; var column: Int }` (1-based `line`, 0-based `column` in bytes; document at the edge).

**Code sketch:**
```swift
enum PieceSource: Sendable { case original, add }
struct Piece: Sendable {
    var source: PieceSource
    var start: Int      // byte offset within its source store
    var length: Int     // bytes
    var newlineCount: Int
}
```

**Acceptance check:** `swift build` still passes; types are `Sendable`.

---

### Step 3 — mmap'd original backing

**Goal:** `OriginalBacking` that mmaps a file and yields byte slices without reading the whole file.

**Do:**
1. In `FileBacking.swift` define `struct OriginalBacking: Sendable` holding the mapped `Data`.
2. `init(url:) throws` → `self.data = try Data(contentsOf: url, options: .mappedIfSafe)`; throw
   `BufferError.cannotOpen(url)` on failure.
3. `var count: Int { data.count }`.
4. `func bytes(in range: Range<Int>) -> [UInt8]` → guard range within `0..<count`, return
   `Array(data[range])`. (Copying out a *small* range is fine; we only ever copy visible-sized
   ranges — never the whole file.)
5. `func newlineCount(in range: Range<Int>) -> Int` → count `0x0A` in `data[range]` (used to build
   piece `newlineCount`); this scans only the given slice, page-faulting lazily.

**Code sketch:**
```swift
struct OriginalBacking: Sendable {
    let data: Data
    init(url: URL) throws {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { throw BufferError.cannotOpen(url) }
        self.data = d
    }
    var count: Int { data.count }
    func bytes(in r: Range<Int>) -> [UInt8] { Array(data[r]) }
    func newlineCount(in r: Range<Int>) -> Int {
        var n = 0; for b in data[r] where b == 0x0A { n += 1 }; return n
    }
}
```

**Acceptance check:** A unit test maps a 10-byte temp file and asserts `count == 10` and
`bytes(in: 0..<3)` returns the first 3 bytes. Confirm (manually, Step 11) that mapping a 1 GB file
does **not** spike resident memory.

---

### Step 4 — Append-only add buffer

**Goal:** `AddBuffer` that stores inserted bytes and reports the offset where new bytes land.

**Do:**
1. In `AddBuffer.swift` define `struct AddBuffer { private(set) var storage: [UInt8] = [] }`.
2. `mutating func append(_ bytes: [UInt8]) -> (start: Int, length: Int, newlines: Int)` — record
   `start = storage.count`, append, return start/length and count of `0x0A` appended.
3. `func bytes(in range: Range<Int>) -> [UInt8] { Array(storage[range]) }`.

**Acceptance check:** Unit test: append "ab\n", then "cd"; second append returns `start: 3`,
`length: 2`, `newlines: 0`; `storage.count == 5`.

---

### Step 5 — Order-statistic AVL piece tree

**Goal:** A balanced tree of pieces with byte + newline subtree aggregates and O(log n) lookups.

**Do:**
1. In `PieceTree.swift` define `final class Node { var piece: Piece; var left, right: Node?; var height: Int; var subtreeBytes: Int; var subtreeNewlines: Int }`.
2. `struct PieceTree` wrapping `var root: Node?`, with:
   - `var totalBytes: Int { root?.subtreeBytes ?? 0 }`
   - `var totalNewlines: Int { root?.subtreeNewlines ?? 0 }`
   - `func locate(byteOffset: Int) -> (node, offsetWithinPiece)` — descend using `subtreeBytes` of
     left child to decide left/here/right (classic order-statistic walk).
   - `func byteOffset(ofLine n: Int) -> Int` — descend using `subtreeNewlines` to find the start of
     the n-th line.
   - `func newlinesBefore(byteOffset: Int) -> Int` — sum newline aggregates left of the offset.
3. `private func update(_ node:)` recomputes `height`, `subtreeBytes`, `subtreeNewlines` from
   children; `rotateLeft/Right` and `balance` keep AVL invariant; **every** rotation/insert/delete
   calls `update` on touched nodes bottom-up.
4. `mutating func insertPiece(_:atByteOffset:)` and `mutating func split(at:)` helpers used by
   Step 6 (not by callers directly).

**Code sketch:**
```swift
final class Node {
    var piece: Piece
    var left: Node?, right: Node?
    var height = 1
    var subtreeBytes = 0
    var subtreeNewlines = 0
    init(_ p: Piece) { piece = p; update() }
    func update() {
        subtreeBytes = (left?.subtreeBytes ?? 0) + piece.length + (right?.subtreeBytes ?? 0)
        subtreeNewlines = (left?.subtreeNewlines ?? 0) + piece.newlineCount + (right?.subtreeNewlines ?? 0)
        height = 1 + max(left?.height ?? 0, right?.height ?? 0)
    }
}
```

**Acceptance check:** Property test (Step 10): insert 10,000 random pieces; after every op,
`totalBytes` equals the sum of inserted lengths and the tree height ≤ `1.45 * log2(n)+2` (AVL bound).

---

### Step 6 — Wire piece table edit ops over the tree

**Goal:** `insert`/`delete`/`readRange` implemented on top of `PieceTree` + the two stores.

**Do:**
1. Add a `struct PieceTable` holding `var tree: PieceTree`, `let original: OriginalBacking`,
   `var add: AddBuffer`.
2. `init(original:)` seeds the tree with **one** piece spanning the whole original
   (`source: .original, start: 0, length: original.count, newlineCount: original.newlineCount(in:0..<count)`).
   For large files compute the seed piece's `newlineCount` **lazily/incrementally** — see Step 7
   so open does not block; until indexing finishes, `totalNewlines` is a running partial.
3. `mutating func insert(_ bytes:[UInt8], at o:Int)`:
   append bytes to `add`; if `o` falls inside a piece, `split(at: o)`; insert a new add-piece between
   the halves; rebalance. O(log n).
4. `mutating func delete(_ r: Range<Int>)`: split at `r.lowerBound` and `r.upperBound`, remove the
   pieces fully inside `r`, rebalance. O(log n + pieces removed).
5. `func readRange(_ r: Range<Int>) -> [UInt8]`: locate start, walk pieces copying overlapping
   sub-slices from `original`/`add` until `r` is covered.

**Code sketch:**
```swift
mutating func insert(_ bytes: [UInt8], at o: Int) {
    let (start, len, nl) = add.append(bytes)
    tree.split(at: o)                    // ensures a boundary at o
    tree.insertPiece(Piece(source: .add, start: start, length: len, newlineCount: nl),
                     atByteOffset: o)
}
```

**Acceptance check:** Unit test: from "Hello world", `insert(", dear".utf8, at: 5)` → readRange all
== "Hello, dear world"; `delete(0..<7)` → "dear world". `totalNewlines` stays correct across edits.

---

### Step 7 — Incremental line indexing on open (non-blocking)

**Goal:** Open returns fast and the line count fills in progressively (P2), never reading the whole
file up front.

**Do:**
1. The seed piece in Step 6 should **not** force a full newline scan synchronously. Instead, on
   open, set the seed piece `newlineCount` provisionally to a value computed by a background
   indexing `Task` that scans the mapped bytes in fixed chunks (e.g. 4 MB), updating a running
   `indexedNewlines` and `indexedBytes` after each chunk.
2. `DocumentBuffer` (Step 8) exposes `var isFullyIndexed: Bool` and an `AsyncStream<IndexProgress>`
   so the UI (later PRP) can show "line N of M (indexing…)". `lineCount` returns the best estimate:
   exact once `isFullyIndexed`, else `indexedNewlines (+1)`.
3. Because edits before indexing finishes only touch piece boundaries, and per-piece newline counts
   for *new* pieces are exact, the only piece with a provisional count is the original seed; when
   indexing completes, replace its `newlineCount` with the exact total and `update()` up the tree.
4. Indexing must yield (`await Task.yield()` between chunks) so it never starves the actor.

**Code sketch:**
```swift
private func startIndexing() {
    indexTask = Task.detached(priority: .utility) { [original] in
        var nl = 0, off = 0
        let chunk = 4 << 20
        while off < original.count {
            let end = min(off + chunk, original.count)
            nl += original.newlineCount(in: off..<end)
            await self.publishProgress(bytes: end, newlines: nl)  // hop onto actor
            off = end
            await Task.yield()
        }
        await self.finishIndexing(totalNewlines: nl)
    }
}
```

**Acceptance check:** Open `million.txt`; immediately (before indexing completes) `byteLength` is
correct and `readRange` of the first 4 KB works; after a short wait `lineCount == 1_000_000`. P2
asserts the "usable" path returns < 1 s on the 1 GB file.

---

### Step 8 — The `DocumentBuffer` actor (public API)

**Goal:** The single public entry point all later PRPs use; all heavy reads are `async`; it is an
`actor` (PRP-00 §6).

**Do:**
1. In `DocumentBuffer.swift` define `actor DocumentBuffer` wrapping `PieceTable`, indexing state,
   and progress stream.
2. Public surface (exact signatures):
   ```swift
   actor DocumentBuffer {
       init(url: URL) throws                    // mmaps, seeds piece table, starts indexing
       static func empty() -> DocumentBuffer    // for a new untitled doc

       var byteLength: Int { get }
       var lineCount: Int { get }               // best estimate until isFullyIndexed
       var isFullyIndexed: Bool { get }
       func progress() -> AsyncStream<IndexProgress>

       func read(byteRange: Range<Int>) async throws -> [UInt8]
       func readString(byteRange: Range<Int>) async throws -> String   // decodes UTF-8, lossy-safe
       func read(lineRange: Range<Int>) async throws -> [UInt8]         // lines [a,b), 0-based
       func readStringForLines(_ lineRange: Range<Int>) async throws -> String

       func insert(_ bytes: [UInt8], at byteOffset: Int) throws
       func insert(_ string: String, at byteOffset: Int) throws
       func delete(_ byteRange: Range<Int>) throws
       func applyBatch(_ edits: [Edit]) throws   // for replace-all as one batch (P8)

       // conversions
       func lineColumn(atByteOffset: Int) -> LineColumn        // 1-based line
       func byteOffset(of lineColumn: LineColumn) -> Int
       func byteOffset(ofLineStart line: Int) -> Int           // 0-based line
       func graphemeStep(fromByteOffset: Int, by steps: Int) async -> Int
   }
   struct Edit: Sendable { var range: Range<Int>; var replacement: [UInt8] }
   struct IndexProgress: Sendable { var indexedBytes: Int; var indexedNewlines: Int; var done: Bool }
   ```
3. `read(lineRange:)` converts the line range to a byte range via `byteOffset(ofLineStart:)` for
   both ends, then calls `read(byteRange:)`.
4. `applyBatch` sorts edits by descending offset and applies them so earlier offsets stay valid;
   it performs all edits without yielding so the batch is atomic from the actor's perspective
   (the *undo* grouping is EditKit/PRP-03; here it is just a fast multi-edit primitive for P8).
5. Throw `BufferError.rangeOutOfBounds` for any range outside `0...byteLength`.

**Code sketch:**
```swift
func read(lineRange r: Range<Int>) async throws -> [UInt8] {
    let lo = byteOffset(ofLineStart: r.lowerBound)
    let hi = (r.upperBound >= lineCount) ? byteLength : byteOffset(ofLineStart: r.upperBound)
    return try await read(byteRange: lo..<hi)
}
```

**Acceptance check:** Unit tests in `DocumentBufferTests` cover open→read→insert→delete→read and
line-range reads on a small multi-line fixture; `read(byteRange:)` on an out-of-bounds range throws
`rangeOutOfBounds`.

---

### Step 9 — Conversions: line/column and grapheme steps

**Goal:** Correct byte↔line/column and grapheme stepping around multi-byte characters (PRP-00 §6).

**Do:**
1. `lineColumn(atByteOffset o:)`: `line = tree.newlinesBefore(byteOffset: o) + 1`;
   `column = o - byteOffset(ofLineStart: line-1)`.
2. `byteOffset(ofLineStart line:)`: `tree.byteOffset(ofLine: line)` (0-based).
3. `byteOffset(of lc:)`: `byteOffset(ofLineStart: lc.line-1) + lc.column`, clamped to the line's end.
4. `graphemeStep(fromByteOffset o:by k:)`: read a bounded window
   `read(byteRange: max(0,o-64*|k|) ..< min(byteLength,o+64*|k|))`, decode to `String`, find the
   `String.Index` nearest the window-relative position of `o`, advance by `k` `Character`s using
   `index(_:offsetBy:limitedBy:)`, map back to a byte offset by measuring the UTF-8 length of the
   traversed substring. If `o` is not on a UTF-8 boundary, snap to the nearest boundary first.
5. **Gotcha:** widen the window and retry if the requested `k` steps fall outside it (a long emoji
   run). Cap retries; if at document edge, return the clamped edge offset.

**Code sketch:**
```swift
func graphemeStep(fromByteOffset o: Int, by k: Int) async -> Int {
    let span = 64 * max(1, abs(k))
    let lo = max(0, o - span), hi = min(byteLength, o + span)
    let s = (try? await readString(byteRange: lo..<hi)) ?? ""
    // locate o within s by UTF-8 byte count, step by Character, convert back to bytes...
}
```

**Acceptance check:** `LineColumnTests`: for `"a\né\n👨‍👩‍👧\nz"` (with a ZWJ family emoji),
moving one grapheme right from the start of the emoji line lands exactly after the whole cluster
(not mid-scalar); `lineColumn` of each `\n`-following byte reports the right 1-based line.

---

### Step 10 — BufferKit unit + property tests

**Goal:** Lock correctness of tree, table, conversions before measuring performance.

**Do:**
1. `PieceTreeTests`: aggregate invariants after random insert/delete sequences (fuzz, 10k ops);
   AVL height bound; `locate`/`byteOffset(ofLine:)`/`newlinesBefore` agree with a brute-force
   `[UInt8]` reference model.
2. `DocumentBufferTests`: open/read/insert/delete/applyBatch equivalence vs. a naive `[UInt8]`
   oracle that does the same edits on a plain array; round-trip identical bytes after 1,000 random
   edits.
3. `LineColumnTests`: as Step 9 acceptance, plus CRLF bytes present but only `\n` counts as a line
   break internally.

**Acceptance check:** `swift test` green; the oracle comparison passes for every random seed in a
fixed seed list.

---

### Step 11 — Bench: reference corpus generator

**Goal:** Generate the PRP-00 §8 corpus deterministically under `Editor/Bench/corpus/`.

**Do:**
1. In `Corpus.swift` add `enum Corpus` with `static func generate(into dir: URL, sizes: Sizes)`.
2. Generate each file by **streaming writes** (a `FileHandle`, write in fixed buffers — never build
   a 1 GB `Data` in memory):
   - `huge.log` — 1 GB of `"<ts> <level> <message #i>\n"` lines (loop until size reached).
   - `million.txt` — exactly 1,000,000 `"line <i>\n"` lines.
   - `source.swift` — 10,000 lines of plausible Swift (funcs/strings/comments/numbers) for later
     highlight benches.
   - `utf16.txt` — a sample encoded with `.utf16` (BOM included).
   - `crlf.txt` — a few thousand lines joined with `\r\n`.
   - `binary.bin` — N MB of bytes from a **seeded** PRNG (reproducible).
   - `small/` — a handful of tiny files (empty file, one-line, no-trailing-newline, single huge
     line, emoji file).
3. Make the 1 GB file optional behind a flag/env (`BENCH_HUGE=1`) so CI without disk can skip it;
   tests that need it `skip` when absent.
4. CLI: `swift run Bench gen [--out <dir>] [--no-huge]`.

**Code sketch:**
```swift
static func writeLines(_ url: URL, count: Int, line: (Int) -> String) throws {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let h = try FileHandle(forWritingTo: url)
    defer { try? h.close() }
    var buf = Data(); buf.reserveCapacity(1 << 20)
    for i in 0..<count {
        buf.append(contentsOf: Array((line(i) + "\n").utf8))
        if buf.count >= (1 << 20) { h.write(buf); buf.removeAll(keepingCapacity: true) }
    }
    if !buf.isEmpty { h.write(buf) }
}
```

**Acceptance check:** `swift run Bench gen --no-huge` creates `million.txt` with exactly 1,000,000
lines (`wc -l`), `crlf.txt` containing `\r\n`, and `utf16.txt` with a UTF-16 BOM (`file` reports
UTF-16). With `BENCH_HUGE=1`, `huge.log` is ≥ 1 GB.

---

### Step 12 — Bench: measurement runner + P-target assertions

**Goal:** A runner that times scenarios, samples resident memory, and PASS/FAILs against §7.

**Do:**
1. In `Memory.swift` implement `func residentBytes() -> Int` via `task_info` with `TASK_VM_INFO`
   (`phys_footprint`). Fall back to `MACH_TASK_BASIC_INFO.resident_size` if needed.
2. In `Measure.swift`:
   - `func time(_ body: () async throws -> Void) async rethrows -> Duration` using `ContinuousClock`.
   - `func peakResident(_ body: () async throws -> Void) async rethrows -> Int` — sample before and
     after (and at a few points during, on a sampling `Task`) and return the max delta.
   - `struct Scenario { let id: String; let target: String; let run: () async throws -> Bool }`.
   - `func report(_ results:)` prints `Pn name: measured (target …) PASS/FAIL`, exits non-zero on
     any required FAIL.
3. Implement the four scenarios this PRP owns:
   - **P2** (`gen` must have run; needs `huge.log`): open the 1 GB file, await "usable" (first
     `read(byteRange: 0..<4096)` returns) — assert < 1 s; await `isFullyIndexed` — assert < 3 s.
   - **P3:** open `million.txt`, fully index, then run 1,000 single-character `insert`s at varied
     offsets; assert the **median** per-edit `Duration` < 8 ms (and 99th percentile reported).
   - **P8:** build 10,000 `Edit`s (replace a recurring token) and call `applyBatch`; assert < 500 ms.
   - **P9:** sample `residentBytes()`, open `huge.log`, do a few scattered reads, resample; assert
     `delta ≤ 1.5 × fileSize`. (Because we mmap and only touch read regions, the delta should be far
     below file size; the assert guards against accidental full reads.)
4. CLI: `swift run Bench run [--only P2,P3,...] [--out <corpus dir>]`.
5. **Profiling hooks (from SwiftTerm 1.15).** Add a `Signpost.swift` helper that wraps
   `os_signpost`/`OSSignposter` and is a **no-op unless** the env var `EDITOR_PROFILE` is set
   (read once at launch into a `let enabled`). Emit `.begin`/`.end` intervals around every scenario
   and around the buffer hot ops (open, applyBatch, insert) using a single `OSLog(subsystem:
   "TextCore", category: "perf")`. Zero overhead when disabled. This lets Instruments profile each
   P-target by name; later PRPs reuse the same `Signpost` helper on their hot paths (render loop,
   search scan, re-highlight).

**Code sketch:**
```swift
enum Signpost {
    static let enabled = ProcessInfo.processInfo.environment["EDITOR_PROFILE"] != nil
    static let log = OSLog(subsystem: "TextCore", category: "perf")
    @inline(__always) static func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        guard enabled else { return try body() }
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        defer { os_signpost(.end, log: log, name: name, signpostID: id) }
        return try body()
    }
}

func residentBytes() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
}
```

**Acceptance check:** `swift run Bench run --only P3` prints a PASS line with a median < 8 ms on the
dev machine. `swift run Bench run` (with `BENCH_HUGE=1` and corpus generated) prints PASS for P2,
P3, P8, P9 and exits 0.

---

## 7. Tests

All under `Editor/Tests/BufferKitTests/`. Perf scenarios live in the Bench executable but are also
mirrored as **gated** XCTest cases so `swift test` can run the cheap ones.

| File | Cases |
|---|---|
| `PieceTreeTests.swift` | aggregate-sum invariants after random ops; AVL height bound; `locate`, `byteOffset(ofLine:)`, `newlinesBefore` vs. brute-force oracle (Step 5/10). |
| `DocumentBufferTests.swift` | open/read; insert/delete/applyBatch vs. `[UInt8]` oracle over 1,000 random edits; line-range reads; out-of-bounds throws `rangeOutOfBounds` (Step 6/8). |
| `LineColumnTests.swift` | line/column for multi-line + CRLF-bytes fixtures; grapheme step across emoji/combining marks lands on cluster boundaries (Step 9). |
| `PerfTests.swift` | **P3** on a synthetic 1,000,000-line in-memory-then-mmap file: median insert < 8 ms. **P8** 10,000-edit `applyBatch` < 500 ms. **P2/P9** on `huge.log` — `XCTSkipUnless(ProcessInfo.processInfo.environment["BENCH_HUGE"] == "1" && corpus exists)`, asserting < 1 s usable / ≤ 1.5× resident. |

Perf XCTest cases use `ContinuousClock` and `residentBytes()` and `XCTSkip` when the corpus or the
huge file is unavailable, so CI without the 1 GB file still passes.

---

## 8. Definition of done

- [ ] `Editor/Package.swift` builds (`swift build`, zero warnings) with `BufferKit`, `Bench`, `BufferKitTests`.
- [ ] `OriginalBacking` mmaps via `Data(.mappedIfSafe)` and never reads the whole file to open.
- [ ] `PieceTable` (piece tree + add buffer) supports `insert`, `delete`, `readRange`, `applyBatch` with O(log n) edits.
- [ ] `PieceTree` maintains correct `subtreeBytes`/`subtreeNewlines` aggregates and AVL balance under fuzzing.
- [ ] `DocumentBuffer` is an `actor` exposing the exact API in Step 8; all large reads are `async`.
- [ ] Line indexing is incremental and non-blocking; `progress()` streams; `lineCount` is exact once `isFullyIndexed`.
- [ ] byte↔line/column and `graphemeStep` are correct around emoji/combining marks (one cluster = one step).
- [ ] Bench `gen` produces the full PRP-00 §8 corpus (huge optional behind `BENCH_HUGE`).
- [ ] Bench `run` asserts and PASSes **P2, P3, P8, P9**; exits non-zero on failure.
- [ ] `swift test` is green (perf cases skip cleanly without the huge corpus).
- [ ] Folder layout matches PRP-00 §3; later modules can add their own targets to `Package.swift` (no other `Kit` targets created prematurely).
- [ ] Seams documented: `DocumentBuffer` progress stream + `Edit`/`applyBatch` primitive for EditKit (PRP-03); read-range API for RenderKit (PRP-02); no higher-level logic inside BufferKit.

---

## 9. Manual verification

Run from `Editor/`:

```sh
# 1. Build & unit tests
swift build
swift test                      # all green; perf cases skip if no huge corpus

# 2. Generate corpus (skip the 1 GB file)
swift run Bench gen --no-huge
wc -l Bench/corpus/million.txt          # → 1000000
file Bench/corpus/utf16.txt             # → ... UTF-16 ...
rg -U --multiline '\r\n' Bench/corpus/crlf.txt | head -1   # shows CRLF present

# 3. Cheap perf (no 1 GB file)
swift run Bench run --only P3,P8        # both print PASS

# 4. Full perf incl. P2 + P9 (needs ~1.1 GB free disk)
BENCH_HUGE=1 swift run Bench gen        # creates huge.log (>= 1 GB)
BENCH_HUGE=1 swift run Bench run        # P2,P3,P8,P9 all PASS, exit code 0
echo $?                                 # → 0
```

**What proves success:**
- `swift test` exits 0.
- `wc -l million.txt` prints exactly `1000000`; `file utf16.txt` reports UTF-16; CRLF visible in `crlf.txt`.
- `Bench run` prints `P2 … PASS`, `P3 … PASS` (median < 8 ms), `P8 … PASS` (< 500 ms),
  `P9 … PASS` (resident delta ≤ 1.5× file size — in practice far below, proving mmap laziness),
  and the process exits `0`.
- While `huge.log` is open during the P2/P9 run, Activity Monitor / the printed `residentBytes()`
  delta stays a small fraction of 1 GB, confirming bytes are paged in lazily (P9).
