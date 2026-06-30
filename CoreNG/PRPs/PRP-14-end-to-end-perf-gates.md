# PRP-14 — End-to-End Performance Harness & Acceptance Gates

| Field | Value |
|---|---|
| **ID** | PRP-14 |
| **Title** | Measure the P-targets through the **real window + live surface**, not the engine in isolation, and make them blocking gates |
| **Module(s)** | `Bench/` (extend), `AppShell/` (a headless-drivable launch path + signposts), small hooks in `RenderKit`/`ProfileKit`. |
| **Depends on** | PRP-12 (tiered routing), PRP-13 (viewport editable). Should run after both so the numbers are real. |
| **Status** | TODO |

> Obeys `CODING-DOCTRINE.md` §5 ("measure, never guess; an optimization that doesn't move a §7 number
> is not an optimization") and §7 ("a speed target with no benchmark assertion is not met").

---

## 2. Objective

The current `Bench` measures the **engine** (piece table, file I/O, save) in isolation — and it
passes. But the app routed every file into `NSTextView`, so those engine numbers never described what
the **user** experiences. After PRP-12/13 the live surface follows the tier; this PRP makes that
**provable**: drive the **actual window and editing surface** end-to-end and assert the `../PRP.md` §7
targets that are *view-dependent* — **P1, P2, P3, P4, P5, P9, P12** — turning them into gates that
fail a change on regression.

The deliverable is a single command that prints a table of every P-target measured **through the
view**, with PASS/FAIL against the threshold, on the reference corpus (`../PRP.md` §9).

---

## 3. Contract coverage

Directly asserts, end-to-end, `../PRP.md` §7:
- **P1** cold launch → interactive (< 300 ms) — already printed ("launch time" in the status strip);
  formalize as a gate.
- **P2** open 1 GB → first interaction (< 1 s) / full nav (< 3 s) — **through the viewport surface**.
- **P3** keystroke latency at 1 M lines (< 8 ms) — measured at the live surface's input→commit→redraw.
- **P4** scroll 1 M lines (sustained 60 fps, no blank frames) — measured at the viewport draw loop.
- **P5** first visible paint of a 10 k-line file (< 100 ms).
- **P9** resident memory with a 1 GB file open (≤ 1.5× file size) — **the headline proof** that the
  view no longer loads the whole document.
- **P12** summon palette (< 50 ms).
(P6 incremental re-highlight, P7 search, P8 replace, P11 save remain engine-level asserts where they
already live; cross-reference them so the table is complete.)

---

## 4. Background the executor needs

### 4.1 Driving the app headlessly
AppKit can run a window without a human: build the `EditorWindowController`, open a fixture URL, pump
the run loop for a bounded time, and read instrumentation. Provide an `AppShell` entry that the
`Bench` target can call to open a file and return when "interactive" (first paint signaled).

### 4.2 Signals to capture (reuse `EDITOR_PROFILE` signposts from the doctrine)
- **first-paint** signpost (RenderKit emits when the first visible range is drawn).
- **keystroke** signpost interval (input received → buffer applied → visible redraw committed).
- **frame** signposts during a scripted scroll (compute fps + count blank frames).
- **RSS** sample via `task_info(MACH_TASK_BASIC_INFO)` at steady state after open.
- **palette-summon** signpost (key event → panel visible & first responder).

### 4.3 Honesty rules
- Measure the **tier the file actually routes to** (a 1 GB log → viewport). If a file unexpectedly
  routes to Rich, the harness must flag it (that would mean PRP-12 regressed).
- Warm vs cold: P1/P2 are cold (fresh process / first open); run them in their own process.
- `log()` any cap or skip — never silently shrink the corpus.

---

## 5. Files

```
Editor/Sources/Bench/EndToEnd.swift        // scenarios P1,P2,P3,P4,P5,P9,P12 driving the real window
Editor/Sources/Bench/Probe.swift           // RSS sampler, fps counter, signpost readers
Editor/Sources/AppShell/HeadlessDriver.swift // bounded run-loop open + "interactive" signal for Bench
Editor/Tests/BenchTests/GateTests.swift     // XCTest/swift-testing perf asserts that FAIL on regression
```
Modify: `RenderKit` (emit first-paint + frame signposts), `AppShell` (palette-summon signpost).

---

## 6. Steps

### Step 1 — Headless driver
**Goal:** open a fixture in a real window from code and know when it's interactive.
**Do:** `HeadlessDriver.open(url) async -> Interactive` builds the window controller, starts open,
returns when the first-paint signpost fires; expose hooks to send keystrokes and scripted scrolls.
**Acceptance:** opens a small fixture, returns interactive, window has the expected `SurfaceKind`.

### Step 2 — Probes
**Goal:** capture time, fps, blank frames, RSS, summon latency.
**Do:** `Probe` reads signpost intervals, samples RSS via `task_info`, counts frames during a scripted
scroll and flags any frame > 16.6 ms (or > 8.3 ms on ProMotion) as a stutter/blank.
**Acceptance:** probe values are stable across two runs on the same fixture (within noise).

### Step 3 — Scenarios P1/P2/P5/P9
**Goal:** the open + memory gates, through the view.
**Do:** P1 cold launch→interactive; P2 open the 1 GB corpus file → interactive (<1 s) and full-nav
(scroll to end resolves <3 s); P5 first paint of the 10 k file; **P9 sample RSS with the 1 GB file
open and assert ≤1.5× file size** (this is the proof the surface streams).
**Acceptance:** table prints PASS/FAIL; on today's whole-file-load path P9 would FAIL — after PRP-12/13
it PASSES.

### Step 4 — Scenarios P3/P4
**Goal:** typing + scroll at 1 M lines, through the live surface.
**Do:** load the 1 M-line file (viewport), script N keystrokes, measure median + p99 input→redraw
(<8 ms); script a full-document scroll, measure sustained fps and blank-frame count (60 fps, zero
blanks).
**Acceptance:** P3/P4 PASS on the viewport surface.

### Step 5 — Scenario P12 + the table + gates
**Goal:** palette latency and the blocking gate.
**Do:** summon the palette, measure key→visible (<50 ms). Print the full P-table (P1–P12, the
engine-level ones cross-referenced). `GateTests` asserts each view-dependent target; a regression
fails CI.
**Acceptance:** `swift test --filter BenchTests` fails if any gate regresses; `swift run Bench e2e`
prints the table.

---

## 7. Tests

- **GateTests** — one assert per view-dependent P-target (P1,P2,P3,P4,P5,P9,P12) against its threshold,
  on the reference corpus; fixtures generated by the existing corpus generator.
- Re-run the engine-level asserts (P6/P7/P8/P11) and include them in the printed table for completeness.

---

## 8. Definition of done

- [ ] `swift run Bench e2e` prints a P1–P12 table with PASS/FAIL, measured **through the real window**.
- [ ] P9 with a 1 GB file open is **≤ 1.5× file size** (proves no whole-document load).
- [ ] P3 < 8 ms / P4 60 fps on the viewport surface at 1 M lines.
- [ ] `GateTests` fail on any view-dependent regression (blocking, per doctrine §5/§7).
- [ ] The harness flags any file that routes to the wrong tier; no silent corpus shrink.

---

## 9. Manual verification

```bash
cd Editor
swift run -c release Bench gen-corpus     # if not already generated
swift run -c release Bench e2e            # prints the end-to-end P-table
swift test --filter BenchTests            # gates must pass
```
Read the table: the headline rows are **P9** (memory honest on 1 GB) and **P3/P4** (typing/scroll at
1 M lines) — those are the numbers that prove the core is *actually* fast where it counts, not just in
isolation.
