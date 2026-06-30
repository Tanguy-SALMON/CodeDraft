# PRP-05 — HighlightKit: Tree-sitter Incremental Syntax Highlighting

| Field | Value |
|---|---|
| **ID** | PRP-05 |
| **Title** | HighlightKit — tree-sitter incremental syntax highlighting, graceful degradation, theming |
| **Module(s)** | `HighlightKit` (new); minor read-only hooks into `BufferKit`, `RenderKit` |
| **Depends on** | PRP-01 (BufferKit), PRP-02 (RenderKit) — both must be `Status: DONE` |
| **Status** | TODO |

> Conventions: this PRP obeys `PRP-00-overview.md`. Where they conflict, PRP-00 wins. Offsets are
> **UTF-8 byte offsets** (PRP-00 §6). All heavy work runs off the main thread (PRP-00 §6). Results
> **stream** via `AsyncStream` (PRP-00 §6). Errors are values — a missing grammar or a parse failure
> degrades to no-color, never `fatalError` (PRP-00 §6).

---

## 2. Objective

Add syntax coloring to the editor. Integrate the **tree-sitter** C library via SwiftPM, load
grammars for several common languages, and parse each document **incrementally** on a **background
actor**. On every edit, feed tree-sitter the exact byte edit (`ts_tree_edit`) and re-parse only the
affected subtree, then re-run a highlight query over the changed range. Publish colored spans through
an `AsyncStream` so `RenderKit` paints the **visible region first**, then backfills. Above a size
threshold, automatically degrade to visible-region-only or no color so typing/scroll stay fast.
Colors come from a swappable `Theme`; switching theme recolors immediately.

---

## 3. Contract coverage

Maps to `../PRP.md`:

- **§4 Syntax highlighting** — "Recognizes many languages and colors keywords, strings, comments,
  numbers… incremental — editing recolors only what changed… fast enough to feel immediate."
  → Steps 1–9.
- **§4 Graceful degradation on giant files** — "Above a size where full highlighting would hurt
  responsiveness, the core scales back… automatically." → Step 10. Seam to PRP-10 ProfileKit, which
  will **own** the threshold decision; HighlightKit only exposes the knob.
- **§4 Theme-able color** — "Colors come from a theme; switching theme recolors the document
  immediately." → Steps 7, 11.
- **Perf §7 P5** — first paint of a 10,000-line source file `< 100 ms`. → Step 9 + Tests.
- **Perf §7 P6** — re-highlight after one keystroke `< 5 ms`, incremental, visible region only.
  → Steps 5, 6, 9 + Tests.

Out of scope here (named so the executor does not drift): gutter/line numbers (PRP-07), the tier
**decision** logic (PRP-10), file open/encoding (PRP-04), edit/undo (PRP-03). HighlightKit consumes
edits and a buffer; it does not produce them.

---

## 4. Background the executor needs

Assume you have **never used tree-sitter**. Read this whole section before Step 1.

### 4.1 What tree-sitter is

Tree-sitter is a C library that parses source code into a concrete syntax tree and can **re-parse
incrementally**: after you tell it which bytes changed, it reuses the unchanged parts of the old tree
and only re-does the affected region. That property is what makes P5/P6 reachable. Each **language**
is a separate compiled grammar exposing one C function, e.g. `tree_sitter_swift()`, returning a
`const TSLanguage *`. We highlight by running a **query** (an S-expression pattern file named
`highlights.scm`, shipped with each grammar) that tags nodes with **capture names** like `@keyword`,
`@string`, `@comment`, `@number`, `@function`, `@type`, `@variable`, `@operator`, `@punctuation`.

### 4.2 The exact C API we call (spelled out)

All come from `tree_sitter/api.h`. Pointers are opaque; always pair `*_new` with `*_delete`.

| Function | Signature (simplified) | What it does |
|---|---|---|
| `ts_parser_new` | `TSParser *ts_parser_new(void)` | Allocate a parser. Delete with `ts_parser_delete`. |
| `ts_parser_set_language` | `bool ts_parser_set_language(TSParser*, const TSLanguage*)` | Bind a grammar. Returns `false` if ABI version mismatches — treat as "no highlighting." |
| `ts_parser_parse` | `TSTree *ts_parser_parse(TSParser*, const TSTree *old_tree, TSInput input)` | Parse. Pass the **previous** tree (or `NULL`) to reuse work. `input` is a read callback (see below). Returns a new `TSTree*`; delete the old one. |
| `ts_parser_parse_string` | `TSTree *ts_parser_parse_string(TSParser*, const TSTree*, const char *str, uint32_t len)` | Simpler parse from a contiguous buffer; used only for the first full parse if we choose to copy bytes. Prefer `TSInput` for the buffer-backed path. |
| `ts_tree_edit` | `void ts_tree_edit(TSTree*, const TSInputEdit*)` | **Before** re-parsing, shift the old tree's node positions to account for an edit. Must be called once per edit, in order, before `ts_parser_parse`. |
| `ts_tree_root_node` | `TSNode ts_tree_root_node(const TSTree*)` | Root node, used as query scope. |
| `ts_tree_delete` | `void ts_tree_delete(TSTree*)` | Free a tree. |
| `ts_query_new` | `TSQuery *ts_query_new(const TSLanguage*, const char *src, uint32_t len, uint32_t *err_off, TSQueryError *err_type)` | Compile a `highlights.scm` query once per language. On error returns `NULL` and fills `err_off`/`err_type` — log and disable color for that language. |
| `ts_query_cursor_new` | `TSQueryCursor *ts_query_cursor_new(void)` | A reusable cursor that runs a query against a node. Delete with `ts_query_cursor_delete`. |
| `ts_query_cursor_set_byte_range` | `void ts_query_cursor_set_byte_range(TSQueryCursor*, uint32_t start, uint32_t end)` | **Limit the query to a byte range** — this is how we do visible-region-first and incremental recolor cheaply. |
| `ts_query_cursor_exec` | `void ts_query_cursor_exec(TSQueryCursor*, const TSQuery*, TSNode)` | Start matching the query over a node (usually root, but bounded by the byte range above). |
| `ts_query_cursor_next_match` | `bool ts_query_cursor_next_match(TSQueryCursor*, TSQueryMatch *out)` | Pull the next match. Loop until it returns `false`. Each `TSQueryMatch` has `captures` (array of `{TSNode node; uint32_t index;}`) and `capture_count`. |
| `ts_query_capture_name_for_id` | `const char *ts_query_capture_name_for_id(const TSQuery*, uint32_t id, uint32_t *len)` | Turn a capture `index` into its name string, e.g. `"keyword"`. We map that string → theme color. |
| `ts_node_start_byte` / `ts_node_end_byte` | `uint32_t ts_node_*_byte(TSNode)` | Byte span of a captured node → becomes a colored span. |

**`TSInput`** (the read callback the parser pulls bytes from — lets us parse straight out of the
piece table without copying the whole file):

```c
typedef struct {
  void *payload;                 // we pass a pointer to our reader context
  const char *(*read)(void *payload, uint32_t byte_index,
                      TSPoint position, uint32_t *bytes_read);
  TSInputEncoding encoding;      // TSInputEncodingUTF8
} TSInput;
```

`read` must return a pointer to **some** contiguous bytes starting at `byte_index`, set
`*bytes_read` to how many it provided (0 = EOF), and the returned pointer must stay valid until the
next `read` call. We back this with a small reusable chunk buffer filled from `DocumentBuffer`.

**`TSInputEdit`** (describe an edit to `ts_tree_edit`). All fields are required:

```c
typedef struct {
  uint32_t start_byte;       // byte offset where the edit begins
  uint32_t old_end_byte;     // end of the text that was there before
  uint32_t new_end_byte;     // end of the text that is there now
  TSPoint  start_point;      // {row, column} of start_byte
  TSPoint  old_end_point;    // {row, column} of old_end_byte (in old text)
  TSPoint  new_end_point;    // {row, column} of new_end_byte (in new text)
} TSInputEdit;
```

`TSPoint` is `{uint32_t row; uint32_t column;}` where `column` is a **byte** column within the row
(tree-sitter uses byte columns, not graphemes — fine, our offsets are bytes too).

### 4.3 Gotchas (read these or you will lose hours)

- **ABI version.** Grammars are compiled against a tree-sitter ABI. If `ts_parser_set_language`
  returns `false`, the grammar is incompatible — disable color for that language, do not crash.
- **`ts_tree_edit` order.** Call it once **per edit before** the next `ts_parser_parse`, and you
  must edit the *old* tree, then pass that same edited old tree as `old_tree`. Skip it and the
  re-parse silently re-parses everything (P6 blown) or corrupts positions.
- **Byte columns, not graphemes.** Compute `TSPoint.column` as bytes since the line start.
- **Threading.** A `TSParser`/`TSTree` is **not** thread-safe. Confine all of it to one actor
  (`HighlightEngine`). Never touch a `TSTree` from the main thread.
- **Query cursor reuse + range.** Reuse one `TSQueryCursor`; always call
  `ts_query_cursor_set_byte_range` before `exec` so we never scan the whole 10k-line tree when only
  the visible 60 lines or the one edited line changed. This is the lever for P5 and P6.
- **Capture precedence.** A byte can be covered by multiple captures (e.g. `@variable` and
  `@function`). tree-sitter yields matches in document order; **later, more specific captures win**.
  Resolve by letting a later span overwrite an earlier overlapping one (Step 8).
- **Memory ownership.** Every `ts_*_new` / `ts_parser_parse` result must be freed. Wrap raw pointers
  in small Swift classes with `deinit` that call the matching `*_delete`.

### 4.4 Seams used from earlier PRPs

- **BufferKit (PRP-01):** `DocumentBuffer` actor. We use: `func bytes(in: Range<Int>) async -> [UInt8]`
  (read a byte range), `var byteCount: Int`, and a point conversion helper `func point(atByte:) -> (row: Int, col: Int)`. If PRP-01 named these differently, adapt; do not add storage logic here.
- **RenderKit (PRP-02):** the viewport view exposes its current visible byte range and accepts colored
  spans to draw. We define the `HighlightSink` protocol (Step 11) that RenderKit conforms to; RenderKit
  already owns the actual `NSAttributedString`/attribute application.

---

## 5. Files

Create under `Editor/Sources/HighlightKit/` unless noted.

| Path | Purpose |
|---|---|
| `Editor/Package.swift` | **Modify**: add `CTreeSitter` system/vendored target + `HighlightKit` target + grammar targets. |
| `Editor/Sources/CTreeSitter/` | Vendored tree-sitter **runtime** C sources + `include/tree_sitter/api.h` (+ `module.modulemap`). |
| `Editor/Sources/CTreeSitterGrammars/` | Vendored per-language grammar `parser.c` (+ `scanner.c` where present) and `queries/<lang>/highlights.scm`. |
| `Editor/Sources/HighlightKit/Language.swift` | `Language` registry: name, `TSLanguage` provider, file-extension match, highlights query source. |
| `Editor/Sources/HighlightKit/Theme.swift` | `Theme` struct + `CaptureColor`; capture-name → color map; a default light & dark theme. |
| `Editor/Sources/HighlightKit/HighlightSpan.swift` | `HighlightSpan` value type (byte range + capture token). |
| `Editor/Sources/HighlightKit/TSWrappers.swift` | Swift RAII wrappers: `Parser`, `Tree`, `Query`, `QueryCursor`; the `TSInput` reader. |
| `Editor/Sources/HighlightKit/HighlightEngine.swift` | The background `actor`: parse, incremental edit, query, emit spans. |
| `Editor/Sources/HighlightKit/HighlightController.swift` | Bridges engine `AsyncStream` → `HighlightSink`; visible-region-first scheduling; degradation knob. |
| `Editor/Sources/HighlightKit/HighlightSink.swift` | `HighlightSink` protocol (the RenderKit seam) + degradation `HighlightMode`. |
| `Editor/Tests/HighlightKitTests/HighlightEngineTests.swift` | Unit + perf tests (P5, P6). |
| `Editor/Tests/HighlightKitTests/ThemeTests.swift` | Capture→color mapping + theme switch tests. |
| `Editor/Tests/HighlightKitTests/Fixtures/` | Small `.swift`/`.json` fixtures + a generated 10k-line file (reuse `Bench/corpus/source.swift` from PRP-01 if present). |

---

## 6. Steps

### Step 1 — Vendor the tree-sitter runtime as a SwiftPM C target

**Goal:** make the tree-sitter C runtime compile and be importable from Swift as `CTreeSitter`.

**Do:**
1. Vendor the tree-sitter **runtime** (not grammars) into `Sources/CTreeSitter/`: copy `lib/src/*.c`
   into `Sources/CTreeSitter/src/` and `lib/include/tree_sitter/api.h` (+ `lib/src/*.h`) under
   `Sources/CTreeSitter/include/tree_sitter/`. Pin a version (record it in a top-of-file comment).
2. Add `Sources/CTreeSitter/include/module.modulemap` exposing the umbrella header.
3. In `Package.swift` add a target `.target(name: "CTreeSitter")` with `cSettings: [.headerSearchPath("include")]` and `publicHeadersPath: "include"`.

**Code sketch** — `module.modulemap`:
```
module CTreeSitter {
  umbrella header "tree_sitter/api.h"
  export *
}
```
`Package.swift` (excerpt):
```swift
.target(
  name: "CTreeSitter",
  path: "Sources/CTreeSitter",
  publicHeadersPath: "include",
  cSettings: [ .headerSearchPath("include"), .unsafeFlags(["-std=c11"]) ]
)
```

**Acceptance check:** a throwaway Swift file with `import CTreeSitter` and
`let p = ts_parser_new(); ts_parser_delete(p)` compiles and runs via `swift build` without errors.

---

### Step 2 — Vendor grammars and register languages

**Goal:** load `const TSLanguage *` for several languages and pick one by file extension.

**Do:**
1. Vendor each grammar's `parser.c` (and `scanner.c` if it has one) into
   `Sources/CTreeSitterGrammars/<lang>/`, and its `highlights.scm` into
   `Sources/CTreeSitterGrammars/queries/<lang>/highlights.scm` (add as a `.copy` resource).
   Start with: **Swift, JSON, JavaScript, Python, C** (enough to prove multi-language + the corpus).
2. Expose each grammar's entry function to Swift via a tiny shim header
   `Sources/CTreeSitterGrammars/include/grammars.h` declaring
   `const TSLanguage *tree_sitter_swift(void);` etc. Add the `CTreeSitterGrammars` C target depending
   on `CTreeSitter`.
3. In `Language.swift`, define a `Language` struct and a static registry. Each entry binds: display
   name, the `() -> OpaquePointer` language provider, the extensions it claims, and a lazily-loaded
   highlights query string read from the bundled resource.

**Code sketch** — `Language.swift`:
```swift
import CTreeSitter
import CTreeSitterGrammars
import Foundation

public struct Language: Sendable {
    public let name: String
    public let extensions: Set<String>
    let language: @Sendable () -> OpaquePointer   // returns const TSLanguage*
    let highlightsResource: String                // e.g. "queries/swift/highlights"

    /// The compiled highlights.scm source, loaded from the module bundle.
    func highlightsQuerySource() -> String? {
        guard let url = Bundle.module.url(forResource: highlightsResource, withExtension: "scm")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

public enum Languages {
    public static let all: [Language] = [
        Language(name: "Swift", extensions: ["swift"],
                 language: { OpaquePointer(tree_sitter_swift()) },
                 highlightsResource: "queries/swift/highlights"),
        Language(name: "JSON", extensions: ["json"],
                 language: { OpaquePointer(tree_sitter_json()) },
                 highlightsResource: "queries/json/highlights"),
        // js, python, c …
    ]

    /// Selection by file type: match on extension; nil ⇒ no highlighting (plain text).
    public static func forFileName(_ name: String) -> Language? {
        let ext = (name as NSString).pathExtension.lowercased()
        return all.first { $0.extensions.contains(ext) }
    }
}
```

**Acceptance check:** a test asserts `Languages.forFileName("a.swift")?.name == "Swift"`,
`forFileName("a.json")?.name == "JSON"`, and `forFileName("a.unknownext") == nil`; and that
`forFileName("x.swift")!.highlightsQuerySource()` returns non-empty text.

---

### Step 3 — RAII Swift wrappers around the C pointers

**Goal:** own every tree-sitter pointer safely so leaks/crashes are impossible.

**Do:**
1. In `TSWrappers.swift` create `final class Parser`, `final class Tree`, `final class Query`,
   `final class QueryCursor`. Each holds an `OpaquePointer` and frees it in `deinit`.
2. `Parser.init(language:)` calls `ts_parser_new` then `ts_parser_set_language`; if that returns
   `false`, `init` throws `HighlightError.incompatibleGrammar` (errors-are-values, PRP-00 §6).
3. `Query.init(language:source:)` calls `ts_query_new`; on `NULL` throws `.badQuery(offset, kind)`.

**Code sketch:**
```swift
import CTreeSitter

enum HighlightError: Error { case incompatibleGrammar, badQuery(UInt32, UInt32) }

final class Parser {
    let ptr: OpaquePointer
    init(language: OpaquePointer) throws {
        ptr = ts_parser_new()
        guard ts_parser_set_language(ptr, language) else {
            ts_parser_delete(ptr); throw HighlightError.incompatibleGrammar
        }
    }
    deinit { ts_parser_delete(ptr) }
}

final class Tree {
    let ptr: OpaquePointer
    init(_ p: OpaquePointer) { ptr = p }
    deinit { ts_tree_delete(ptr) }
}

final class Query {
    let ptr: OpaquePointer
    init(language: OpaquePointer, source: String) throws {
        var errOff: UInt32 = 0; var errKind: UInt32 = 0
        let p = source.withCString { ts_query_new(language, $0, UInt32(strlen($0)), &errOff, &errKind) }
        guard let p else { throw HighlightError.badQuery(errOff, errKind) }
        ptr = p
    }
    deinit { ts_query_delete(ptr) }
}

final class QueryCursor {
    let ptr = ts_query_cursor_new()!
    deinit { ts_query_cursor_delete(ptr) }
}
```

**Acceptance check:** a test builds a `Parser` and `Query` for Swift without throwing; running the
test under the address sanitizer (`swift test --sanitize=address`) reports **no leaks**.

---

### Step 4 — The `TSInput` reader over `DocumentBuffer` (parse without copying)

**Goal:** let tree-sitter pull bytes straight from the buffer through a C callback.

**Do:**
1. In `TSWrappers.swift` add a `final class BufferReader` holding a synchronously-readable byte
   snapshot for the current parse (the engine fetches the needed bytes from the actor *before*
   parsing and hands a contiguous `[UInt8]` snapshot; tree-sitter parsing is synchronous and cannot
   `await`). Keep a reusable scratch chunk.
2. Build a `TSInput` whose `payload` is an `Unmanaged<BufferReader>` and whose `read` returns a
   pointer into the snapshot at `byte_index`, sets `*bytes_read`, and returns a zero-length pointer
   at EOF.

**Code sketch:**
```swift
final class BufferReader {
    var bytes: [UInt8] = []          // snapshot for this parse
    func makeInput() -> TSInput {
        let payload = Unmanaged.passUnretained(self).toOpaque()
        return TSInput(payload: payload, read: { payload, index, _, outLen in
            let me = Unmanaged<BufferReader>.fromOpaque(payload!).takeUnretainedValue()
            let i = Int(index)
            guard i < me.bytes.count else { outLen?.pointee = 0; return nil }
            let n = me.bytes.count - i
            outLen?.pointee = UInt32(n)
            return me.bytes.withUnsafeBufferPointer { buf in
                UnsafeRawPointer(buf.baseAddress!.advanced(by: i)).assumingMemoryBound(to: CChar.self)
            }
        }, encoding: TSInputEncodingUTF8)
    }
}
```
> Note: for small/medium files we hand the whole snapshot; for the degraded path (Step 10) we still
> parse the full text but **query** only a sub-range, which is where the savings come from.

**Acceptance check:** unit test parses a 200-byte Swift snippet through `BufferReader` and asserts
`ts_node_end_byte(ts_tree_root_node(tree))` equals the byte count.

---

### Step 5 — `HighlightEngine` actor: first full parse

**Goal:** a background actor that parses a document once and holds the tree.

**Do:**
1. In `HighlightEngine.swift` declare `actor HighlightEngine`. State: `parser: Parser`,
   `query: Query`, `cursor: QueryCursor`, `tree: Tree?`, `reader: BufferReader`, `language: Language`,
   a weak `buffer: DocumentBuffer`, and a continuation for the output `AsyncStream<[HighlightSpan]>`.
2. `init(language:buffer:)` builds parser+query (throws if grammar/query bad → caller falls back to
   plain text).
3. `func parseFull() async`: snapshot all bytes from the buffer into `reader.bytes`, call
   `ts_parser_parse(parser.ptr, nil, reader.makeInput())`, wrap result in `Tree`, store it.

**Code sketch:**
```swift
actor HighlightEngine {
    private let parser: Parser
    private let query: Query
    private let cursor = QueryCursor()
    private let reader = BufferReader()
    private var tree: Tree?
    private let buffer: DocumentBuffer
    let spans: AsyncStream<[HighlightSpan]>
    private let emit: AsyncStream<[HighlightSpan]>.Continuation

    init(language: Language, buffer: DocumentBuffer) throws {
        self.buffer = buffer
        self.parser = try Parser(language: language.language())
        guard let qs = language.highlightsQuerySource() else { throw HighlightError.badQuery(0,0) }
        self.query = try Query(language: language.language(), source: qs)
        (self.spans, self.emit) = AsyncStream.makeStream(of: [HighlightSpan].self)
    }

    func parseFull() async {
        reader.bytes = await buffer.bytes(in: 0..<buffer.byteCount)
        let new = ts_parser_parse(parser.ptr, nil, reader.makeInput())
        tree = new.map(Tree.init)
    }
}
```

**Acceptance check:** test creates an engine on a fixture, calls `parseFull()`, asserts `tree != nil`.

---

### Step 6 — Incremental re-parse on edit (`ts_tree_edit` → `ts_parser_parse`)

**Goal:** after an edit, reuse the old tree and re-parse only the affected region.

**Do:**
1. Define `struct Edit { let startByte, oldEndByte, newEndByte: Int }` in HighlightKit (engine
   converts these into a `TSInputEdit`, computing `TSPoint`s via `buffer.point(atByte:)`).
2. `func applyEdit(_ e: Edit) async`: build a `TSInputEdit`, call `ts_tree_edit(oldTree.ptr, &ie)`,
   refresh `reader.bytes` snapshot, then `ts_parser_parse(parser.ptr, oldTree.ptr, input)` passing
   the **edited old tree**. Replace `tree`.

**Code sketch:**
```swift
func applyEdit(_ e: Edit) async {
    guard let old = tree else { await parseFull(); return }
    let s  = await buffer.point(atByte: e.startByte)
    let oe = await buffer.point(atByte: e.oldEndByte)   // computed against pre-edit text by caller
    let ne = await buffer.point(atByte: e.newEndByte)
    var ie = TSInputEdit(
        start_byte: UInt32(e.startByte),
        old_end_byte: UInt32(e.oldEndByte),
        new_end_byte: UInt32(e.newEndByte),
        start_point: TSPoint(row: UInt32(s.row),  column: UInt32(s.col)),
        old_end_point: TSPoint(row: UInt32(oe.row), column: UInt32(oe.col)),
        new_end_point: TSPoint(row: UInt32(ne.row), column: UInt32(ne.col)))
    ts_tree_edit(old.ptr, &ie)
    reader.bytes = await buffer.bytes(in: 0..<buffer.byteCount)
    let new = ts_parser_parse(parser.ptr, old.ptr, reader.makeInput())
    tree = new.map(Tree.init)
}
```
> The caller (EditKit via HighlightController) must compute `old_end_*` from the **pre-edit** text and
> `new_end_*` from the **post-edit** text. Document this requirement at the `Edit` type.

**Acceptance check:** test parses a fixture, inserts one keyword, calls `applyEdit`, and asserts the
new tree's root `end_byte` grew by the inserted length and the tree is non-nil. A timing test asserts
`applyEdit` for a single-char insert completes in `< 5 ms` after a warm parse (contributes to P6).

---

### Step 7 — Theme & capture-name → color mapping

**Goal:** turn capture names into colors via a swappable theme.

**Do:**
1. In `HighlightSpan.swift`: `public struct HighlightSpan: Sendable { public let range: Range<Int>; public let token: HighlightToken }` where `HighlightToken` is an enum of normalized kinds
   (`.keyword, .string, .comment, .number, .type, .function, .variable, .operator, .punctuation, .constant, .other`).
2. In `Theme.swift`: `public struct Theme: Sendable` mapping `HighlightToken → ThemeColor` (store as
   sRGB components so it is `Sendable`; RenderKit converts to `NSColor`). Provide
   `Theme.defaultLight` and `Theme.defaultDark`.
3. Add a free function mapping a tree-sitter capture **name string** → `HighlightToken`
   (`"keyword" -> .keyword`, `"string"/"string.special" -> .string`, `"comment" -> .comment`,
   `"number" -> .number`, `"function"/"function.method" -> .function`, `"type" -> .type`, etc.;
   unknown → `.other`). Dotted capture names: take the prefix before the first `.`.

**Code sketch:**
```swift
public enum HighlightToken: Sendable { case keyword, string, comment, number, type,
    function, variable, `operator`, punctuation, constant, other }

func token(forCaptureName name: String) -> HighlightToken {
    switch name.split(separator: ".").first.map(String.init) ?? name {
    case "keyword": return .keyword
    case "string": return .string
    case "comment": return .comment
    case "number": return .number
    case "type": return .type
    case "function", "method": return .function
    case "constant", "boolean": return .constant
    case "operator": return .operator
    case "punctuation", "delimiter", "bracket": return .punctuation
    case "variable", "property", "parameter": return .variable
    default: return .other
    }
}

public struct ThemeColor: Sendable { public let r, g, b, a: Double }
public struct Theme: Sendable {
    public var colors: [HighlightToken: ThemeColor]
    public func color(for t: HighlightToken) -> ThemeColor { colors[t] ?? colors[.other]! }
    public static let defaultDark = Theme(colors: [ /* … */ ])
    public static let defaultLight = Theme(colors: [ /* … */ ])
}
```

**Acceptance check:** `ThemeTests` asserts `token(forCaptureName: "keyword") == .keyword`,
`token(forCaptureName: "string.special.key") == .string`, `token(forCaptureName: "weird") == .other`,
and `Theme.defaultDark.color(for: .keyword)` differs from `.color(for: .comment)`.

---

### Step 8 — Run the highlight query over a byte range → spans

**Goal:** produce `[HighlightSpan]` for a given byte range, resolving overlaps.

**Do:**
1. `func spans(in range: Range<Int>) -> [HighlightSpan]` on the engine: guard `tree`, call
   `ts_query_cursor_set_byte_range(cursor.ptr, start, end)`, then
   `ts_query_cursor_exec(cursor.ptr, query.ptr, root)`.
2. Loop `ts_query_cursor_next_match`; for each capture, read node start/end byte and capture name via
   `ts_query_capture_name_for_id`, map name → token, append a span.
3. Resolve overlaps: sort by start, and when spans overlap let the **later/narrower** capture win
   (tree-sitter emits more specific captures later). Produce non-overlapping, sorted spans.

**Code sketch:**
```swift
func spans(in range: Range<Int>) -> [HighlightSpan] {
    guard let tree else { return [] }
    let root = ts_tree_root_node(tree.ptr)
    ts_query_cursor_set_byte_range(cursor.ptr, UInt32(range.lowerBound), UInt32(range.upperBound))
    ts_query_cursor_exec(cursor.ptr, query.ptr, root)
    var raw: [HighlightSpan] = []
    var match = TSQueryMatch()
    while ts_query_cursor_next_match(cursor.ptr, &match) {
        let caps = UnsafeBufferPointer(start: match.captures, count: Int(match.capture_count))
        for c in caps {
            var len: UInt32 = 0
            let namePtr = ts_query_capture_name_for_id(query.ptr, c.index, &len)
            let name = String(decoding: UnsafeBufferPointer(start: UnsafeRawPointer(namePtr!)
                .assumingMemoryBound(to: UInt8.self), count: Int(len)), as: UTF8.self)
            let s = Int(ts_node_start_byte(c.node)), e = Int(ts_node_end_byte(c.node))
            raw.append(HighlightSpan(range: s..<e, token: token(forCaptureName: name)))
        }
    }
    return resolveOverlaps(raw)   // later/narrower wins; returns sorted, non-overlapping
}
```

**Acceptance check:** test parses `let x = "hi" // c` and asserts spans include `.keyword` over
`let`, `.string` over `"hi"`, and `.comment` over `// c`, with no overlapping ranges.

---

### Step 9 — Emit spans: visible-region-first, then backfill (P5/P6)

**Goal:** stream spans so the renderer colors the visible range immediately, then fills the rest.

**Do:**
1. `func highlight(visible: Range<Int>) async`: ensure a tree exists (`parseFull` if needed), compute
   spans for `visible` **first** and `emit.yield(...)`, then in a background-priority loop compute
   spans for the rest of the file in chunks (e.g. 64 KB) and yield each chunk, checking
   `Task.isCancelled` between chunks so a new edit/scroll preempts the backfill.
2. `HighlightController` (Step 11) drives this: on first attach call `highlight(visible:)`; on edit
   call `applyEdit` then `highlight(visible:)` (visible range only for P6); on scroll call
   `highlight(visible:)` for the new range. Always cancel the previous backfill `Task` first.

**Code sketch:**
```swift
func highlight(visible: Range<Int>) async {
    if tree == nil { await parseFull() }
    emit.yield(spans(in: visible))                 // P5/P6: visible first
    var lo = 0
    while lo < buffer.byteCount {
        if Task.isCancelled { return }
        let hi = min(lo + 64*1024, buffer.byteCount)
        if !(lo..<hi).overlaps(visible) { emit.yield(spans(in: lo..<hi)) }
        lo = hi
        await Task.yield()
    }
}
```

**Acceptance check:**
- **P5:** test opens `source.swift` (10,000 lines), measures wall time from `highlight(visible:)`
  call to the **first** yielded batch; asserts `< 100 ms`.
- **P6:** after a warm parse, apply a single-character edit then `highlight(visible:)` over a ~60-line
  visible window; assert end-to-end `< 5 ms` and that only the visible batch is needed to recolor.

---

### Step 10 — Graceful degradation by size (seam to PRP-10)

**Goal:** on giant files, automatically reduce work so typing/scroll never stall.

**Do:**
1. In `HighlightSink.swift` define `public enum HighlightMode: Sendable { case full, visibleOnly, disabled }`.
2. `HighlightController` holds a `mode`. Default selection inside HighlightKit: if `buffer.byteCount`
   exceeds a threshold constant `HighlightController.visibleOnlyThreshold` (e.g. 5 MB) →
   `.visibleOnly` (skip the backfill loop in Step 9; only ever query the visible range); above a
   second `disabledThreshold` (e.g. 50 MB) → `.disabled` (emit nothing; renderer shows plain text).
3. **Seam:** expose `func setMode(_:)`. Document that **PRP-10 ProfileKit owns the real decision** —
   it will compute a `Policy` from the `DocumentProfile` and call `setMode`. The thresholds here are
   only a self-contained default so HighlightKit works standalone; PRP-10 may override them.

**Code sketch:**
```swift
public enum HighlightMode: Sendable { case full, visibleOnly, disabled }

extension HighlightController {
    static let visibleOnlyThreshold = 5  * 1024 * 1024
    static let disabledThreshold    = 50 * 1024 * 1024
    /// Seam for PRP-10: ProfileKit calls this with the tier-derived mode.
    public func setMode(_ m: HighlightMode) { self.mode = m }
    func defaultMode(forByteCount n: Int) -> HighlightMode {
        if n >= Self.disabledThreshold { return .disabled }
        if n >= Self.visibleOnlyThreshold { return .visibleOnly }
        return .full
    }
}
```
In `highlight(visible:)`: if `mode == .disabled` return immediately; if `.visibleOnly` yield the
visible batch and **skip** the backfill loop.

**Acceptance check:** test with a synthetic 60 MB buffer asserts `defaultMode == .disabled` and that
`highlight(visible:)` yields nothing; a 10 MB buffer asserts `.visibleOnly` and that only one
(visible) batch is yielded.

---

### Step 11 — `HighlightSink` seam + live theme switch

**Goal:** deliver spans to RenderKit and recolor instantly on theme change without re-parsing.

**Do:**
1. In `HighlightSink.swift`: `public protocol HighlightSink: AnyObject, Sendable { @MainActor func apply(spans: [HighlightSpan], theme: Theme) }`. RenderKit conforms; it converts `ThemeToken` →
   `NSColor` via the supplied `Theme` and paints the visible range's attributes.
2. `HighlightController` consumes `engine.spans` in a `Task`, caches the latest spans per chunk, and
   calls `sink.apply(spans:theme:)` on the main actor. It stores the current `Theme`.
3. `func setTheme(_ t: Theme)`: update stored theme and **re-apply cached spans with the new theme** —
   no re-parse, no new query (colors are a render-time function of token+theme). This satisfies
   "switching theme recolors immediately."

**Code sketch:**
```swift
public protocol HighlightSink: AnyObject, Sendable {
    @MainActor func apply(spans: [HighlightSpan], theme: Theme)
}

public final class HighlightController {
    private var theme: Theme
    private var cached: [HighlightSpan] = []
    private weak var sink: HighlightSink?
    private var pump: Task<Void, Never>?

    func start() {
        pump = Task { [engine, weak self] in
            for await batch in engine.spans {
                guard let self else { return }
                self.cached.append(contentsOf: batch)
                let t = self.theme
                await MainActor.run { self.sink?.apply(spans: batch, theme: t) }
            }
        }
    }
    public func setTheme(_ t: Theme) {
        theme = t
        let snapshot = cached
        Task { @MainActor in self.sink?.apply(spans: snapshot, theme: t) } // recolor, no re-parse
    }
}
```

**Acceptance check:** a fake `HighlightSink` records `apply` calls. Test: highlight a fixture, then
`setTheme(.defaultDark)`; assert `apply` is called again with the **same spans** and the new theme,
and that no `parseFull`/`applyEdit` ran in between (spy a parse counter).

---

## 7. Tests

All under `Editor/Tests/HighlightKitTests/`.

**`HighlightEngineTests.swift`**
- `testLanguageSelectionByExtension` — Step 2 registry resolves `.swift`/`.json`, nil for unknown.
- `testFirstFullParseProducesTree` — Step 5.
- `testSpansForBasicSwift` — Step 8: keyword/string/comment captured, non-overlapping.
- `testIncrementalEditGrowsTree` — Step 6: insert keyword, tree end_byte grows.
- `testVisibleFirstEmission` — Step 9: first yielded batch covers the visible range before any other.
- `testP5FirstPaintUnder100ms` — perf: 10k-line `source.swift`, time to first batch `< 100 ms`
  (`measure` / `XCTClock`; assert on median).
- `testP6IncrementalUnder5ms` — perf: warm parse, single-char edit + visible re-highlight `< 5 ms`.
- `testDegradationDisabledOnHugeBuffer` / `testDegradationVisibleOnly` — Step 10 thresholds.
- `testNoLeaks` — run under ASan; create/destroy engines in a loop, assert no growth.

**`ThemeTests.swift`**
- `testCaptureNameMapping` — Step 7 (`keyword`, dotted names, unknown→other).
- `testThemeColorsDistinct` — default themes give distinct colors per token.
- `testThemeSwitchRecolorsWithoutReparse` — Step 11 spy: same spans, new theme, parse count unchanged.

> Perf tests gate on the reference corpus from PRP-01 (`Bench/corpus/source.swift`). If absent, the
> test generates an equivalent 10k-line Swift file into `Fixtures/` once.

---

## 8. Definition of done

- [ ] `CTreeSitter` + `CTreeSitterGrammars` targets build via `swift build`; `import CTreeSitter`
      works from Swift.
- [ ] Grammars for **Swift, JSON, JavaScript, Python, C** load; `Languages.forFileName` selects by
      extension; unknown extensions return `nil` (plain text, no crash).
- [ ] First full parse and **incremental** re-parse via `ts_tree_edit` + `ts_parser_parse(old)` work;
      single-keystroke edits recolor the **visible region only**.
- [ ] Spans are produced by `ts_query_cursor_set_byte_range` + `ts_query_cursor_exec` and mapped
      through capture names to `HighlightToken`s; overlaps resolved deterministically.
- [ ] All parsing/querying runs on the `HighlightEngine` **actor**; the main thread never touches a
      `TSTree`/`TSParser`. Spans publish via `AsyncStream`; renderer gets visible range first.
- [ ] **P5** first paint of 10k-line file `< 100 ms`; **P6** single-keystroke re-highlight `< 5 ms` —
      both asserted by passing tests.
- [ ] Graceful degradation: `.visibleOnly` and `.disabled` modes selected automatically by size, with
      a documented `setMode` seam for **PRP-10**.
- [ ] Theme switch recolors via cached spans with **no re-parse** (asserted).
- [ ] No memory leaks under `swift test --sanitize=address`.
- [ ] All §7 tests pass.

---

## 9. Manual verification

Run from `Editor/`:

```sh
# 1. Build the C targets + module
swift build

# 2. Run the full suite incl. perf + leak checks
swift test --sanitize=address 2>&1 | tee /tmp/hk-test.log

# 3. Confirm the two perf targets explicitly
swift test --filter HighlightEngineTests/testP5FirstPaintUnder100ms
swift test --filter HighlightEngineTests/testP6IncrementalUnder5ms
```

**What proves success:**
- `swift build` finishes with no C/Swift errors (Step 1–2 wired correctly).
- `testP5…` and `testP6…` pass — their assertions print the measured medians; expect `< 100 ms` and
  `< 5 ms` respectively in the log.
- `testThemeSwitchRecolorsWithoutReparse` passes — proves instant recolor without re-parsing.
- ASan run shows no leak reports for HighlightKit.
- Eyeball: in the running app (after PRP-02/PRP-08 wiring), open `Bench/corpus/source.swift`; keywords
  and strings color in within a frame, typing stays smooth, and toggling theme repaints instantly.
  Open `Bench/corpus/huge.log` (1 GB) — color is `.disabled`, typing/scroll stay fast.
```
