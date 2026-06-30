# PRP-11 — Extension Host & Seam API (`HostKit`)

| Field | Value |
|---|---|
| **ID** | PRP-11 |
| **Title** | HostKit — the stable contract that add-ons attach to (context, commands, lifecycle, text-change + provenance, decorations, window surfaces, open routing, status, theme) |
| **Module(s)** | `HostKit/` (new). Amends `EditKit` (PRP-03), `RenderKit` (PRP-02/07), `FileKit` (PRP-04), `AppShell` (PRP-08), `HighlightKit` (PRP-05). |
| **Depends on** | PRP-02, PRP-03, PRP-04, PRP-05, PRP-08 — all `Status: DONE`. (PRP-06/09 integrate but are not blockers.) |
| **Status** | DONE — HostKit + tests; RenderKit decoration pass; AppShell wiring + demo add-on. Cycle-avoidance deviations: `applyEdit(provenance:)` ships as a HostKit extension on `EditSession` (not an EditKit edit); open routing runs in AppShell's `OpenCoordinator` (FileKit unchanged); theme exposed via HostKit `ThemeProvider` wrapping HighlightKit `Theme` (HighlightKit unchanged) — engine modules never import HostKit. |

> This PRP obeys `PRP-00` (stack, layout, template) and `CODING-DOCTRINE.md` (speed-first, hot/cold
> split, Context Pattern §9). Premium UI surfaces obey `PRPs-UX/UX-00` (Think-Apple design system).

---

## 2. Objective

Deliver `HostKit`: the **single stable façade** through which higher-level add-ons extend the
editor **without touching core internals**. It composes the primitive seams already exposed by the
engine modules into one cohesive, mockable, **cold-path** contract: a dependency-injection context,
a command registry feeding both menus and the palette, a document-lifecycle bus, a text-change
stream with **edit provenance** and **undo-grouping**, a **decoration** store (gutter + inline +
border + background, with offset-stable storage and revert affordance), four **window surfaces**
for mounting premium SwiftUI leaf views, an **open-routing** interceptor chain, **status**
contributions, and a **theme** provider.

The point of HostKit is **altitude**: add-ons depend on HostKit only; when an engine module's
internal API shifts, one thin adapter in HostKit changes, not every add-on. This is also what keeps
the engine modules free of feature concerns — they expose primitives; HostKit shapes the public API.

---

## 3. Contract coverage

PRP-11 implements **none** of `../PRP.md` §2–§7 user behaviors directly — those are owned by
PRP-01…10. Instead it satisfies the contract's structural requirement:

- **`../PRP.md` §1 / §8 — "clean extension seams, no higher-level logic in the core."** HostKit *is*
  those seams. After this PRP, an add-on can register a command, open a file through an interceptor,
  observe edits with provenance, paint a gutter marker, and mount an inspector panel — using public
  HostKit API only, with the engine modules unaware any add-on exists.
- **Performance discipline (`CODING-DOCTRINE.md` §3/§9).** Every seam is **cold-path**. The host API
  never appears inside a per-keystroke / per-frame / per-byte loop. The one seam adjacent to the hot
  path (the text-change stream) emits **after** the synchronous edit and delivers **off-main**,
  coalesced — it cannot add latency to a keystroke (protects **P3**).
- **Memory honesty (P9/P10).** Decoration storage is bounded and offset-shifted in O(log n); visible
  queries are O(visible). Mounted leaf views are released with their window. No global service
  singletons retain documents.

---

## 4. Background the executor needs

Assume you know Swift Concurrency but not this codebase's conventions. Read all of §4 first.

### 4.1 The Context Pattern (doctrine §9) — the spine of HostKit

Services are injected, never global. Two value-type structs:

- **`AppContext`** — built **once** at app launch. Holds app-wide services behind protocols:
  the command registry, the open router, the theme provider, the recents store. Injected into the
  app shell and into every window.
- **`DocumentContext`** — built **once per document window**. Holds that document's concrete engine
  pieces (the buffer, the editor, the search engine) plus the per-document seams (decoration store,
  text-change stream, lifecycle bus, window surfaces). Injected into the window's coordinator.

> **Hot-path exclusion (doctrine §9, non-negotiable).** The context selects **concrete `final`**
> implementations once, at construction. Per-keystroke / per-frame / per-byte code calls those
> concrete types **directly**. NEVER dispatch through an `any Protocol` from the context inside an
> inner loop. Protocols exist here for **wiring + tests**, not for the hot path.

### 4.2 What "cold path" buys us

Because all nine seams run on user actions / file events / rare ticks (not per keystroke), they may
use protocols, `AsyncStream`, closures, and SwiftUI freely. The cost the doctrine forbids
(existential dispatch, allocation) is irrelevant here — except in the **text-change stream**, whose
producer side is hot-adjacent and is specified carefully in Step 5.

### 4.3 Premium UI rule (UX-00)

The document view stays **AppKit + Core Text** (PRP-02). Add-on UI mounts as **SwiftUI leaf views**
inside reserved window regions via `NSHostingView`. Those leaves use the UX-00 tokens: system
materials (`NSVisualEffectView`), SF Pro / SF Mono, SF Symbols, semantic colors, system motion,
Reduce-Motion + VoiceOver. A mounted leaf observes the document **only** through HostKit async
streams — it never reaches into the render loop.

### 4.4 Offset-stable decorations

A decoration is anchored to a buffer **offset range**. When the buffer mutates, anchors must shift
so a marker stays on "its" text. Reuse the line-index discipline from PRP-01: keep decoration
anchors in an order-statistic structure keyed by offset; on each applied edit, shift anchors at/after
the edit point by the edit's length delta in O(log n). Decorations whose range is fully deleted are
dropped. The draw path queries only anchors intersecting the **visible** offset range (O(visible)).

---

## 5. Files

Create:

```
Editor/Sources/HostKit/
  HostKit.swift                 // umbrella, re-exports
  AppContext.swift              // AppContext (struct) + builder
  DocumentContext.swift         // DocumentContext (struct) + builder
  Command.swift                 // Command value + CommandRegistry (final class) + CommandProviding
  Lifecycle.swift               // DocumentEvent enum + DocumentLifecycle (bus) + LifecycleObserving
  TextChange.swift              // TextChange value + Provenance + TextChangeStream
  Decoration.swift              // Decoration value + DecorationKind + DecorationStore (final) + Decorating
  Surfaces.swift                // WindowSurfaces + SurfaceRegion + SurfaceMounting
  OpenRouter.swift              // OpenInterceptor + OpenOutcome + OpenRouter (final)
  StatusContribution.swift      // StatusItemSection, StatusStripChip, StatusContributions
  ThemeProvider.swift           // ThemeProviding (wraps HighlightKit Theme) + change stream
Editor/Tests/HostKitTests/
  ContextTests.swift
  CommandRegistryTests.swift
  LifecycleTests.swift
  TextChangeProvenanceTests.swift
  DecorationStoreTests.swift
  OpenRouterTests.swift
  SurfaceMountTests.swift
```

Amend (add the named seam; full instructions in Steps 5–8):

```
Editor/Package.swift                         // + HostKit library product & target; AppShell depends on HostKit
Editor/Sources/EditKit/…                     // applyEdit(provenance:undoName:) + post-edit TextChange emission
Editor/Sources/RenderKit/…                   // DecorationStore draw pass in the viewport
Editor/Sources/FileKit/…                     // open pipeline consults OpenRouter
Editor/Sources/AppShell/…                    // build AppContext/DocumentContext; mount WindowSurfaces; feed Status/Lifecycle
Editor/Sources/HighlightKit/…               // expose Theme + change notification to ThemeProvider
```

---

## 6. Steps

### Step 1 — `HostKit` module + the two contexts (Context Pattern)

**Goal:** stand up the injection root that everything else hangs off.

**Do:**
1. Add `HostKit` library product + target to `Package.swift` (deps: `BufferKit, EditKit, RenderKit, FileKit, HighlightKit, SearchKit`). Make `AppShell` depend on `HostKit`. (Add `HostKitTests` target.)
2. `AppContext` — a `struct` holding app-wide services as **concrete final** refs (registry, router, theme, recents) plus a `makeDocumentContext(for:)` factory.
3. `DocumentContext` — a `struct` holding the per-document concrete engine pieces + per-document seams.

**Code sketch:**
```swift
public struct AppContext: Sendable {
    public let commands: CommandRegistry
    public let openRouter: OpenRouter
    public let theme: ThemeProvider
    public let status: StatusContributions
    public func makeDocumentContext(buffer: DocumentBuffer, editor: Editor, search: SearchEngine) -> DocumentContext { … }
}

public struct DocumentContext: Sendable {
    public let buffer: DocumentBuffer        // concrete (BufferKit)
    public let editor: Editor                // concrete (EditKit)
    public let search: SearchEngine          // concrete (SearchKit)
    public let decorations: DecorationStore   // PRP-11
    public let changes: TextChangeStream      // PRP-11
    public let lifecycle: DocumentLifecycle   // PRP-11
    public let surfaces: WindowSurfaces        // PRP-11
}
```

**Acceptance check:** `swift build` green; `ContextTests` builds an `AppContext` and a
`DocumentContext` with mock pieces and reads every field.

---

### Step 2 — Command registry (one source → menus *and* palette)

**Goal:** a single registry both the menu bar (PRP-08) and the palette (PRP-09) read.

**Do:**
1. `Command` value: `id`, `title`, `subtitle?`, `symbolName?` (SF Symbol), `shortcut?`, `isEnabled: @MainActor () -> Bool`, `run: @MainActor () -> Void`.
2. `CommandRegistry` (`final`, `@MainActor`): `register([Command])`, `unregister(ids:)`, `all()`, `command(id:)`, and a `changes` `AsyncStream` so menus/palette refresh.
3. `CommandProviding` protocol for add-ons that contribute a batch.

**Code sketch:**
```swift
public struct Command: Identifiable, Sendable { public let id: String; public let title: String
    public let subtitle: String?; public let symbolName: String?; public let shortcut: KeyShortcut?
    public let isEnabled: @MainActor () -> Bool; public let run: @MainActor () -> Void }
@MainActor public final class CommandRegistry { … }
```

**Acceptance check:** `CommandRegistryTests` — register 3, query, disable one (predicate),
unregister one, and observe the `changes` stream firing.

---

### Step 3 — Open routing (interceptor chain) — amends FileKit

**Goal:** let an add-on claim/transform a URL before the default text open.

**Do:**
1. `OpenInterceptor` protocol: `func intercept(_ url: URL) async -> OpenOutcome?` (nil = pass).
2. `OpenOutcome`: `.openText(URL)` | `.openTransformed(temp: URL, displayName: String, syntax: String?)` | `.handled` (add-on took over, no document) .
3. `OpenRouter` (`final`): ordered interceptors; `route(_:) async -> OpenOutcome` returns the first non-nil, else `.openText(url)`.
4. **FileKit amendment:** the open pipeline calls `openRouter.route(url)` first and acts on the outcome.

**Acceptance check:** `OpenRouterTests` — an interceptor that transforms `*.zzz` → temp text wins;
an unmatched extension falls through to `.openText`. Threading: `route` is `async`, never blocks main.

---

### Step 4 — Document lifecycle bus — fed by FileKit + AppShell

**Goal:** broadcast document events to add-ons.

**Do:**
1. `DocumentEvent`: `didOpen` | `willSave` | `didSave` | `willClose` | `autosaveTick`.
2. `DocumentLifecycle` (`final`, per document): `events` `AsyncStream<DocumentEvent>`; `emit(_:)` (internal to the engine/shell). `LifecycleObserving` convenience for add-ons.
3. **AppShell/FileKit amendment:** emit `didOpen` after open, `willSave`/`didSave` around save, `willClose` on close, and drive `autosaveTick` from a single shared timer (cold path; one timer per document, cancelled on close — `[weak self]`).

**Acceptance check:** `LifecycleTests` — drive a fake save/close and assert the event order
`didOpen → willSave → didSave → willClose`. Assert the autosave timer is invalidated on close (no leak).

---

### Step 5 — Text-change stream + edit provenance + undo-grouping — amends EditKit

**Goal:** the one hot-adjacent seam. Observe edits with provenance, group programmatic edits into one
undo step — **without** adding keystroke latency.

**Do:**
1. `Provenance`: `.user` | `.programmatic(tag: String)`.
2. `TextChange` value: `range: Range<Int>` (pre-edit offsets), `insertedLength: Int`, `provenance: Provenance`. Plain `Sendable` struct, no allocation beyond itself.
3. `TextChangeStream`: an `AsyncStream<TextChange>` whose **producer is called after the synchronous edit completes**, and whose **consumers run off-main**. Coalesce bursts (typing) by buffering and yielding at most once per runloop tick.
4. **EditKit amendment:** add `applyEdit(_ edits:, provenance: Provenance = .user, undoName: String? = nil)`:
   - apply synchronously on the hot path (unchanged cost for `.user` typing),
   - tag the produced undo entry so a multi-edit programmatic change collapses to **one** undo step,
   - **after** applying, hand a `TextChange` to the stream producer (a cheap append; the async fan-out happens off the keystroke path).

**Performance guard (P3):** the producer append must be O(1) and allocation-free; the stream's
delivery Task runs at `.utility`, never on the typing path. A perf assert proves per-keystroke time
is unchanged with N subscribers attached vs zero.

**Code sketch:**
```swift
public enum Provenance: Sendable, Equatable { case user; case programmatic(tag: String) }
public struct TextChange: Sendable { public let range: Range<Int>; public let insertedLength: Int; public let provenance: Provenance }
extension Editor { public func applyEdit(_ edits: [Edit], provenance: Provenance = .user, undoName: String? = nil) { /* hot apply → tag undo group → stream.yield(change) */ } }
```

**Acceptance check:** `TextChangeProvenanceTests` — a 3-edit programmatic change undoes in **one**
step and arrives as 3 `.programmatic` changes; user typing arrives as `.user`. Perf assert: keystroke
latency with 5 subscribers == baseline (within noise).

---

### Step 6 — Decoration store + viewport draw — amends RenderKit

**Goal:** add-ons paint gutter markers, inline runs, a left border, or a background highlight, anchored
to text, surviving edits, queried O(visible).

**Do:**
1. `DecorationKind`: `.gutterMarker(symbolName: String, tint: ThemeColor)` | `.inlineRun(style: RunStyle)` | `.leftBorder(tint: ThemeColor)` | `.background(tint: ThemeColor)`.
2. `Decoration` value: `id`, `range: Range<Int>` (offset anchor), `kind`, `revert: (@MainActor () -> Void)?` (optional click-to-revert affordance).
3. `DecorationStore` (`final`): `add/remove/replace`, an offset-stable anchor structure (§4.4), `decorations(in visibleRange:) -> [ResolvedDecoration]`, and `subscribe` for invalidation. On each applied edit (driven by the same hook as Step 5), shift anchors O(log n); drop fully-deleted ones.
4. **RenderKit amendment:** in the existing viewport draw pass, after text, query `decorations(in:)` for the visible range and draw them in the same pass: gutter markers in the reserved gutter region (PRP-07 seam), inline runs/border/background as rects over the laid-out glyph runs. **Resolve to concrete draw commands before the loop** — no `any` dispatch per glyph (doctrine §4). Click hit-testing maps a point → decoration → `revert`.

**Performance guard (P3/P4):** decoration draw cost is O(visible decorations), folded into the existing
viewport pass — no second pass, no per-frame allocation. Perf assert: 60 fps scroll unaffected with
1k decorations present (only the ~tens visible cost anything).

**Acceptance check:** `DecorationStoreTests` — add markers, apply an insert before/after/inside, assert
anchors shifted correctly and a deleted-through marker dropped; `decorations(in:)` returns only the
visible subset.

---

### Step 7 — Window surfaces (mount premium SwiftUI leaves) — amends AppShell

**Goal:** four reserved regions where add-ons mount UI, all premium per UX-00, none touching the render
loop.

**Do:**
1. `SurfaceRegion`: `.inspector` (trailing side panel, `.sidebar` material) | `.inlineBanner` (top strip, `.underWindowBackground`, the UX-00 *Inline Banner*) | `.overlay(anchor:)` (floating bar over the document, e.g. a find widget) | `.floatingPanel` (palette-class `NSPanel`, `.hudWindow`).
2. `WindowSurfaces` (`@MainActor`, per window): `mount(_ view: some View, in: SurfaceRegion) -> MountToken`, `unmount(MountToken)`. Wrap SwiftUI in `NSHostingView`; apply the region's `NSVisualEffectView` material; animate in with system motion honoring Reduce Motion.
3. **AppShell amendment:** the window lays out a content area + a collapsible trailing inspector + a top banner slot + an overlay layer; `WindowSurfaces` drives them. Inspector show/hide is a standard split-view animation. Mounted leaves are released when the window closes.

**Premium acceptance (UX-00):** materials, SF Symbols, semantic colors, system motion, VoiceOver
labels, full keyboard reachability, light/dark. A mounted leaf reads document state only via
`DocumentContext` async streams.

**Acceptance check:** `SurfaceMountTests` (logic-level) — mount/unmount returns/clears tokens; closing
the window releases hosted views (no retain). Manual: mount a demo inspector + banner + overlay and
verify materials and Esc-dismiss of the overlay.

---

### Step 8 — Status contributions + theme provider

**Goal:** finish the small seams.

**Do:**
1. `StatusContributions`: add-ons contribute `StatusItemSection` (rows for the menu-bar status menu, PRP-08) and `StatusStripChip` (chips for the bottom status strip, UX-00). Registry + change stream; AppShell renders them.
2. `ThemeProvider`: wraps the HighlightKit `Theme`; `current` + `changes` `AsyncStream`. A theme change triggers **one** full re-style (rare, allowed). **HighlightKit amendment:** expose `Theme` + a change hook to feed the provider.

**Acceptance check:** contribute a chip + a status-menu row and observe them surfaced; switch theme and
observe one `changes` emission and a single re-style.

---

### Step 9 — Wire construction in AppShell

**Goal:** build the contexts once and inject them.

**Do:** at launch build `AppContext`; per opened document build `DocumentContext` (engine pieces +
seams) and hand it to the window coordinator. No service singletons. Verify a demo add-on can:
register a command (appears in menu **and** palette), add an open interceptor, observe lifecycle +
text changes (with provenance), paint a gutter decoration with click-to-revert, and mount an inspector
panel — **using HostKit public API only**.

**Acceptance check:** the demo add-on (in `HostKitTests` + a tiny `AppShell` debug hook) exercises all
nine seams without importing any engine module beyond `HostKit`.

---

## 7. Tests

Per `CODING-DOCTRINE.md §7`, tests are the contract.

- **ContextTests** — build + read `AppContext`/`DocumentContext` with mocks.
- **CommandRegistryTests** — register/query/enable/unregister + change stream.
- **OpenRouterTests** — interceptor wins / falls through; `async`, non-blocking.
- **LifecycleTests** — event ordering; autosave timer cancelled on close (no leak).
- **TextChangeProvenanceTests** — provenance tagging; multi-edit = one undo; **perf assert: keystroke latency with N subscribers == baseline (P3)**.
- **DecorationStoreTests** — anchor shifting on insert/delete; deleted-through dropped; visible-range query; **perf assert: 60 fps scroll with 1k decorations (P4)**.
- **SurfaceMountTests** — mount/unmount tokens; window close releases leaves (no retain → P9/P10).

---

## 8. Definition of done

- [ ] `HostKit` builds; `AppShell` depends on it; all tests + perf asserts green.
- [ ] All nine seams present, mockable, and **cold-path** (no host API in any inner loop).
- [ ] Text-change stream proven **zero added keystroke latency** (P3) with subscribers attached.
- [ ] Decorations are offset-stable, O(visible) to draw, and don't regress scroll (P4).
- [ ] Window surfaces mount premium SwiftUI leaves (UX-00 materials/motion/VoiceOver) and release on close (P9/P10).
- [ ] The Step-9 demo add-on exercises every seam through **HostKit public API only**.
- [ ] Module amendments (below) landed in EditKit / RenderKit / FileKit / AppShell / HighlightKit.

### Module amendments this PRP introduces (track in each module's PRP)

| Module (PRP) | Amendment |
|---|---|
| EditKit (PRP-03) | `applyEdit(provenance:undoName:)`; post-edit `TextChange` emission; multi-edit single-undo grouping |
| RenderKit (PRP-02/07) | viewport draw queries `DecorationStore` for the visible range; gutter-marker draw in the reserved gutter; click-to-revert hit-testing |
| FileKit (PRP-04) | open pipeline consults `OpenRouter` before default text open |
| AppShell (PRP-08) | build/inject contexts; lay out + drive `WindowSurfaces`; emit lifecycle; render status contributions |
| HighlightKit (PRP-05) | expose `Theme` + change hook to `ThemeProvider` |

---

## 9. Manual verification

```bash
cd Editor
swift build
swift test --filter HostKit
```

Then run the debug add-on hook in `AppShell` and confirm, by eye:
- a contributed command appears in **both** the menu bar and the palette, with its SF Symbol;
- dropping/opening a registered extension is transformed by the interceptor;
- editing emits `.user` changes; a programmatic batch undoes as one step and emits `.programmatic`;
- a gutter marker tracks its line through inserts/deletes and reverts on click;
- an inspector panel + inline banner + overlay mount with system materials, animate with system
  motion (and not at all under Reduce Motion), and dismiss with Esc;
- closing the window releases every mounted leaf (no growth in resident memory across open/close cycles).
```
