# PRP-10 — Adaptive Engine Tiers (ProfileKit)

| | |
|---|---|
| **ID** | PRP-10 |
| **Title** | Adaptive engine tiers: DocumentProfile, Policy resolver, EditorEngine tiers |
| **Module(s)** | `ProfileKit/` (new). Wires `RenderKit` (PRP-02), `FileKit` (PRP-04), `HighlightKit` (PRP-05), `SearchKit` (PRP-06) over the one `DocumentBuffer` from `BufferKit` (PRP-01). |
| **Depends on** | PRP-02 (render), PRP-04 (file io), PRP-05 (highlight), PRP-06 (search). Transitively PRP-01 (buffer). |
| **Status** | TODO |

---

## 2. Objective

Deliver the **adaptive engine-tier system**: instead of running one fixed pipeline for every
file, ProfileKit computes **cheap signals** about a file at open time (`DocumentProfile`), maps
them through **one policy table** (`Policy` resolver) to a behavior set — **engine tier**,
**enabled capabilities**, **view mode**, **highlight strategy** — and exposes the chosen tier as
an `EditorEngine` that the UI drives. The **same `DocumentBuffer` is injected into every tier**;
only the *feature/render policy* swaps. This is the central design idea: one profiler + one policy
table keeps the editor from fragmenting into many half-broken editors — every situation (minified
blob, 1 GB log, CSV, JSON, SQL dump, diff, binary, read-only, slow disk, growing log, generated
file) is just **another row in the table**, not another codebase.

---

## 3. Contract coverage

- `../PRP.md` §4 "Graceful degradation on giant files" — formalized into a deliberate **3-tier
  system** (Rich / Fast / Scan) selected automatically by profile, with the tier **shown** to the
  user and **overridable** to Rich. Satisfies "scales back automatically… never punished with a
  frozen window."
- `../PRP.md` §1 "clean extension seams" — the `EditorEngine` protocol, `Capability` enum, and the
  `Policy` table are the seams: new file situations attach as new policy rows / capability flags,
  not new editors. No higher-level product logic lives here.
- `../PRP.md` §2 "Typing feels instant… including very large files" / §6 "Never blocks" — edits
  stay cheap in **all** tiers (a single insert is O(log n) via the piece table regardless of size);
  only feature richness tiers down, never the ability to type. Supports **promotion**: a Fast file
  that begins to be edited can warm up more features on demand.
- `../PRP.md` §3 "Open anything… binary opens in a safe readable form" — binary → hex Scan tier;
  read-only files → edit chrome dropped; slow/network disk → aggressive async open.
- Perf: contributes to **P2** (1 GB open: Fast/Scan tier avoids full highlight + full layout),
  **P3/P4** (1 M lines: Fast viewport render, no whole-file highlight), **P9** (≤1.5× file size
  resident: Scan keeps mmap+viewport, no eager materialization). Asserts the **selection logic**,
  not the underlying perf (those are owned by PRP-01/02/05/06).

### Owner overrides honored (PRP-00 §2 "Locked simplifications")

- **NO power / battery / thermal tier.** Performance is always maximum, one mode. The profiler
  MUST NOT branch on power source, energy budget, or fps throttle.
- **NO line-ending tier / mode.** Line endings are detected once and **LF-normalized internally**
  (single path, owned by PRP-04). The profiler MUST NOT create LF/CRLF/CR view modes. It MAY
  record the detected ending as an informational field only (passed through from FileKit).

---

## 4. Background the executor needs

You do not need to know AppKit for this PRP — ProfileKit is plain Swift logic plus thin protocol
adapters over the four kits. Key concepts:

### 4.1 The three tiers (from PRP-00 §7 glossary, spelled out)

| Tier | When | Render | Highlight | Edit | Search |
|---|---|---|---|---|---|
| **Rich** | Code-like file under ~50–100 MB | Full viewport layout, **soft-wrap**, invisibles available | Full **tree-sitter**, incremental, whole-file parse tree | Multi-cursor, auto-indent, full undo, all edit chrome | In-memory + streaming |
| **Fast** | Large line-oriented file (1 GB log, 1 M-line text) | Viewport-only, **no wrap** (horizontal scroll), gutter line numbers | **Visible-region-only** or **none** (e.g. log level coloring via cheap regex, not tree-sitter) | Typing + single undo stay cheap; rich features off until promoted | **Streaming** mmap scan, line-jump, tail/follow |
| **Scan / Raw** | ≥ ~1 GB, OR pathological one-huge-line / minified, OR binary | **mmap + char-budget viewport** (cap chars laid out per frame); hex grid for binary | None | Read-mostly (edits allowed but no chrome); typing still cheap | **Search-first** streaming scan |

The buffer is identical in all three — `DocumentBuffer` (an `actor`, PRP-01). Only what the UI is
allowed to ask for, and how the renderer lays out, differs.

### 4.2 Cheap signals only

The profiler must be **cheap** — it runs in the open path and must not read the whole file. Allowed
inputs: file size (`stat`), extension, **a single head sample** (first ~64 KB, already mmap'd by
PRP-04's open pipeline), writability (`access(2)` / file attributes), encoding + binary verdict
(already produced by PRP-04's encoding detection), and source hints passed in from FileKit
(volume type, "file is growing" from the FS watcher). Average/max line length is estimated **from
the head sample only**, never by scanning the whole file. If the head sample is one huge line with
no newline, that alone classifies the file as pathological (Scan).

### 4.3 APIs / types you build on (already delivered by deps)

- **PRP-01 `BufferKit`**: `actor DocumentBuffer` — `func bytes(in: Range<Int>) async -> [UInt8]`,
  `var byteCount: Int`, line index queries. You receive an instance; you do not create it.
- **PRP-02 `RenderKit`**: a viewport `NSView` driven by a render config (wrap on/off, invisibles,
  char budget). You pass it a `RenderPolicy` value; you do not subclass it.
- **PRP-04 `FileKit`**: `struct OpenResult` carrying `byteCount`, `url`, `encoding`,
  `isBinary`, `lineEnding`, `isWritable`, `headSample: [UInt8]`, and `SourceHints`
  (`isSlowVolume`, `isGrowing`). You consume this; FileKit calls you after open.
- **PRP-05 `HighlightKit`**: `enum HighlightStrategy { case full(language:), visibleOnly(language:), levelColoring, none }` and an actor that accepts a strategy.
- **PRP-06 `SearchKit`**: a streaming search actor that works on the buffer regardless of tier; you
  only toggle "search-first" UI affordances via capabilities.

### 4.4 Gotchas

- **Do not block.** Profiling reads only `stat` + the existing head sample; everything else is a
  pure function. No `async` file reads in the profiler itself.
- **Edits are always allowed.** Tiering down NEVER removes the ability to type. A capability being
  off means the **UI hides/greys the menu item**, not that an insert throws. Inserts route to the
  same buffer in all tiers.
- **No tier silently missing a menu item that crashes.** The UI asks `engine.supports(.x)` before
  showing/enabling a command. Every command in AppShell (PRP-08) MUST be gated on a capability.
- **Show, don't hide, the choice.** The engine exposes `tier` + a human string
  ("Fast mode — highlighting limited") for the status UI, and accepts a user override to Rich.
- Content sniffing is **best-effort and never fatal** (PRP-00 §6 "errors are values"): an
  unrecognized file falls through to a plain-text default, not an error.

---

## 5. Files

Create:

- `Editor/Sources/ProfileKit/DocumentProfile.swift` — the profile struct + content-sniff classifier.
- `Editor/Sources/ProfileKit/Capability.swift` — the `Capability` `OptionSet`.
- `Editor/Sources/ProfileKit/Policy.swift` — `Policy` struct + `resolvePolicy(for:)` resolver + the situations table encoded as rules.
- `Editor/Sources/ProfileKit/EditorEngine.swift` — the `EditorEngine` protocol + `ViewMode`, `EngineTier`, `RenderPolicy`.
- `Editor/Sources/ProfileKit/Engines/RichEngine.swift` — Rich tier.
- `Editor/Sources/ProfileKit/Engines/FastEngine.swift` — Fast tier (with promotion).
- `Editor/Sources/ProfileKit/Engines/ScanEngine.swift` — Scan/Raw tier (incl. hex for binary).
- `Editor/Sources/ProfileKit/EngineFactory.swift` — `makeEngine(buffer:policy:deps:)` factory + user override entry point.
- `Editor/Sources/ProfileKit/Profiler.swift` — `profile(open:) -> DocumentProfile` (pure, cheap).

Modify:

- `Editor/Package.swift` — add the `ProfileKit` target and its test target; declare deps on
  `BufferKit`, `RenderKit`, `FileKit`, `HighlightKit`, `SearchKit`.

Tests (see §7):

- `Editor/Tests/ProfileKitTests/ProfilerTests.swift`
- `Editor/Tests/ProfileKitTests/PolicyResolverTests.swift`
- `Editor/Tests/ProfileKitTests/CapabilityGatingTests.swift`
- `Editor/Tests/ProfileKitTests/PromotionAndOverrideTests.swift`

---

## 6. Steps

### Step 1 — Add the ProfileKit target

**Goal:** A buildable empty `ProfileKit` module wired to its four upstream kits.

**Do:**
1. In `Editor/Package.swift`, add a library target `ProfileKit` with
   `dependencies: ["BufferKit", "RenderKit", "FileKit", "HighlightKit", "SearchKit"]`.
2. Add a test target `ProfileKitTests` depending on `["ProfileKit"]`.
3. Add `ProfileKit` to the package `products` so the Xcode app target can link it.
4. Create an empty `Editor/Sources/ProfileKit/Placeholder.swift` so the module compiles.

**Code sketch:**
```swift
.target(
    name: "ProfileKit",
    dependencies: ["BufferKit", "RenderKit", "FileKit", "HighlightKit", "SearchKit"]),
.testTarget(name: "ProfileKitTests", dependencies: ["ProfileKit"]),
```

**Acceptance check:** `swift build --target ProfileKit` succeeds from `Editor/`.

---

### Step 2 — `Capability` set

**Goal:** Define the closed set of features the UI may query, as an `OptionSet`.

**Do:**
1. Create `Capability.swift` with an `OptionSet` enumerating every feature a tier can expose.
2. Include exactly the features named by the spec: `multiCursor`, `autoIndent`, `softWrap`,
   `invisibles`, `syntaxHighlight`, `fullUndo`, `columnSelect`, `tailFollow`, `lineJump`,
   `streamingSearch`, `searchFirstUI`, `hexView`, `columnView`, `folding`, `validate`,
   `statementNav`, `hunkColoring`, `levelColoring`, `editChrome`.
3. Add convenience static sets `richDefaults`, `fastDefaults`, `scanDefaults`.

**Code sketch:**
```swift
public struct Capability: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let multiCursor      = Capability(rawValue: 1 << 0)
    public static let autoIndent       = Capability(rawValue: 1 << 1)
    public static let softWrap         = Capability(rawValue: 1 << 2)
    public static let invisibles       = Capability(rawValue: 1 << 3)
    public static let syntaxHighlight  = Capability(rawValue: 1 << 4)
    public static let fullUndo         = Capability(rawValue: 1 << 5)
    public static let columnSelect     = Capability(rawValue: 1 << 6)
    public static let tailFollow       = Capability(rawValue: 1 << 7)
    public static let lineJump         = Capability(rawValue: 1 << 8)
    public static let streamingSearch  = Capability(rawValue: 1 << 9)
    public static let searchFirstUI    = Capability(rawValue: 1 << 10)
    public static let hexView          = Capability(rawValue: 1 << 11)
    public static let columnView       = Capability(rawValue: 1 << 12)  // CSV seam
    public static let folding          = Capability(rawValue: 1 << 13)  // json/xml/yaml seam
    public static let validate         = Capability(rawValue: 1 << 14)  // json/xml seam
    public static let statementNav     = Capability(rawValue: 1 << 15)  // sql-dump seam
    public static let hunkColoring     = Capability(rawValue: 1 << 16)  // diff/patch seam
    public static let levelColoring    = Capability(rawValue: 1 << 17)  // log seam
    public static let editChrome       = Capability(rawValue: 1 << 18)  // caret/selection chrome

    public static let richDefaults: Capability = [
        .multiCursor, .autoIndent, .softWrap, .invisibles, .syntaxHighlight,
        .fullUndo, .columnSelect, .lineJump, .streamingSearch, .editChrome]
    public static let fastDefaults: Capability = [
        .lineJump, .streamingSearch, .tailFollow, .editChrome]
    public static let scanDefaults: Capability = [
        .lineJump, .streamingSearch, .searchFirstUI]
}
```

**Acceptance check:** A unit test constructs `.richDefaults` and asserts
`.richDefaults.contains(.multiCursor) == true` and `.scanDefaults.contains(.multiCursor) == false`.

---

### Step 3 — `DocumentProfile` struct + content sniff

**Goal:** The cheap-signals struct and the content classifier, computed without scanning the file.

**Do:**
1. Create `DocumentProfile.swift`.
2. Define `enum ContentKind { case code, data, log, csv, json, xml, sqlDump, diff, binary, plain }`.
3. Define `struct DocumentProfile` with the fields below.
4. Add `static func sniff(extension ext: String, headSample: [UInt8], isBinary: Bool) -> ContentKind`
   — a pure function: if `isBinary` → `.binary`; else dispatch on extension first, then a content
   sniff of the head sample (e.g. starts with `{`/`[` → json, `<?xml`/`<` → xml, `diff --git`/`@@ `
   → diff, `INSERT INTO`/`CREATE TABLE` → sqlDump, has many commas per line → csv, looks like
   timestamped lines → log). Unknown → `.plain` (or `.code` if extension is a known code ext).
5. Add `static func lineShape(headSample:) -> (avg: Int, max: Int, hasNewline: Bool)` estimating
   average and max line length from the head sample only.

**Code sketch:**
```swift
public enum ContentKind: Sendable {
    case code, data, log, csv, json, xml, sqlDump, diff, binary, plain
}

public struct DocumentProfile: Sendable {
    public let byteCount: Int
    public let ext: String
    public let kind: ContentKind
    public let avgLineLength: Int
    public let maxLineLength: Int          // estimated from head sample
    public let hasNewlineInHead: Bool      // false => one-huge-line / minified suspicion
    public let isWritable: Bool
    public let isBinary: Bool
    public let encoding: String            // informational, from FileKit
    public let lineEnding: String          // informational only — NO tier branches on this
    public let isSlowVolume: Bool          // network / slow disk hint
    public let isGrowing: Bool             // actively-growing log (from FS watcher)
    public let isGenerated: Bool           // generated / lock file (name heuristic)

    /// True when the head is one enormous line with no newline (minified/pathological).
    public var isOneHugeLine: Bool { !hasNewlineInHead || maxLineLength > 100_000 }
}
```

**Acceptance check:** Unit tests: `sniff(extension:"json", headSample:Array("{\"a\":1}".utf8), isBinary:false) == .json`;
a 200 KB head sample with no `\n` yields `isOneHugeLine == true`; random bytes with `isBinary:true`
yield `.binary`.

---

### Step 4 — `Profiler` (cheap, pure entry point)

**Goal:** Turn a FileKit `OpenResult` into a `DocumentProfile` cheaply.

**Do:**
1. Create `Profiler.swift` with `enum Profiler { static func profile(open: OpenResult) -> DocumentProfile }`.
2. Compute `kind` via `DocumentProfile.sniff`, `lineShape` via the head sample, `isGenerated` via a
   filename heuristic (`*.lock`, `package-lock.json`, `*.min.js`, `*.generated.*`, paths under
   `node_modules`).
3. Populate informational fields (`encoding`, `lineEnding`, `isSlowVolume`, `isGrowing`,
   `isWritable`, `isBinary`) straight from `OpenResult` — no extra I/O.

**Code sketch:**
```swift
public enum Profiler {
    public static func profile(open r: OpenResult) -> DocumentProfile {
        let shape = DocumentProfile.lineShape(headSample: r.headSample)
        let kind = DocumentProfile.sniff(extension: r.url.pathExtension.lowercased(),
                                         headSample: r.headSample, isBinary: r.isBinary)
        return DocumentProfile(
            byteCount: r.byteCount, ext: r.url.pathExtension.lowercased(), kind: kind,
            avgLineLength: shape.avg, maxLineLength: shape.max, hasNewlineInHead: shape.hasNewline,
            isWritable: r.isWritable, isBinary: r.isBinary, encoding: r.encoding,
            lineEnding: r.lineEnding, isSlowVolume: r.hints.isSlowVolume,
            isGrowing: r.hints.isGrowing, isGenerated: isGenerated(r.url))
    }
}
```

**Acceptance check:** A test passing a synthetic `OpenResult` for a 1 GB `.log` produces a profile
with `kind == .log`, `byteCount == 1<<30`, and runs in < 1 ms (pure function, no file read).

---

### Step 5 — `EditorEngine` protocol + tier/view/render types

**Goal:** The one protocol all three tiers implement, with the same buffer injected.

**Do:**
1. Create `EditorEngine.swift`.
2. Define `enum EngineTier: String, Sendable { case rich, fast, scan }`.
3. Define `enum ViewMode: Sendable { case text, hex, columns, follow }`.
4. Define `struct RenderPolicy` (wrap, invisibles, charBudget) passed to RenderKit.
5. Define the protocol with: read access to `buffer`, `tier`, `capabilities`, a human `statusLabel`,
   `supports(_:)`, `render(viewport:)`, edit hooks (`insert`, `delete` — cheap in all tiers),
   `search(_:)` returning the streaming results, and `promote()` hook.

**Code sketch:**
```swift
public struct RenderPolicy: Sendable {
    public var softWrap: Bool
    public var showInvisibles: Bool
    public var charBudgetPerFrame: Int?   // nil = unlimited (Rich); set for Scan
}

public protocol EditorEngine: AnyObject, Sendable {
    var buffer: DocumentBuffer { get }          // SAME instance across tiers
    var tier: EngineTier { get }
    var capabilities: Capability { get }
    var statusLabel: String { get }             // e.g. "Fast mode — highlighting limited"

    func supports(_ cap: Capability) -> Bool    // default: capabilities.contains(cap)

    func render(viewport: Range<Int>) async -> RenderedLines
    func insert(_ bytes: [UInt8], at offset: Int) async   // cheap in ALL tiers
    func delete(_ range: Range<Int>) async                // cheap in ALL tiers
    func search(_ query: SearchQuery) -> AsyncStream<SearchHit>

    /// Warm up more features on demand (Fast→richer) once a read-mostly file is edited.
    func promote() async -> EditorEngine
}

public extension EditorEngine {
    func supports(_ cap: Capability) -> Bool { capabilities.contains(cap) }
}
```

**Acceptance check:** Module compiles; a test conforms a stub class to `EditorEngine` and confirms
`supports(.multiCursor)` defaults to `capabilities.contains(.multiCursor)`.

---

### Step 6 — `Policy` struct + `resolvePolicy(for:)` resolver (the one table)

**Goal:** The single function mapping any profile to a full behavior set — the heart of the PRP.

**Do:**
1. Create `Policy.swift`.
2. Define `struct Policy { tier; capabilities; viewMode; render: RenderPolicy; highlight: HighlightStrategy; statusLabel }`.
3. Implement `func resolvePolicy(for p: DocumentProfile) -> Policy` as an ordered rule chain:
   the FIRST matching rule wins (most-constraining first). Encode the **situations table** (§6.7)
   as these rules. Size thresholds: Scan ≥ 1 GB, Fast ≥ 50 MB (or 1 M-line shape), else Rich.
4. Layer **situation refinements** on top of the base tier: e.g. a `.log` file in Fast adds
   `.tailFollow` + `.levelColoring`; `.csv` adds `.columnView`; `.json`/`.xml` add `.folding` +
   `.validate`; read-only drops `.editChrome` + edit capabilities; growing adds `.tailFollow` +
   follow view; slow volume sets an async-aggressive flag (carried in `statusLabel`/render).
5. Always set a human `statusLabel` describing the choice.

**Code sketch:**
```swift
public struct Policy: Sendable {
    public var tier: EngineTier
    public var capabilities: Capability
    public var viewMode: ViewMode
    public var render: RenderPolicy
    public var highlight: HighlightStrategy
    public var statusLabel: String
}

public func resolvePolicy(for p: DocumentProfile) -> Policy {
    // 1. Binary -> hex Scan, search-first, read-mostly.
    if p.isBinary {
        return Policy(tier: .scan, capabilities: [.scanDefaults, .hexView],
                      viewMode: .hex,
                      render: RenderPolicy(softWrap: false, showInvisibles: false,
                                           charBudgetPerFrame: 4_096),
                      highlight: .none, statusLabel: "Binary — hex view, read-mostly")
    }
    // 2. Pathological one-huge-line / minified -> char-budget Scan viewport.
    if p.isOneHugeLine {
        return Policy(tier: .scan, capabilities: .scanDefaults, viewMode: .text,
                      render: RenderPolicy(softWrap: false, showInvisibles: false,
                                           charBudgetPerFrame: 8_192),
                      highlight: .none,
                      statusLabel: "Scan mode — one very long line, layout budgeted")
    }
    // 3. Huge file -> Scan, search-first.
    if p.byteCount >= 1_000_000_000 {
        return refine(base: scanBase(p), with: p)
    }
    // 4. Large / line-oriented -> Fast.
    if p.byteCount >= 50_000_000 || p.kind == .log {
        return refine(base: fastBase(p), with: p)
    }
    // 5. Default -> Rich.
    return refine(base: richBase(p), with: p)
}
```

`refine(base:with:)` applies the situation layer (read-only, log, csv, json/xml, sql, diff,
growing, slow-disk, generated). It NEVER adds a power or line-ending branch.

**Acceptance check:** See §7 `PolicyResolverTests` — one assertion per situations-table row.

---

### Step 7 — The situations table (encode as the rule data)

**Goal:** Make the owner-approved catalog explicit and testable. The table below is the spec the
`refine` rules in Step 6 must satisfy. Every row → at least one test in §7.

| Situation (signal) | Tier | View mode | Key capabilities added | Highlight | Status label |
|---|---|---|---|---|---|
| Code-like, < ~50 MB | Rich | text | multiCursor, autoIndent, softWrap, invisibles, fullUndo, columnSelect | `.full(language:)` | "Rich mode" |
| Minified / one-huge-line blob | Scan | text | searchFirstUI (char-budget viewport) | `.none` | "Scan mode — one very long line, layout budgeted" |
| Log (line-oriented) | Fast | follow if growing else text | tailFollow, levelColoring, lineJump | `.levelColoring` | "Fast mode — log, follow + level coloring" |
| CSV | Fast or Rich (by size) | columns | columnView (column-view seam) | base | "Column view — CSV" |
| JSON / XML / YAML | Rich (or Fast if large) | text | folding, validate (fold/validate seam) | `.full` or `.visibleOnly` | "Folding + validate available" |
| SQL dump | Fast | text | statementNav (statement nav) | `.visibleOnly`/`.none` | "Fast mode — SQL dump, statement nav" |
| Diff / patch | Rich (or Fast by size) | text | hunkColoring | `.full(diff)` | "Diff — hunk coloring" |
| Binary | Scan | hex | hexView, searchFirstUI | `.none` | "Binary — hex view, read-mostly" |
| Read-only | (size-derived tier) | (derived) | **drop** editChrome + edit caps | base | "Read-only" appended |
| Network / slow disk | (size-derived) | (derived) | aggressive async open flag | base | "Loading async (slow volume)" appended |
| Actively-growing log | Fast | follow | tailFollow + tail indexing | `.levelColoring` | "Following — tailing" appended |
| Generated / lock file | (size-derived) | (derived) | read-mostly hint (drop edit chrome) | base | "Generated — read-mostly" appended |

**Do:** Implement `refine` so each row's capabilities/view/highlight are produced from the matching
profile fields. Append situation suffixes to `statusLabel` rather than overwriting the base label.

**Acceptance check:** `PolicyResolverTests` has a named test per row asserting tier + presence of
the row's key capability + view mode + highlight strategy.

---

### Step 8 — Implement the three engines

**Goal:** Concrete `EditorEngine` types per tier, all sharing the injected buffer.

**Do:**
1. `RichEngine.swift`: full RenderKit config (wrap/invisibles), HighlightKit `.full`, EditKit
   multi-cursor/auto-indent enabled. `capabilities` from policy. `promote()` returns `self`.
2. `FastEngine.swift`: viewport render, no wrap, `.visibleOnly`/`.levelColoring`/`.none` highlight,
   tail/follow + line-jump. `promote()` builds and returns a `RichEngine` over the **same buffer**
   when invoked (warm-up on first edit of a read-mostly file).
   - **Tail/follow ring buffer (from SwiftTerm 1.11).** When `profile.isGrowing` and view is
     `.follow`, do NOT keep re-indexing the whole file as it grows. Maintain a fixed-capacity
     **circular buffer** of the most-recent N line-start offsets (modulo arithmetic, no
     reallocation on wrap); on each FS-watch append event, index only the newly-appended tail bytes
     and push their line starts into the ring. The follow viewport renders from the ring; older
     lines are still reachable via the full line index on scroll-up. Caps follow-mode memory/CPU to
     the tail regardless of total file size.
3. `ScanEngine.swift`: char-budget viewport; if profile `.binary`, render a **hex grid** view;
   search-first. `promote()` returns `self` (no promotion from Scan).
4. All three: `insert`/`delete` forward straight to `buffer` (cheap O(log n) in every tier);
   `search` forwards to SearchKit's streaming actor.

**Code sketch:**
```swift
public final class FastEngine: EditorEngine {
    public let buffer: DocumentBuffer
    public let tier: EngineTier = .fast
    public private(set) var capabilities: Capability
    public let statusLabel: String
    private let policy: Policy
    private let deps: EngineDeps

    init(buffer: DocumentBuffer, policy: Policy, deps: EngineDeps) {
        self.buffer = buffer; self.policy = policy; self.deps = deps
        self.capabilities = policy.capabilities; self.statusLabel = policy.statusLabel
    }
    public func insert(_ b: [UInt8], at o: Int) async { await buffer.insert(b, at: o) } // cheap
    public func delete(_ r: Range<Int>) async { await buffer.delete(r) }                // cheap
    public func render(viewport r: Range<Int>) async -> RenderedLines {
        await deps.renderer.layout(buffer: buffer, range: r, policy: policy.render)
    }
    public func search(_ q: SearchQuery) -> AsyncStream<SearchHit> { deps.search.run(q, on: buffer) }
    public func promote() async -> EditorEngine {                    // Fast -> Rich, SAME buffer
        let rich = resolvePolicy(for: deps.profile).promotedToRich()
        return RichEngine(buffer: buffer, policy: rich, deps: deps)
    }
}
```

**Acceptance check:** A test inserts into a `FastEngine` and reads the byte back from the buffer,
proving edits work in a non-Rich tier; then calls `promote()` and asserts the returned engine is
`.rich` and `.buffer ===` the original buffer.

---

### Step 9 — `EngineFactory` + user override

**Goal:** One entry point that picks and builds the engine, plus a "force Rich" override.

**Do:**
1. Create `EngineFactory.swift` with `struct EngineDeps { renderer; highlighter; search; profile }`.
2. `func makeEngine(buffer: DocumentBuffer, profile: DocumentProfile, deps: EngineDeps) -> EditorEngine`
   — calls `resolvePolicy(for: profile)`, switches on `policy.tier`, returns the matching engine.
3. `func makeEngine(forcingRich buffer:, profile:, deps:) -> EditorEngine` — user override: build a
   `RichEngine` from a Rich-coerced policy regardless of profile (the "let the user force Rich" path
   from PRP-00). The status label notes it is user-forced.

**Code sketch:**
```swift
public func makeEngine(buffer: DocumentBuffer, profile: DocumentProfile,
                       deps: EngineDeps) -> EditorEngine {
    let policy = resolvePolicy(for: profile)
    switch policy.tier {
    case .rich: return RichEngine(buffer: buffer, policy: policy, deps: deps)
    case .fast: return FastEngine(buffer: buffer, policy: policy, deps: deps)
    case .scan: return ScanEngine(buffer: buffer, policy: policy, deps: deps)
    }
}

public func makeEngine(forcingRich buffer: DocumentBuffer, profile: DocumentProfile,
                       deps: EngineDeps) -> EditorEngine {
    var policy = resolvePolicy(for: profile).coercedToRich()
    policy.statusLabel += " (forced Rich by user)"
    return RichEngine(buffer: buffer, policy: policy, deps: deps)
}
```

**Acceptance check:** `makeEngine` on a 1 GB `.log` profile returns a `.fast` engine; the same
profile through `makeEngine(forcingRich:)` returns a `.rich` engine whose `statusLabel` contains
"forced Rich".

---

## 7. Tests

`Editor/Tests/ProfileKitTests/ProfilerTests.swift`
- `testSniffJSON`, `testSniffXML`, `testSniffDiff`, `testSniffSQLDump`, `testSniffCSV`,
  `testSniffLog`, `testSniffCodeByExtension`, `testSniffBinary`, `testSniffUnknownFallsBackToPlain`.
- `testOneHugeLineDetectedFromHeadSample` — 200 KB head, no `\n` → `isOneHugeLine == true`.
- `testGeneratedFileHeuristic` — `package-lock.json`, `*.min.js` → `isGenerated == true`.
- `testProfileIsCheap` — building a profile for a synthetic 1 GB `OpenResult` does no file read.

`Editor/Tests/ProfileKitTests/PolicyResolverTests.swift` (one per situations-table row)
- `testCodeSmallIsRichFullHighlight`, `testMinifiedBlobIsScanCharBudget`,
  `testLogIsFastTailLevelColoring`, `testCSVGetsColumnView`, `testJSONGetsFoldingValidate`,
  `testSQLDumpIsFastStatementNav`, `testDiffGetsHunkColoring`, `testBinaryIsScanHex`,
  `testReadOnlyDropsEditChrome`, `testSlowVolumeAsyncFlag`, `testGrowingLogIsFollow`,
  `testGeneratedIsReadMostly`.
- `testThresholds` — <50 MB code → Rich; 50 MB–1 GB → Fast; ≥1 GB → Scan.
- `testNoPowerOrLineEndingBranch` — two profiles differing ONLY in `lineEnding` resolve to the
  **identical** policy (guards the owner override).

`Editor/Tests/ProfileKitTests/CapabilityGatingTests.swift`
- `testRichSupportsMultiCursor`, `testFastDoesNotSupportMultiCursor`,
  `testScanSupportsSearchFirst`, `testEveryEngineSupportsLineJump`.
- `testSupportsDefaultsToContains` — stub engine default `supports(_:)`.

`Editor/Tests/ProfileKitTests/PromotionAndOverrideTests.swift`
- `testEditWorksInFastTier` — insert into Fast engine, read byte back from buffer.
- `testEditWorksInScanTier` — insert into Scan engine, read byte back.
- `testPromotionKeepsSameBuffer` — `FastEngine.promote()` → `.rich` and `buffer ===` original.
- `testForceRichOverride` — `makeEngine(forcingRich:)` on a Fast-profile → `.rich` + label note.

---

## 8. Definition of done

- [ ] `ProfileKit` target builds and links `BufferKit`, `RenderKit`, `FileKit`, `HighlightKit`, `SearchKit`.
- [ ] `Capability` `OptionSet` defined with all spec features + `rich/fast/scanDefaults`.
- [ ] `DocumentProfile` defined with every field in §6 Step 3; `sniff` + `lineShape` + `isOneHugeLine` implemented and cheap.
- [ ] `Profiler.profile(open:)` is a pure, cheap function (no whole-file read).
- [ ] `EditorEngine` protocol + `EngineTier` + `ViewMode` + `RenderPolicy` defined; default `supports(_:)` provided.
- [ ] `resolvePolicy(for:)` implements the §7 situations table; first-match-wins; status labels set.
- [ ] `RichEngine`, `FastEngine`, `ScanEngine` implemented over the SAME injected buffer; edits cheap in all tiers.
- [ ] `FastEngine.promote()` returns a Rich engine on the same buffer (promotion seam).
- [ ] `EngineFactory.makeEngine` + `makeEngine(forcingRich:)` (user override) implemented.
- [ ] NO power/battery/thermal branch and NO line-ending tier exist anywhere (`testNoPowerOrLineEndingBranch` passes).
- [ ] All §7 tests pass.

---

## 9. Manual verification

Run from `Editor/`:

```sh
swift build --target ProfileKit
swift test --filter ProfileKitTests
```

Expected: build succeeds; all `ProfileKitTests` pass. Specifically confirm in the test log:

```
testThresholds ... passed
testNoPowerOrLineEndingBranch ... passed
testPromotionKeepsSameBuffer ... passed
testForceRichOverride ... passed
testEditWorksInFastTier ... passed
```

Then a one-line smoke print (added temporarily to a test or a small executable) proving the table:

```sh
swift run ProfileKitDemo /path/to/huge.log     # prints: tier=fast view=follow caps=[lineJump,streamingSearch,tailFollow,levelColoring,editChrome] label="Fast mode — log, follow + level coloring"
swift run ProfileKitDemo /path/to/binary.bin   # prints: tier=scan view=hex ... label="Binary — hex view, read-mostly"
```

Success = the printed `tier` / `viewMode` / `capabilities` / `statusLabel` match the situations
table in §7 for each reference-corpus file, and forcing Rich on `huge.log` flips it to
`tier=rich … (forced Rich by user)` while the underlying buffer instance is unchanged.
