# PRP-12 — Tiered Editing Surface & Live Routing

| Field | Value |
|---|---|
| **ID** | PRP-12 |
| **Title** | Route the live window to the right editing surface by tier; never load a whole large file into a rich text storage |
| **Module(s)** | `AppShell/` (routing, load path), `ProfileKit/` (tier→surface map). Consumes `RenderKit` (`DocumentView`/`DocumentRenderView`), `BufferKit` (`DocumentBuffer`), the existing `CodeEditorView` and `LiveEditController`. |
| **Depends on** | PRP-02 (RenderKit viewport), PRP-03 (EditKit), PRP-04 (FileKit), PRP-10 (ProfileKit tiers) — present. **Pairs with PRP-13** (makes the viewport surface actually editable) and **PRP-14** (proves it through the view). |
| **Status** | TODO |

> Obeys `PRP-00` (§2 locked decisions: viewport-only, TextKit2/Core-Text — **not** whole-doc NSTextView)
> and `CODING-DOCTRINE.md` (hot/cold split, measure-don't-guess). Premium UI per `PRPs-UX/UX-00`.

---

## 2. Objective

Today the window builds **one** surface for **every** file: `CodeEditorView` (an `NSTextView`) and
sets `editor.string = <entire file>`. That loads the whole document into `NSTextStorage`, which
forfeits the big-file targets (P2/P3/P4/P9) — the exact reason this core exists. Meanwhile a
streaming viewport surface (`RenderKit.DocumentView` + `LiveEditController`, fully wired to
`EditSession`/`DocumentBuffer`) already exists but is **never installed** (`renderView == nil`), and
`ProfileKit`'s tier is **cosmetic** (it colors a chip but never changes the surface).

This PRP makes the surface **follow the tier**:

- Define one **`EditingSurface`** abstraction the window talks to, regardless of backing.
- Two concrete surfaces behind it: **`RichTextSurface`** (the existing `NSTextView` path — for files
  small enough that whole-document storage is cheap) and **`ViewportSurface`** (the existing
  streaming `DocumentView` path — for large files; correctness delivered by **PRP-13**).
- Route at open by `Policy.tier`: **Rich → RichTextSurface; Fast/Scan → ViewportSurface.**
- **Hard rule:** above the rich threshold, **never** materialize the whole file as a `String` or load
  it into `NSTextStorage`. The viewport surface reads visible ranges from `DocumentBuffer` on demand.
- The status-strip tier chip reflects the **surface actually in use**.

---

## 3. Contract coverage

- **`../PRP.md` §3 "Open anything … never freezes … memory honest."** Opening a multi-GB file routes
  to the viewport surface and streams — it does not read the file into a `String`/`NSTextStorage`.
  Directly targets **P2** (1 GB open) and **P9** (≤1.5× resident).
- **`../PRP.md` §2 typing/scroll at scale (P3/P4).** For large files the surface is the viewport, so
  PRP-13's per-keystroke/scroll costs apply instead of NSTextView's whole-doc layout.
- **PRP-00 §2 locked decision honored.** The whole-document `NSTextView` shortcut is confined to the
  Rich tier (legitimately small files); large files use viewport-only rendering as locked.
- **Honesty (UX-00 "capability-driven UI").** The tier chip and feature availability match the live
  surface, not a label.

> This PRP does **not** itself fix the viewport's editing correctness (that's PRP-13) nor add the
> end-to-end perf asserts (PRP-14). It delivers the **routing + load-path discipline + abstraction**.

---

## 4. Background the executor needs

### 4.1 What already exists (reuse, do not rebuild)
- `AppShell/CodeEditorView.swift` — `NSTextView` surface: `var string`, `setSyntax(language:dark:)`,
  Ln/Col, find, undo. Good for normal files. **This is the RichTextSurface backing.**
- `RenderKit/DocumentView.swift` (`public final class DocumentView: NSView`) + `RenderKit/RenderHost.swift`
  (`DocumentRenderView` hosting an `NSScrollView`) — the streaming viewport. **ViewportSurface backing.**
- `AppShell/LiveEditController.swift` — already a `DocumentViewDelegate` that wires `DocumentView`
  edits/selection/undo to `EditSession` over `DocumentBuffer`, with a serial chain for ordered
  keystrokes. **Reuse as-is.**
- `ProfileKit`: `Profiler.profile(open:)`, `resolvePolicy(for:)`, `Policy.tier: EngineTier`
  (`.rich/.fast/.scan`), `makeEngine(buffer:profile:)`.
- `EditorWindowController.swift` — the open path to change: L100–120 reads `0..<byteLength` into a
  `String`; L158–159 `CodeEditorView(); editor.string = text`. **This is the load to fix.**

### 4.2 The threshold
Rich storage is fine until it isn't. Use a single tunable byte threshold (start at the existing
ProfileKit rich/fast boundary; expose as a constant). At/under it → Rich; over it → Viewport. The
profiler already chooses `.rich` vs `.fast/.scan` by size/shape, so **route on `policy.tier`, not a
second ad-hoc size check** — keep one source of truth.

### 4.3 Threading
The whole open path is `async` and must never block the main thread (P1/§ "never a blank freeze").
Building the surface and first paint happen on `@MainActor`, but file reads stay off-main.

---

## 5. Files

Create:
```
Editor/Sources/AppShell/
  EditingSurface.swift          // protocol EditingSurface + SurfaceKind; shared by both backings
  RichTextSurface.swift         // wraps CodeEditorView → conforms to EditingSurface
  ViewportSurface.swift         // wraps DocumentRenderView + DocumentView + LiveEditController → EditingSurface
  SurfaceRouter.swift           // tier → SurfaceKind decision + factory
Editor/Tests/AppShellTests/
  SurfaceRouterTests.swift
  LoadPathTests.swift           // asserts large files never materialize whole-string
```
Modify:
```
Editor/Sources/AppShell/EditorWindowController.swift   // route via SurfaceRouter; remove unconditional whole-file String load
Editor/Sources/AppShell/StatusStripView.swift          // chip reflects live SurfaceKind
Editor/Sources/ProfileKit/…                             // expose richByteThreshold constant if not already
```

---

## 6. Steps

### Step 1 — Define `EditingSurface`
**Goal:** one interface the window uses for both backings.

**Do:** declare the protocol covering what `EditorWindowController` needs today: install into a
container view, report/observe selection (Ln/Col), expose current text *for save* **without forcing
a whole-doc copy on the viewport path**, apply find/undo, set syntax/theme, and expose a
`SurfaceKind`.

**Code sketch:**
```swift
@MainActor public protocol EditingSurface: AnyObject {
    var kind: SurfaceKind { get }                 // .rich / .viewport
    var view: NSView { get }                      // install into the window
    func setSyntax(language: Language?, dark: Bool)
    var selection: (line: Int, column: Int) { get }
    var onSelectionChange: ((Int, Int) -> Void)? { get set }
    func saveSnapshot() async -> SaveSource       // .string(String) | .buffer(DocumentBuffer)
    func performFind(_ q: FindQuery)
    func undo(); func redo()
}
public enum SurfaceKind: Sendable { case rich, viewport }
public enum SaveSource { case string(String); case buffer(DocumentBuffer) }  // viewport saves from the buffer, never a giant String
```
**Acceptance:** compiles; both backings (Steps 2–3) conform.

---

### Step 2 — `RichTextSurface` (wrap the existing NSTextView)
**Goal:** adapt `CodeEditorView` to `EditingSurface` with **no behavior change** for normal files.

**Do:** thin wrapper: `view` = the scrollable `CodeEditorView`; `saveSnapshot` returns
`.string(textView.string)` (fine — Rich tier is small); forward syntax/selection/find/undo to the
existing methods.

**Acceptance:** opening a small file through the router is identical to today (same look, typing,
find, undo). `SurfaceRouterTests` confirms `.rich` files get `RichTextSurface`.

---

### Step 3 — `ViewportSurface` (wrap the existing streaming view)
**Goal:** adapt `DocumentRenderView` + `DocumentView` + `LiveEditController` to `EditingSurface`,
**loading nothing whole.**

**Do:**
1. Build `DocumentRenderView` over the open `DocumentBuffer`; create `EditSession(buffer:)` and
   `LiveEditController(editor:render:buffer:)` (existing). `view` = the render view.
2. `saveSnapshot` returns `.buffer(buffer)` — the save path (Step 5) streams from the piece table.
3. `setSyntax` wires HighlightKit in **visible-region** mode (per `Policy`); selection/find/undo go
   through `LiveEditController`/`EditSession`.
4. **No `editor.string = …`. No `0..<byteLength` read.** The view pulls visible ranges only.

**Acceptance:** `LoadPathTests` opens a large fixture through `ViewportSurface` and asserts (a) no
whole-document `String` is ever created (instrument the read path / assert peak bytes read during
open ≪ file size), (b) the view requests only visible ranges. (Editing correctness itself is PRP-13.)

---

### Step 4 — `SurfaceRouter` + wire `EditorWindowController`
**Goal:** choose and install the surface by tier; delete the unconditional whole-file load.

**Do:**
1. `SurfaceRouter.kind(for: policy) -> SurfaceKind` (`.rich` → `.rich`; `.fast`/`.scan` → `.viewport`).
2. In `EditorWindowController`: after `resolvePolicy`, **do not** read `0..<byteLength` into `docText`
   for the viewport branch. For `.rich`, read the (small) text as today. Build the surface via a
   factory and install `surface.view` where `CodeEditorView` used to go.
3. Keep `renderView`/`codeEditor` references in terms of the surface; route status/Ln-Col/find/undo
   through `EditingSurface`.

**Code sketch:**
```swift
let kind = SurfaceRouter.kind(for: pol)
let surface: EditingSurface = (kind == .rich)
    ? RichTextSurface(text: try await smallText(r), language: lang, dark: isDark)     // bounded read, rich tier only
    : ViewportSurface(buffer: r.buffer, policy: pol, language: lang, dark: isDark)    // streams, no whole load
install(surface)
```
**Acceptance:** opening a `.rich` file → `RichTextSurface`; a large/log/csv file → `ViewportSurface`.
The status chip shows the live `SurfaceKind`.

---

### Step 5 — Save path honors the surface
**Goal:** saving a viewport document streams from the buffer; saving a rich document uses its string.

**Do:** the save action switches on `surface.saveSnapshot()`: `.string` → existing atomic write;
`.buffer` → stream the piece table to `FileKit`'s atomic writer (reuse PRP-04 `AtomicWriter`) without
building a giant `String`.

**Acceptance:** round-trip a large fixture through `ViewportSurface` → save → reopen → bytes identical;
peak memory during save ≪ file size.

---

## 7. Tests

- **SurfaceRouterTests** — tier→kind mapping for rich/fast/scan; boundary at the threshold.
- **LoadPathTests** — opening a large fixture via the viewport branch creates **no** whole-document
  `String` and loads **no** whole `NSTextStorage` (assert via a read-byte counter / peak-bytes probe);
  the rich branch still loads small files fully.
- **SaveStreamTests** — viewport save streams from buffer; large round-trip is byte-identical with
  peak memory ≪ file size.

> End-to-end **timing** asserts (P2/P9 numbers) live in **PRP-14**, which drives the real window.

---

## 8. Definition of done

- [ ] `EditingSurface` abstracts both backings; `EditorWindowController` talks only to it.
- [ ] `.rich` files use `RichTextSurface` (unchanged UX); `.fast`/`.scan` use `ViewportSurface`.
- [ ] The unconditional `0..<byteLength` String read + `editor.string = text` is gone for large files.
- [ ] Save streams from the buffer on the viewport path; rich path unchanged.
- [ ] Status chip reflects the live surface; no cosmetic-only tier.
- [ ] All AppShell/ProfileKit tests green; no regression in small-file behavior.

---

## 9. Manual verification

```bash
cd Editor && swift build && swift test --filter AppShell
```
Then, with PRP-13 in place, open a small source file (rich: identical to today) and a 1 GB log
(viewport: opens fast, scrolls, memory stays modest — measured for real in PRP-14). Confirm the tier
chip matches the surface in both.
