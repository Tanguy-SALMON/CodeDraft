# PRP-00 — Overview, Conventions & Build Order

> **Read this first.** Every other PRP in this folder assumes the rules, stack, glossary, and
> house style defined here. If a per-feature PRP contradicts this file, this file wins unless the
> per-feature PRP explicitly says "override PRP-00".

This folder turns `../PRP.md` (the behavioral contract) into an **executable work plan**: a set of
small, ordered, verifiable steps. Each per-feature PRP is written so that a *literal, non-clever*
executor can complete it without making architectural decisions — every decision is already made
here or in the PRP itself.

---

## 1. The product in one paragraph

A **fast, light, macOS-only plain-text editor core**. It opens any file (KB to multi-GB), lets a
person read/edit/search/save it with no perceptible lag, lives permanently in the menu bar, and
exposes a Spotlight-style command palette. It is a **core**, not a product: it provides clean
extension seams but contains none of the higher-level product logic. Full behavioral contract is
in `../PRP.md`; numeric targets are in `../PRP.md` §7.

---

## 2. Locked technology decisions (do NOT re-decide)

| Concern | Decision |
|---|---|
| Language | **Swift 6** (strict concurrency on). C interop only for hot loops if a benchmark proves it. |
| Build system | **Xcode project + Swift Package Manager** for internal modules. |
| App shell | **AppKit** (`NSApplication`, `NSWindow`). SwiftUI ONLY for small leaf views (palette contents, preferences). The document view is **never** SwiftUI. |
| Text storage | **Piece table** over an **mmap'd** file backing. |
| Line index | **Order-statistic B-tree of line-start offsets** (O(log n) line↔offset). |
| Layout/render | **Viewport-only**: lay out and draw ONLY visible lines. TextKit 2 for the visible range; drop to Core Text if a benchmark requires. |
| Highlighting | **Tree-sitter** (C lib + Swift bindings), incremental, background, visible-region-first. |
| Search | mmap chunked scan on a background actor; `NSRegularExpression`/Swift `Regex` + a literal fast path. |
| Concurrency | **Swift Concurrency** (actors, structured `Task`). The document buffer is an `actor`. |
| Undo | **Custom coalescing command stack** (NOT `NSUndoManager` on the hot path). |
| Menu-bar agent | `NSStatusItem` + `.accessory` activation policy. |
| Palette | `NSPanel` (`.nonactivatingPanel`) + `NSVisualEffectView`. |
| Distribution | Xcode build; Sparkle only if shipping outside the App Store (later). |

### Locked simplifications (per product owner)

- **Line endings:** detect on open, **normalize to LF internally**, write back in the file's
  original style on save. No LF/CRLF/CR conversion UI, no "modes." Keep it to one path.
- **Performance mode:** **always maximum.** No battery/power/thermal adaptation, no energy
  budgets, no fps throttling. One mode: fast.
- **macOS only.** No cross-platform abstraction layers. Use Apple frameworks directly.

---

## 3. Module / target layout

All code lives under `../Editor/` (created in PRP-01). Targets are SPM library modules wired into
the Xcode app target.

```
Editor/
  Package.swift
  Sources/
    BufferKit/         # PRP-01: mmap, piece table, line index, DocumentBuffer actor
    EditKit/           # PRP-03: edit ops, undo stack, multi-cursor model
    FileKit/           # PRP-04: open pipeline, encoding detect, atomic save, FS watch
    RenderKit/         # PRP-02 + PRP-07: viewport NSView, caret/selection, gutter, wrapping
    HighlightKit/      # PRP-05: tree-sitter integration, incremental highlight
    SearchKit/         # PRP-06: streaming find/replace
    ProfileKit/        # PRP-10: DocumentProfile + Policy + engine tiers
    AppShell/          # PRP-08 + PRP-09: NSApplication, status item, menus, palette, lifecycle
  Tests/
    <one test target per module>
  Bench/               # PRP-01: benchmark harness + reference corpus generator
App/
  TextCoreApp.xcodeproj
```

Each PRP states exactly which module(s) it touches.

---

## 4. Dependency graph & build order

Execute PRPs in this order. An arrow means "must be done first."

```
PRP-01 (BufferKit + Bench)         ← foundation, do first, nothing works without it
   ├─→ PRP-02 (RenderKit viewport + caret/selection)
   │       └─→ PRP-07 (code presentation: gutter, wrap, invisibles, indent)
   ├─→ PRP-03 (EditKit: typing, undo, multi-cursor)
   ├─→ PRP-04 (FileKit: open/encoding/save/watch)
   ├─→ PRP-05 (HighlightKit: tree-sitter)   [needs 01, 02]
   └─→ PRP-06 (SearchKit: find/replace)     [needs 01]
PRP-08 (AppShell: status item, menus, lifecycle)  [needs 02, 03, 04]
PRP-09 (Spotlight palette)                         [needs 08]
PRP-10 (Adaptive engine tiers)                     [needs 02, 04, 05, 06 — wires them]
```

**Rule for the executor:** do not start a PRP until every PRP it depends on is marked
`Status: DONE` in its header and its "Definition of done" checklist is fully ticked.

---

## 5. House style — every per-feature PRP MUST follow this template

Each `PRP-NN-*.md` has exactly these sections, in this order:

1. **Header** — `ID`, `Title`, `Module(s)`, `Depends on`, `Status` (TODO / IN PROGRESS / DONE).
2. **Objective** — 2–4 sentences: what this PRP delivers.
3. **Contract coverage** — bullet list mapping to the `../PRP.md` behaviors (§2–§6) and perf
   targets (§7, e.g. "P3, P9") this PRP satisfies. This is how we know it's complete.
4. **Background the executor needs** — concepts, the exact Apple/3rd-party APIs to call, and the
   known gotchas. Assume the executor does NOT know AppKit/TextKit/tree-sitter. Spell it out.
5. **Files** — explicit list of files to create or modify, with full paths.
6. **Steps** — numbered `Step N`. See step rules below.
7. **Tests** — the test cases to add (unit + any perf assertion), with file paths.
8. **Definition of done** — a checkbox list. Every box ticked = PRP done.
9. **Manual verification** — exact shell/Xcode commands to run and what output proves success.

### Step rules (this is the "deep detail" the owner asked for)

Each `Step N` MUST contain:

- **Goal:** one sentence.
- **Do:** explicit, ordered sub-actions. Name the file, the type, the function, the signature.
  No "implement the parser" hand-waves — say which functions exist and what each returns.
- **Code sketch:** a Swift snippet showing the shape of the code (signatures + key logic).
  It does not have to compile verbatim, but a weak executor should be able to fill it in.
- **Acceptance check:** a concrete, observable result — a test that passes, a printed number, a
  visible behavior — that proves the step is done before moving on.

Keep steps small: if a step has more than ~7 sub-actions, split it. Prefer many tiny verifiable
steps over a few big ones — the executor is assumed to be far less capable than the author.

---

## 6. Global conventions

> **Coding style is governed by [`../CODING-DOCTRINE.md`](../CODING-DOCTRINE.md): AI-authored,
> speed-first, no human-readability budget.** It OVERRIDES the "Naming" and "Comments" bullets
> below (no doc-comments, terse names allowed, comment only a non-obvious *correctness* reason).
> The rules below that concern *behavior* (offsets, threading, streaming, errors, seams) still
> stand. Split hot path from cold path per the doctrine §3.

- **Offsets are UTF-8 byte offsets** in the buffer. Caret/selection positions are stored as byte
  offsets and converted to grapheme steps only at the interaction layer (RenderKit/EditKit).
- **One visible character = one caret step.** Always move by Swift `Character` (grapheme cluster),
  never by `UInt8`/`UnicodeScalar`, at the UI layer.
- **The buffer never blocks the main thread.** `DocumentBuffer` is an `actor`; all reads of large
  ranges are `async`. The render layer only ever requests the *visible* range.
- **Everything streams.** Open, search, and highlight produce partial results progressively and
  publish them via `AsyncStream`; the UI shows partial state, never a blank freeze.
- **Errors are values.** Use `throws` + typed errors; never `fatalError` on user input (a binary
  file, a bad encoding, a huge line are all *normal* inputs, not crashes).
- **Naming:** `UpperCamelCase` types, modules end in `Kit`, test files end in `Tests.swift`, one
  `XCTestCase` per type. Member names may be terse (doctrine §2) — type clarity matters, length
  does not.
- **Comments:** none by default. No `///` doc-comments. A one-line `// why` only for a non-obvious
  *correctness* reason (doctrine §2).
- **No TODO without a seam:** where a later layer attaches (gutter markers, AI features, git),
  leave a documented protocol/extension point, not a commented-out stub.

---

## 7. Glossary (so per-feature PRPs can use these terms freely)

- **Buffer** — the in-memory editable representation of a file (piece table + mmap backing).
- **Piece table** — edit data structure: an ordered list of "pieces," each pointing into either
  the original mmap'd file or an append-only "add" buffer. Edits add/split pieces; original bytes
  are never moved. Gives cheap inserts/deletes on huge files.
- **mmap** — `mmap(2)`: maps the file into virtual memory so the OS pages bytes in lazily. Lets a
  1 GB file "open" without reading 1 GB; resident memory stays small (satisfies P9).
- **Line index** — order-statistic tree mapping line number ↔ byte offset in O(log n); rebuilt
  incrementally on edit. Powers jump-to-line, gutter, "line N of M."
- **Viewport** — the set of lines currently visible in the window. The renderer only lays out and
  draws these.
- **DocumentProfile** — (PRP-10) struct of cheap signals about a file (size, type, line shape,
  writability) computed at open time.
- **Policy** — (PRP-10) the behavior set chosen from a profile: engine tier, enabled
  capabilities, view mode.
- **Engine tier** — Rich / Fast / Scan: feature-richness level selected by Policy. Same buffer
  underneath; only feature/render policy differs.
- **Capability** — a feature the current engine supports (e.g. `.multiCursor`, `.syntax`). The UI
  queries capabilities and hides/greys what is off.
- **Seam** — a documented extension point (protocol or extension) where a later layer attaches,
  containing no higher-level logic itself.

---

## 8. Reference corpus (used by every perf check)

PRP-01 builds a generator that produces these fixed files under `Editor/Bench/corpus/`:

| Name | What |
|---|---|
| `huge.log` | 1 GB line-oriented log |
| `million.txt` | 1,000,000 lines plain text |
| `source.swift` | 10,000 lines of highlightable code |
| `utf16.txt` | UTF-16 encoded sample |
| `crlf.txt` | CRLF line endings |
| `binary.bin` | random bytes |
| `small/*` | a handful of everyday small files |

Every perf assertion (P1–P12) runs against this corpus. PRPs reference targets by id (e.g. "meets
P3").

---

## 9. Definition of done — this whole folder

- [ ] PRP-01 … PRP-10 each exist, follow the §5 template, and are marked `DONE`.
- [ ] Every `../PRP.md` §2–§6 behavior is claimed by at least one PRP's "Contract coverage."
- [ ] Every `../PRP.md` §7 target P1–P12 is claimed and asserted by at least one PRP.
- [ ] The §3 acceptance checklist in `../PRP.md` §10 is fully satisfiable by following these PRPs.
