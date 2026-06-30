# CODING-DOCTRINE — How the core is written

> **Audience: the AI that writes and maintains this code. No human will read the source.**
> This doctrine overrides the human-readability conventions in `PRPs/PRP-00-overview.md` §6
> (comments, naming-for-humans, doc-comments). Where they conflict, this file wins.

The core is **AI-authored, speed-first** software. Optimize for the machine and for the §7
performance bar — not for human reading comfort. Keep it simple, keep it non-repetitive, and
refactor continuously.

---

## 1. Priority order (when two rules collide, higher wins)

1. **Correctness** — passes every test in `PRPs/` and never corrupts user data. Non-negotiable.
2. **Speed** — meets or beats every `PRP.md` §7 target (P1–P12). The numbers *are* the product.
3. **DRY** — one source of truth; no copy-paste logic.
4. **KISS** — the simplest construct that does the job.

Speed outranks DRY/KISS **only on the hot path** (§3). Everywhere else, DRY/KISS win.

---

## 2. No human-ergonomics budget

Since no human reads the source, do **not** spend effort on:

- ❌ Explanatory comments, narration, banners, section headers in code.
- ❌ Doc-comments (`///`) — none, not even on public API.
- ❌ Verbose, "self-documenting" long identifiers. Terse names are fine (`li` for line index,
  `bk` for backing) **as long as a re-reading AI can still follow the types**.
- ❌ Defensive ceremony for readability (redundant intermediate variables, restating obvious code).

Do still keep:

- ✅ **Type clarity.** Strong, explicit types are how the maintaining AI navigates. Don't erase
  types into `Any`/`[String: Any]` to save keystrokes.
- ✅ **Structural clarity.** Small functions, clear module boundaries, obvious data flow. This is
  what makes safe refactoring possible — it's machine-ergonomics, not human-ergonomics.
- ✅ **A one-line `// why` ONLY where the code is non-obvious for a *correctness* reason** (a
  subtle off-by-one, a UTF-8 boundary trap, a memory-ordering requirement). Never a `// what`.

---

## 3. Hot path vs cold path (this resolves speed-vs-simplicity)

Classify every piece of code. The rules differ.

### Hot path — optimize ruthlessly, ugly is allowed
The code that runs per keystroke / per frame / per scanned byte:
- Buffer insert/delete, piece-table walk, line-index update (`BufferKit`).
- The viewport layout + draw loop, scroll metrics (`RenderKit`).
- The edit apply + caret math (`EditKit`).
- The search scan inner loop (`SearchKit`).
- Incremental re-highlight of the visible region (`HighlightKit`).

On the hot path: value types, contiguous storage, zero avoidable allocations, no ARC churn, no
protocol-witness/dynamic dispatch, `@inlinable`/`@inline(__always)` where measured to help,
`Unsafe*BufferPointer` / `withUnsafeBytes` over `mmap` where it wins, manual loops over functional
chains if they allocate. **Measured ugliness beats elegant slowness here.**

### Cold path — KISS/DRY rule, speed is irrelevant
Everything that runs once or on rare user action: app/menu/window setup, preferences, palette
construction, file-open dialog wiring, status-strip formatting. Write the simplest correct code;
do not micro-optimize; do not sacrifice clarity for a nanosecond no one will ever feel.

> **Rule:** never apply hot-path tricks to cold-path code (it just adds risk), and never let
> cold-path simplicity leak onto the hot path (it costs frames).

---

## 4. Speed-first idioms (hot path)

- **Value semantics + contiguous memory.** `struct`, `ContiguousArray`, `Span`/buffer pointers.
  Avoid `class` (ARC) and `Array` of boxed elements on the hot path.
- **mmap is read directly.** Touch backing bytes through unsafe pointers; never copy a range you
  only need to read/scan.
- **Allocate nothing per keystroke / per frame / per byte.** Reuse scratch buffers; preallocate.
- **No abstraction tax on the hot path.** `final` classes, generics specialized or avoided, no
  existentials (`any P`) in inner loops.
- **Branch-light inner loops.** Hoist invariants, avoid bounds checks where proven safe
  (`withUnsafeBufferPointer`), prefer `memchr`/`memmem`/SIMD for byte scans.
- **Concurrency for throughput, not for the hot path's correctness.** The buffer is an `actor`;
  the per-keystroke mutation is synchronous and cheap, heavy follow-up (highlight) is `async`
  off-main. The main thread only ever touches the visible viewport.
- **`[unowned self]` in hot closures** whose lifetime is provably bounded (timer/render/scan
  closures cancelled on deinit) — skips the optional-unwrap + ARC dance of `[weak self]`. Use
  `[weak self]` whenever lifetime is not provable. (SwiftTerm 1.14.)
- **Weak-keyed caches** (`NSMapTable(keyOptions: .weakMemory, …)`) for glyph atlases / shaped-run
  / texture caches, so entries self-evict when their source is freed — keeps resident memory honest
  (P9/P10) without manual eviction bookkeeping. (SwiftTerm 1.12.)
- **`os_signpost` everywhere on the hot path**, behind the `EDITOR_PROFILE` env flag (the
  `Signpost` helper from PRP-01) — zero overhead when off, full Instruments visibility when on.
  (SwiftTerm 1.15.)

---

## 5. Measure, never guess

- Speed claims are settled by the **benchmark harness from `PRPs/PRP-01`** against the reference
  corpus (`PRP.md` §9), not by intuition.
- An optimization that doesn't move a §7 number on the harness is **not** an optimization —
  revert it (it only adds complexity/risk).
- Every PR-equivalent change runs the perf asserts. A regression on any P-target fails the change.
- **Reference implementation: SwiftTerm.** A production macOS terminal emulator — our closest
  performance cousin (a 60fps text grid over a huge backing buffer). When designing a hot path,
  study how SwiftTerm does it first: no `@Observable` (delegate + manual dirty tracking), dirty-range
  rendering, frame coalescing, `final` + `@inline(__always)`, cached glyph atlases, signpost
  profiling. Its choices validate ours (AppKit-not-SwiftUI for the document view) — borrow, don't
  reinvent.

---

## 6. Refactor continuously

- After a feature's tests go green, **immediately refactor**: remove duplication (DRY), delete
  dead code, collapse needless indirection (KISS), extract the one shared helper.
- Refactoring is safe **only because the tests + benchmarks are the contract** — run both after
  every refactor. Green tests + no §7 regression = the refactor is correct, by definition (no
  human review exists to catch anything else).
- Prefer many small refactors over big rewrites. Keep the tree always-green.
- When the same logic appears a 2nd time, factor it on sight. When an abstraction has exactly one
  user, inline it on sight.
- **Measure before you refactor for speed — don't cargo-cult a pattern.** Canonical cautionary
  tale: a sibling project nearly split a "god" `@Observable` state object into five for imagined
  re-render wins, then discovered `@Observable` already tracks reads per-property — the real cost
  was *unnecessary writes*, not the big object. A large speed refactor with no benchmark delta
  behind it is forbidden. Refactor freely for DRY/clarity; refactor for *speed* only with a harness
  number proving the win.

---

## 7. Tests & benchmarks are the only contract

Because no human reviews the source, the test suite is the **sole** guarantee of correctness and
speed. Therefore:

- Every feature lands with its unit tests (correctness) **and** its perf assertions (the relevant
  P-targets) — per each PRP's "Tests" section.
- Test code may be more explicit/verbose than core code — tests are the spec, optimize them for
  *unambiguous intent*, not speed.
- A behavior with no test does not exist. A speed target with no benchmark assertion is not met.
- Edge inputs are tests, not hopes: huge files, one-giant-line, binary, UTF-16, CRLF, empty,
  no-trailing-newline, emoji/grapheme clusters.

---

## 8. Hard constraints (never violate, regardless of speed)

- **Never corrupt or lose user data** — atomic save, no half-writes, no dropped edits. Speed never
  justifies risking the file.
- **Never block the main thread.** A fast freeze is still a freeze.
- **Never `fatalError` on user input** — binary, bad encoding, giant lines are normal inputs.
- **Respect the owner overrides** (`PRPs/PRP-00` §2): LF-normalized single line-ending path;
  always-max-performance, no power/battery adaptation; macOS-only, Apple frameworks direct.

---

## 9. Dependency wiring & test seams (Context Pattern — cold path only)

Because tests are the only contract (§7), modules must be **mockable**. Use the **Context Pattern**
to make them so — but confined to wiring and tests, never the hot path.

- An `AppContext` / `DocumentContext` **value-type struct** holds the module services behind
  **protocols** (e.g. `FileServing`, `Searching`, `Highlighting`). It is built once at app/document
  construction and injected into windows/coordinators. No global singletons for services.
- This buys two doctrine wins: (1) tests inject mock implementations to assert behavior in
  isolation; (2) the wiring is explicit and DRY.
- **Hot-path exclusion (doctrine §3).** The context selects concrete `final` implementations at
  construction; the per-keystroke / per-frame / per-byte code calls those concrete types directly.
  **Never** dispatch through an `any Protocol` existential from the context inside an inner loop —
  that is the abstraction tax §4 bans. Context picks the pieces once; the hot path runs raw.
- This is distinct from UI state observation: contexts hold *services* (set once), not mutable
  *state*. Don't turn the context into a god-object of `var`s.

---

## 10. One-paragraph summary

Write Swift for the machine: terse, comment-free, strongly-typed, value-based. Split hot path from
cold path — on the hot path optimize ruthlessly against the benchmark and let it be ugly; on the
cold path keep it dead simple. Stay DRY, refactor the moment tests are green, and trust nothing but
the tests and the §7 benchmarks, because they are the only contract this code has.
