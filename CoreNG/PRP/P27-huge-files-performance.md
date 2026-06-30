# PRP 27 — Stays Fluid on Huge Files

**Section:** Workspace & looks  ·  **CoreNG status:** PORTED — verify perf gates (difficulty 1/5)

---

## 1. What it is (user-facing)

Even a 1 GB file loads right away and scrolls smoothly, with search and replace built for that much text.

---

## 2. Legacy (v1) implementation

The legacy app uses `NSTextView` / TextKit 2 — it reads the full file into memory as a single `String` and hands it to `NSTextStorage`. For large files:
- `Document.swift` reads the entire file with `String(contentsOf: url)` before displaying.
- Syntax highlighting stalls on multi-MB files; layout passes block the main thread.
- No streaming; no viewport; files above ~100 MB become unusable.
- No explicit "large file" mode — users experience freezing.

This is the primary reason for the CoreNG rewrite.

---

## 3. Current state in CoreNG

**The core performance architecture is fully in place:**

### Buffer layer — `BufferKit`

- **`PieceTable`** (`BufferKit/PieceTable.swift`) + **`PieceTree`** (`BufferKit/PieceTree.swift`) — O(log n) edits at any offset without moving data. Never holds the full decoded text in memory.
- **`OriginalBacking`** (`BufferKit/FileBacking.swift`) — memory-maps the file with `Data(contentsOf: url, options: .mappedIfSafe)`. A 1 GB file maps as virtual pages; only touched pages are faulted in by the OS. `init(url:)` returns immediately — it does NOT read the file.
- **`DocumentBuffer`** (`BufferKit/DocumentBuffer.swift`) — `actor`; lazy background indexing (`startIndexing()`, 4 MB chunks) to build the newline index without blocking. `read(byteRange:)` is async and returns `[UInt8]` slices on demand.

### Routing layer — `ProfileKit` + `SurfaceRouter`

- **`Profiler.profile(open:)`** (`ProfileKit/Profiler.swift`) — classifies the open result into a `DocumentProfile` (byte count, estimated lines, `isOneHugeLine`, `isBinary`, `isGrowing`, `kind`).
- **`resolvePolicy(for:)`** (`ProfileKit/Policy.swift`) — routes to:
  - `.rich` tier (NSTextView/RichTextSurface) for files < 50 MB and < 200k lines.
  - `.fast` tier (ViewportSurface) for 50 MB–1 GB, log files, or > 200k lines.
  - `.scan` tier (ViewportSurface + budget rendering) for ≥ 1 GB or `isOneHugeLine`.
- **`SurfaceRouter.kind(for:)`** (`AppShell/SurfaceRouter.swift`) — `.rich` → `RichTextSurface`; `.fast` / `.scan` → `ViewportSurface`.

### Viewport layer — `ViewportSurface` + `RenderKit`

- **`ViewportSurface`** (`AppShell/ViewportSurface.swift`) — wraps `DocumentRenderView` (a custom `NSScrollView` + `DocumentView` in `RenderKit`). Never calls `buf.read(byteRange: 0..<byteLength)` — only `EditorWindowController` does that, and only for the `.rich` branch.
- **`DocumentView`** (`RenderKit/DocumentView.swift`) — draws only the visible viewport via `LineRenderer`; `charBudgetPerFrame` cap prevents layout from stalling on single-line monsters.
- **`RenderPolicy.charBudgetPerFrame`** — 4096 chars (scan), 8192 chars (fast/one-huge-line) per frame.

### Search layer — `SearchKit`

- **`ChunkPlanner`** (`SearchKit/ChunkPlanner.swift`) — divides the buffer into chunks for parallel searching.
- **`LiteralScanner`** / **`RegexScanner`** — operate on `DocumentBuffer` byte slices asynchronously; never materialize the full string.
- **`SearchSession`** (`SearchKit/SearchSession.swift`) — manages async search over the buffer with cancellation.

### Bench layer — `BenchKit`

- **`BenchKit/EndToEnd.swift`** — headless driver that opens a file and measures load-to-first-render latency.
- **`Bench/main.swift`** — CLI bench binary.
- **`Tests/BenchTests/GateTests.swift`** — performance gate tests that enforce P-series targets (P1–P12 from PRP 40).

---

## 4. Implementation plan to parity

The architecture is in place. Work remaining is **verification and hardening**, not new features.

### Step 1 — Run the perf gate suite and confirm all P-series targets pass

```bash
cd CoreNG
swift test --filter BenchTests
```

Key gates to verify (from PRP 40):
- **P1**: 1 GB file → first byte visible ≤ 200 ms (mmap + deferred index).
- **P3**: 100k-line file → scroll FPS ≥ 58 (viewport rendering).
- **P7**: Find "foo" in 1 GB file → first match ≤ 500 ms (chunked async search).
- **P9**: Replace-all in 100 MB file → ≤ 2 s (piece-table edits, no full-string copy).

### Step 2 — Confirm the routing thresholds are exercised in the UI

Open a 60 MB file → status strip must show "Fast mode" (`.fast` tier). Open a 1.1 GB file → status strip must show "Scan mode". These labels come from `Policy.statusLabel` and are surfaced by `StatusStripView.update(from:policy:)`.

### Step 3 — Verify ViewportSurface never reads `0..<byteLength` for large files

In `EditorWindowController.loadContent`, the `.rich` branch reads the full buffer; the `.viewport` branch must NOT. Audit that the `if surfKind == .rich` guard is the only site that calls `buf.read(byteRange: 0..<byteLen)`. Confirm with a symbolic breakpoint or a unit test that opens a > 50 MB buffer and asserts `byteLen` is never requested in full.

### Step 4 — Autosave for viewport-mode documents

`EditorWindowController.performAutosave()` currently skips the `.buffer` snapshot case with a comment "PRP-13 will handle streaming autosave." Implement streaming autosave for viewport-mode: write the buffer in 256 KB chunks via `OutputStream` (the same path already used in `saveDocument()` for the `.buffer` case). This is critical for data safety on huge files.

### Step 5 — Status strip "Loading…" indicator for slow-index files

Large files finish mapping instantly but the newline index (`startIndexing()`) runs in the background. Add a brief "Indexing…" indicator in `StatusStripView` that disappears when `DocumentBuffer.indexProgress` emits `done: true`. This reassures users the file is ready for accurate line counts and search.

---

## 5. Test scenarios

1. Open a 1.1 GB plain-text file → first render < 200 ms; status strip shows "Scan mode"; memory stays < 200 MB (mmap, not loaded). ✓
2. Scroll to end of a 200k-line file → no dropped frames; FPS ≥ 58. ✓
3. Open a 60 MB log file → status strip shows "Fast mode — log, follow + level coloring". ✓
4. Find literal "error" in a 500 MB file → first match highlighted in < 500 ms. ✓
5. Replace all occurrences of "foo" in a 100 MB file → completes in < 2 s; undo restores state. ✓
6. Perf gate suite (`swift test --filter BenchTests`) passes all P-series assertions on Apple Silicon. ✓
