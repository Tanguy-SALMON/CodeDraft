# PRP-09 — Spotlight-style Command Palette

## 1. Header

- **ID:** PRP-09
- **Title:** Spotlight-style command palette (command modal)
- **Module(s):** `AppShell` (palette window, command registry, fuzzy matcher, hotkey); reads from `FileKit` (recent-file/open seam) for the file-search half.
- **Depends on:** PRP-08 (AppShell: `NSApplication`, status item, menus, lifecycle). Hard rule per PRP-00 §4: do not start until PRP-08 is `DONE`.
- **Status:** TODO

---

## 2. Objective

Deliver a floating, centered, macOS-Spotlight-like command palette summoned by a keyboard shortcut. It is an **AppKit `NSPanel`** (`.nonactivatingPanel`, HUD/borderless, floating level, system-blur background via `NSVisualEffectView`) whose **contents** are a SwiftUI leaf view hosted in an `NSHostingView`. It fuzzy-searches **both** the command registry and files, supports arrow-key navigation + Enter to run and Esc to dismiss, is fully keyboard-operable, and summons in **< 50 ms** (P12) by being pre-built at launch.

---

## 3. Contract coverage

- `../PRP.md` §6 — *Spotlight-style command modal*: floating, centered, macOS-Spotlight-like, keyboard-summoned, searches commands **and** files, runs by keyboard alone, fast to open, fuzzy-matched, arrow-key + Enter, Esc to dismiss, native blur/rounded/system materials (not a custom-styled box). **Fully covered by this PRP.**
- `../PRP.md` §6 — *Quick access from the icon*: the status-item menu's "Command Palette…" item summons this palette (the registry + summon API are the seam; the menu wiring lives in PRP-08 and calls into this module).
- `../PRP.md` §7 — **P12**: summon (keypress → visible & typable) < 50 ms. Covered and asserted (§7 test + §9 manual check).
- Locked decision PRP-00 §2 — *Palette = `NSPanel` (`.nonactivatingPanel`) + `NSVisualEffectView`*; SwiftUI only for the leaf contents.
- Seam (PRP-00 §6 "no TODO without a seam"): `CommandRegistry` + `PaletteCommand` are the documented extension point where later layers register their own commands; nothing higher-level lives inside the core.

Out of scope here: the menu bar itself and lifecycle (PRP-08); the actual file-open mechanics and recent-files store (PRP-04 / PRP-08) — this PRP consumes them through a small `FileSearchSource` protocol.

---

## 4. Background the executor needs

Assume you do **not** know AppKit window internals. Read this before Step 1.

### 4.1 Why `NSPanel` and not `NSWindow`

A palette must appear **without stealing key/active status from the document window** the way a normal window would, and must float above everything. `NSPanel` is `NSWindow`'s subclass tuned for auxiliary/utility windows. The two style bits that matter:

- **`.nonactivatingPanel`** — the panel can become **key** (receive keystrokes, so the text field works) **without activating the app or deactivating the previously active window**. This is exactly Spotlight's behavior. Without it, summoning would reshuffle window focus and feel wrong.
- **`.hudWindow`** — gives the dark, translucent HUD chrome. We combine it with `.borderless` / `.titled` minus a title bar so there is **no title bar, no traffic lights** — just the rounded blurred rectangle.

Key gotchas:

- A borderless/HUD panel returns `false` from `canBecomeKey` by default. You **must** override `canBecomeKey` (and usually `canBecomeMain`) to return `true`, or the embedded `NSTextField`/SwiftUI `TextField` will never receive keystrokes.
- Set `panel.level = .floating` (or `.modalPanel`) so it sits above ordinary windows. Set `panel.hidesOnDeactivate = false` so it does not vanish oddly; we control dismissal ourselves.
- `panel.isFloatingPanel = true` and `panel.becomesKeyOnlyIfNeeded = false` so clicking/typing routes correctly.
- To get rounded corners with the blur, the panel must be **transparent** (`isOpaque = false`, `backgroundColor = .clear`), and the rounded/blurred look comes entirely from the `NSVisualEffectView` content (which has a `cornerRadius` on its layer). The panel itself draws nothing.

### 4.2 `NSVisualEffectView` (the native blur / material)

This is the system view that produces the live blur + vibrancy that automatically follows light/dark mode. Configure:

- `material = .hudWindow` (or `.sidebar` / `.menu` — `.hudWindow` reads most "Spotlight"). Materials are semantic and adapt to appearance automatically; **do not** hand-pick colors.
- `blendingMode = .behindWindow` so it blurs the desktop/windows behind the panel (true Spotlight glass), not just content within.
- `state = .active` so the blur is always on while visible (otherwise it goes inactive and looks flat).
- `wantsLayer = true`, `layer?.cornerRadius = 12`, `layer?.masksToBounds = true` for the rounded card.

The `NSVisualEffectView` is the panel's **`contentView`** (or the root view we add the hosting view into). The SwiftUI content is layered on top and should use **clear** backgrounds so the blur shows through (`.background(.clear)` / no opaque fills).

### 4.3 Hosting SwiftUI in AppKit — `NSHostingView`

PRP-00 §2 permits SwiftUI **only** for small leaf views; the palette contents qualify. `NSHostingView<Content: View>` wraps a SwiftUI view as an `NSView`. We add it as a subview of the visual-effect view, pinned with Auto Layout. The window/panel and all focus/level/hotkey logic stay in AppKit. The SwiftUI view owns: the search field, the results list, selection highlight, and per-row rendering. It talks to AppKit through an `@MainActor` `ObservableObject` view-model (`PaletteModel`).

Focus gotcha: SwiftUI `TextField` first-responder inside a hosted view can be flaky. We force focus on summon via `@FocusState` set in `.onAppear` **and** by calling `panel.makeFirstResponder(...)`; belt-and-suspenders so the field is typable immediately (P12 says "visible **and** typable").

### 4.4 Global / app hotkey registration

"Keyboard-summoned" needs a shortcut that works even when no document window is key. Two tiers — implement the **app-local** tier as the baseline (required), and the **global** tier as an optional seam:

1. **App-local (required):** a key equivalent on a menu item (lives in PRP-08's menu, e.g. View ▸ "Command Palette…" = `⌘⇧P` or `⌘K`). Selecting it calls `PaletteController.shared.toggle()`. This works whenever the app is active. Cheapest and most reliable; no entitlements.
2. **Global, app-wide even when not frontmost (optional seam):** register a system hotkey via `NSEvent.addGlobalMonitorForEvents(matching: .keyDown)` (observe only — cannot consume) **or** the Carbon `RegisterEventHotKey` API (can consume, survives focus). Carbon hot keys are the standard way to get a true global, consumable shortcut on macOS and remain supported. Expose this behind a `HotKeyRegistrar` protocol so it is a clean seam; the default app build wires only the menu equivalent.

This PRP implements tier 1 fully and ships tier 2 as a documented `HotKeyRegistrar` seam with a Carbon-based default implementation.

### 4.5 P12 strategy — < 50 ms summon

Do **not** build the panel on summon. At app launch (in PRP-08's `applicationDidFinishLaunching`, which calls into this module), construct the `NSPanel`, its `NSVisualEffectView`, and the `NSHostingView` **once** and keep them resident in `PaletteController`. The command list is **pre-indexed** at registration time (commands are tiny). Summon = `center on active screen` + `orderFront` + `makeKey` + clear the query — all O(1)/O(#commands) and well under a frame. **File search is the only potentially slow part, so it streams** on a background `Task` and never blocks the field becoming typable.

### 4.6 Fuzzy matching — subsequence scoring

We rank with a simple **subsequence** matcher: a query matches a candidate if every query character appears in the candidate **in order** (not necessarily contiguous). Among matches, score higher for:

- **Contiguous runs** (consecutive matched chars) — big bonus per run length.
- **Boundary matches** — a query char landing at a word start (start of string, or after a space / `_` / `-` / `/` / camelCase hump) gets a bonus.
- **Earliness** — matches near the front of the candidate beat late ones.
- **Shortness** — shorter candidates with the same matched chars rank higher (less "noise").

Case-insensitive compare, but keep matched index ranges so the UI can bold them. Non-matches return `nil` and are filtered out. This is cheap (single left-to-right greedy pass with a small lookahead bonus), more than fast enough for the command list and for streamed file batches.

---

## 5. Files

Create under `Editor/Sources/AppShell/Palette/`:

- `Editor/Sources/AppShell/Palette/PaletteCommand.swift` — `PaletteCommand`, `CommandRegistry`.
- `Editor/Sources/AppShell/Palette/FuzzyMatcher.swift` — `FuzzyMatcher`, `FuzzyMatch`.
- `Editor/Sources/AppShell/Palette/FileSearchSource.swift` — `FileSearchSource` protocol + `RecentFilesSource` default.
- `Editor/Sources/AppShell/Palette/PaletteModel.swift` — `PaletteModel` (`@MainActor ObservableObject`), `PaletteItem`.
- `Editor/Sources/AppShell/Palette/PaletteView.swift` — SwiftUI leaf view (field + results list).
- `Editor/Sources/AppShell/Palette/PalettePanel.swift` — `PalettePanel: NSPanel` (config + `canBecomeKey`).
- `Editor/Sources/AppShell/Palette/PaletteController.swift` — owns the prebuilt panel; `toggle()`/`show()`/`hide()`; bridges model ↔ panel.
- `Editor/Sources/AppShell/Palette/HotKeyRegistrar.swift` — `HotKeyRegistrar` protocol + `CarbonHotKeyRegistrar` default (tier-2 seam).

Modify (in PRP-08's code; this PRP only adds the calls):

- `Editor/Sources/AppShell/AppDelegate.swift` (or equivalent) — in `applicationDidFinishLaunching`: `PaletteController.shared.prepare()` and register built-in commands.
- `Editor/Sources/AppShell/MainMenu.swift` — add View ▸ "Command Palette…" item with key equivalent `⌘⇧P` → `PaletteController.shared.toggle()`.

Tests under `Editor/Tests/AppShellTests/`:

- `Editor/Tests/AppShellTests/FuzzyMatcherTests.swift`
- `Editor/Tests/AppShellTests/CommandRegistryTests.swift`
- `Editor/Tests/AppShellTests/PaletteModelTests.swift`
- `Editor/Tests/AppShellTests/PaletteSummonPerfTests.swift` (P12 assertion)

---

## 6. Steps

### Step 1 — Command registry + command model (the seam)

- **Goal:** A type-safe registry where commands register `(id, title, action)`; the palette lists them.
- **Do:**
  1. In `PaletteCommand.swift` define `struct PaletteCommand: Identifiable, Sendable` with `id: String` (stable, e.g. `"file.open"`), `title: String`, optional `subtitle: String?`, optional `keywords: [String]` (extra fuzzy targets, e.g. synonyms), and `action: @MainActor () -> Void`. Because `action` is a closure it is not `Sendable`; mark `PaletteCommand` `@MainActor` and drop `Sendable` — the registry is main-actor-only.
  2. Define `@MainActor final class CommandRegistry`. Storage: `private(set) var commands: [PaletteCommand] = []` and `private var index: [String: Int] = [:]` (id → position) to dedupe/replace.
  3. `func register(_ command: PaletteCommand)` — append or replace by id; this is the documented seam later layers call.
  4. `func register(id:title:subtitle:keywords:action:)` convenience overload.
  5. `func unregister(id: String)` for completeness.
  6. Expose `static let shared = CommandRegistry()` (a single app registry), and have `PaletteController` read from it.
- **Code sketch:**
  ```swift
  @MainActor
  struct PaletteCommand: Identifiable {
      let id: String
      let title: String
      var subtitle: String? = nil
      var keywords: [String] = []
      let action: @MainActor () -> Void
  }

  @MainActor
  final class CommandRegistry {
      static let shared = CommandRegistry()
      private(set) var commands: [PaletteCommand] = []
      private var index: [String: Int] = [:]

      func register(_ c: PaletteCommand) {
          if let i = index[c.id] { commands[i] = c }
          else { index[c.id] = commands.count; commands.append(c) }
      }
      func register(id: String, title: String, subtitle: String? = nil,
                    keywords: [String] = [], action: @escaping @MainActor () -> Void) {
          register(PaletteCommand(id: id, title: title, subtitle: subtitle,
                                  keywords: keywords, action: action))
      }
      func unregister(id: String) {
          guard let i = index.removeValue(forKey: id) else { return }
          commands.remove(at: i)
          index = Dictionary(uniqueKeysWithValues: commands.enumerated().map { ($1.id, $0) })
      }
  }
  ```
- **Acceptance check:** `CommandRegistryTests` — registering two commands then a third with a duplicate id leaves `commands.count == 2` and the duplicate's title is the latest; `unregister` removes it and reindexes (registering a new id afterward still maps correctly).

---

### Step 2 — Fuzzy matcher (subsequence scoring)

- **Goal:** A pure function that scores a query against a candidate string, returns `nil` for no match, and reports matched character ranges.
- **Do:**
  1. In `FuzzyMatcher.swift` define `struct FuzzyMatch { let score: Int; let matchedIndices: [Int] }`.
  2. Define `enum FuzzyMatcher { static func match(query: String, in candidate: String) -> FuzzyMatch? }`.
  3. Empty query → return `FuzzyMatch(score: 0, matchedIndices: [])` (everything matches, no highlight) so an empty field shows all commands.
  4. Lowercase both into `[Character]` arrays once. Greedy left-to-right: walk the candidate; whenever the current candidate char equals the current query char, record the index, advance the query pointer.
  5. If the query pointer did not reach the end → return `nil` (not a subsequence).
  6. Scoring while walking: start `score = 0`. For each matched char add `+10` base; if it directly follows the previous matched char (contiguous) add `+15`; if it is at a word boundary (index 0, or previous candidate char is in `[" ", "_", "-", "/", "."]`, or camelCase hump = prev lowercase & this uppercase in the **original** candidate) add `+10`; subtract the gap distance since the previous match (penalize spread): `score -= min(gap, 10)`. After the loop add an earliness bonus `+(maxLen - firstMatchedIndex)` and a shortness bonus `+(maxLen - candidate.count).clamped(min: 0)`.
  7. Return `FuzzyMatch(score:, matchedIndices:)`.
  8. Add `static func best(query:in candidates:[String]) -> FuzzyMatch?` helper that returns the highest-scoring match across a command's `[title] + keywords` (so keyword hits count).
- **Code sketch:**
  ```swift
  struct FuzzyMatch { let score: Int; let matchedIndices: [Int] }

  enum FuzzyMatcher {
      private static let boundary: Set<Character> = [" ", "_", "-", "/", "."]

      static func match(query: String, in candidate: String) -> FuzzyMatch? {
          if query.isEmpty { return FuzzyMatch(score: 0, matchedIndices: []) }
          let cand = Array(candidate)
          let q = Array(query.lowercased())
          var qi = 0, score = 0, lastMatch = -2, firstMatch = -1
          var hits: [Int] = []
          for (ci, ch) in cand.enumerated() {
              guard qi < q.count, Character(ch.lowercased()) == q[qi] else { continue }
              if firstMatch < 0 { firstMatch = ci }
              score += 10
              if ci == lastMatch + 1 { score += 15 }           // contiguous
              let prev = ci > 0 ? cand[ci - 1] : " "
              let hump = ci > 0 && cand[ci-1].isLowercase && ch.isUppercase
              if ci == 0 || boundary.contains(prev) || hump { score += 10 } // boundary
              if lastMatch >= 0 { score -= min(ci - lastMatch - 1, 10) }    // gap penalty
              hits.append(ci); lastMatch = ci; qi += 1
          }
          guard qi == q.count else { return nil }
          score += max(0, cand.count - firstMatch)             // earliness
          score += max(0, 64 - cand.count)                     // shortness
          return FuzzyMatch(score: score, matchedIndices: hits)
      }

      static func best(query: String, in candidates: [String]) -> FuzzyMatch? {
          candidates.compactMap { match(query: query, in: $0) }
                    .max { $0.score < $1.score }
      }
  }
  ```
- **Acceptance check:** `FuzzyMatcherTests` —
  - `match("of", in: "Open File")` is non-nil and `matchedIndices == [0, 5]` (O of "Open", f of "File").
  - `match("xyz", in: "Open File")` is `nil`.
  - `match("opn", in: "Open")` outscores `match("opn", in: "Operation Pane")` (contiguous + shorter wins).
  - Empty query returns score 0, empty indices.
  - Boundary: `match("nf", in: "New File")` scores higher than `match("nf", in: "Confirm")` (both boundary vs mid-word).

---

### Step 3 — File search source (seam to FileKit/recents)

- **Goal:** A protocol the palette uses to stream file candidates, plus a default backed by recent files; keeps FileKit decoupled.
- **Do:**
  1. In `FileSearchSource.swift` define `protocol FileSearchSource: Sendable { func search(query: String) -> AsyncStream<FileHit> }` where `struct FileHit: Sendable { let url: URL; let display: String }` (`display` = last path component; full path is the subtitle).
  2. Default `struct RecentFilesSource: FileSearchSource` — wraps the recent-files list maintained by PRP-08's status item (injected as `() -> [URL]`). Its `search` yields recents whose path fuzzy-matches the query; for an empty query it yields all recents (most-recent first). Streaming here is trivial but the **protocol stays `AsyncStream`** so a later directory/Spotlight-backed source can stream lazily without changing callers (PRP-00 §6 "everything streams").
  3. Document in a `///` comment that richer sources (a `mdfind`/Spotlight source, a workspace-tree walker) attach here — this is the file-search seam; the core ships only recents.
- **Code sketch:**
  ```swift
  struct FileHit: Sendable { let url: URL; let display: String }

  protocol FileSearchSource: Sendable {
      /// Streams file candidates for `query`. Empty query ⇒ default/recent set.
      func search(query: String) -> AsyncStream<FileHit>
  }

  struct RecentFilesSource: FileSearchSource {
      let recents: @Sendable () -> [URL]
      func search(query: String) -> AsyncStream<FileHit> {
          AsyncStream { cont in
              for url in recents() {
                  let name = url.lastPathComponent
                  if query.isEmpty || FuzzyMatcher.match(query: query, in: name) != nil
                      || FuzzyMatcher.match(query: query, in: url.path) != nil {
                      cont.yield(FileHit(url: url, display: name))
                  }
              }
              cont.finish()
          }
      }
  }
  ```
- **Acceptance check:** A unit test injects a `RecentFilesSource` with three URLs; collecting `search("")` yields all three in order; `search("<substring of one name>")` yields only the matching hit(s).

---

### Step 4 — Palette model (commands + files, ranked, streaming)

- **Goal:** A `@MainActor ObservableObject` that holds the query, recomputes ranked results (commands first, files streamed in), tracks the selected row, and runs the selection.
- **Do:**
  1. In `PaletteModel.swift` define `enum PaletteItem: Identifiable` with cases `.command(PaletteCommand, FuzzyMatch)` and `.file(FileHit, FuzzyMatch)`; `id` derives from the command id / file url.
  2. `@MainActor final class PaletteModel: ObservableObject` with `@Published var query = ""`, `@Published var results: [PaletteItem] = []`, `@Published var selection: Int = 0`.
  3. Inject `registry: CommandRegistry` and `fileSource: FileSearchSource`.
  4. `func updateResults()` (called on `query` change, debounced ~30 ms): synchronously rank commands (fast, in-memory) and publish them immediately so the list is never blank; then cancel any prior file `Task`, start a new one that consumes `fileSource.search(query)` and merges/re-sorts file hits in as they stream. Reset `selection = 0` on each query change. **Commands always rank above files** at equal score so common actions stay on top.
  5. Ranking: for commands use `FuzzyMatcher.best(query:in: [cmd.title] + cmd.keywords)`; for files use `FuzzyMatcher.match(query:in: hit.display)` (fallback to full path). Drop `nil`. Sort by score desc, then title asc for stability.
  6. `func moveSelection(_ delta: Int)` clamps `selection` into `0..<results.count` (wrap or clamp — clamp is fine).
  7. `func runSelected()` — guard a valid row; for `.command` call its `action()`; for `.file` call an injected `open: (URL) -> Void` (wired in Step 7 to PRP-08's open path); then ask the controller to `hide()`.
  8. `func reset()` — clear query, results, selection (called on hide so reopening is clean).
- **Code sketch:**
  ```swift
  @MainActor
  final class PaletteModel: ObservableObject {
      @Published var query = "" { didSet { scheduleUpdate() } }
      @Published private(set) var results: [PaletteItem] = []
      @Published var selection = 0

      private let registry: CommandRegistry
      private let fileSource: FileSearchSource
      var onRun: () -> Void = {}            // controller sets to hide()
      var openFile: (URL) -> Void = { _ in }
      private var fileTask: Task<Void, Never>?
      private var debounce: Task<Void, Never>?

      func scheduleUpdate() {
          debounce?.cancel()
          debounce = Task { try? await Task.sleep(for: .milliseconds(30)); updateResults() }
      }
      func updateResults() {
          selection = 0
          var items = registry.commands.compactMap { c -> PaletteItem? in
              FuzzyMatcher.best(query: query, in: [c.title] + c.keywords)
                  .map { .command(c, $0) }
          }
          items.sort { $0.score > $1.score }
          results = items                                  // commands shown instantly
          fileTask?.cancel()
          fileTask = Task {
              for await hit in fileSource.search(query) {
                  guard let m = FuzzyMatcher.match(query: query, in: hit.display)
                          ?? FuzzyMatcher.match(query: query, in: hit.url.path) else { continue }
                  results = mergeFile(.file(hit, m), into: results)
              }
          }
      }
      func moveSelection(_ d: Int) {
          guard !results.isEmpty else { return }
          selection = min(max(0, selection + d), results.count - 1)
      }
      func runSelected() {
          guard results.indices.contains(selection) else { return }
          switch results[selection] {
          case .command(let c, _): c.action()
          case .file(let f, _): openFile(f.url)
          }
          onRun()
      }
  }
  ```
  (`PaletteItem.score` is a computed property returning the wrapped match's score; `mergeFile` inserts the file item keeping commands-first/score order.)
- **Acceptance check:** `PaletteModelTests` (no UI) — set `query = "open"`, call `updateResults()` synchronously, assert the "Open File" command is `results[0]`; assert files appear after commands; `moveSelection(+1)` then `runSelected()` invokes the correct command's action (verify via a flag the test action flips). Empty query lists all commands.

---

### Step 5 — SwiftUI leaf view

- **Goal:** The visible palette contents: a search field with focus, a scrollable ranked results list, selection highlight, bolded matched characters, all keyboard-driven, on a clear background so the blur shows.
- **Do:**
  1. In `PaletteView.swift` define `struct PaletteView: View` with `@ObservedObject var model: PaletteModel` and `@FocusState private var fieldFocused: Bool`.
  2. Top: a borderless `TextField("Search commands and files…", text: $model.query)` styled `.plain`, large font, `.focused($fieldFocused)`, `.onAppear { fieldFocused = true }`.
  3. Below: `ScrollViewReader { ScrollView { LazyVStack { ForEach(model.results) { row } } } }`; scroll to `model.selection` with `.onChange(of: model.selection)` so the selected row stays visible during arrow navigation.
  4. Each row: icon (SF Symbol — `command` for commands, `doc` for files), title with matched indices bolded (build an `AttributedString` from `FuzzyMatch.matchedIndices`), subtitle (command subtitle / file path) dimmed. Highlight the row at `model.selection` with `.background(.selection)` / accent fill.
  5. Backgrounds: every container uses `.background(.clear)` / no opaque fill so the `NSVisualEffectView` blur is visible. Add modest padding and a fixed content width (~640 pt) like Spotlight.
  6. Keyboard: attach `.onKeyPress` (macOS 14+) or rely on the panel's `keyDown` (Step 6) for ↑/↓/Enter/Esc. Prefer routing keys from the panel (Step 6) so it works even before the field has focus; the SwiftUI view only needs to render selection. Clicking a row sets `model.selection` and runs it (mouse is a bonus; keyboard is the contract).
  7. Make matched-character bolding a small helper `func attributed(_ s: String, _ idx: [Int]) -> AttributedString`.
- **Code sketch:**
  ```swift
  struct PaletteView: View {
      @ObservedObject var model: PaletteModel
      @FocusState private var fieldFocused: Bool
      var body: some View {
          VStack(spacing: 0) {
              TextField("Search commands and files…", text: $model.query)
                  .textFieldStyle(.plain).font(.system(size: 22))
                  .focused($fieldFocused).padding(16)
              Divider().opacity(0.2)
              ScrollViewReader { proxy in
                  ScrollView {
                      LazyVStack(spacing: 2) {
                          ForEach(Array(model.results.enumerated()), id: \.element.id) { i, item in
                              PaletteRow(item: item, selected: i == model.selection)
                                  .id(i)
                                  .onTapGesture { model.selection = i; model.runSelected() }
                          }
                      }.padding(8)
                  }
                  .onChange(of: model.selection) { _, s in proxy.scrollTo(s) }
              }
          }
          .frame(width: 640)
          .background(.clear)
          .onAppear { fieldFocused = true }
      }
  }
  ```
- **Acceptance check:** Build succeeds; in a SwiftUI preview (`#Preview` with a stub model holding 3 fake commands) the field is focused on appear, results render, the selected row is visually highlighted, and matched characters appear bold. (No automated assertion — visual; the perf/behavior assertions live in Steps 6–7.)

---

### Step 6 — The `NSPanel` (config, key handling, blur)

- **Goal:** A borderless HUD `NSPanel` that can become key, floats, shows the system blur, hosts the SwiftUI view, and translates ↑/↓/Enter/Esc into model actions.
- **Do:**
  1. In `PalettePanel.swift` define `final class PalettePanel: NSPanel`. Override `var canBecomeKey: Bool { true }` and `var canBecomeMain: Bool { false }`.
  2. Designated init: `super.init(contentRect: …, styleMask: [.nonactivatingPanel, .hudWindow, .titled, .fullSizeContentView], backing: .buffered, defer: false)` then set `titleVisibility = .hidden`, `titlebarAppearsTransparent = true`, `standardWindowButton(.closeButton)?.isHidden = true` (and miniaturize/zoom), `isMovableByWindowBackground = false`, `level = .floating`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = true`, `isFloatingPanel = true`, `hidesOnDeactivate = false`, `becomesKeyOnlyIfNeeded = false`, `animationBehavior = .utilityWindow`.
  3. Build the content: an `NSVisualEffectView` (`material = .hudWindow`, `blendingMode = .behindWindow`, `state = .active`, `wantsLayer = true`, `layer.cornerRadius = 12`, `layer.masksToBounds = true`) set as `contentView`. Add the `NSHostingView(rootView: PaletteView(model:))` as its subview, Auto-Layout-pinned to all edges.
  4. Override `keyDown(with:)`: map `kVK_DownArrow` → `model.moveSelection(+1)`, `kVK_UpArrow` → `model.moveSelection(-1)`, `kVK_Return`/`kVK_ANSI_KeypadEnter` → `model.runSelected()`, `kVK_Escape` → `controller.hide()`. For any other key, call `super.keyDown` so the text field receives it. (Routing nav keys at the panel guarantees keyboard-only operation regardless of SwiftUI focus quirks — addresses the "keyboard alone" contract.)
  5. Also override `cancelOperation(_:)` (the responder-chain Esc) → `controller.hide()` as a backstop.
- **Code sketch:**
  ```swift
  final class PalettePanel: NSPanel {
      private let model: PaletteModel
      var onEscape: () -> Void = {}

      init(model: PaletteModel) {
          self.model = model
          super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                     styleMask: [.nonactivatingPanel, .hudWindow, .titled, .fullSizeContentView],
                     backing: .buffered, defer: false)
          titleVisibility = .hidden; titlebarAppearsTransparent = true
          isOpaque = false; backgroundColor = .clear; hasShadow = true
          level = .floating; isFloatingPanel = true
          hidesOnDeactivate = false; becomesKeyOnlyIfNeeded = false
          [.closeButton, .miniaturizeButton, .zoomButton].forEach {
              standardWindowButton($0)?.isHidden = true
          }
          let fx = NSVisualEffectView()
          fx.material = .hudWindow; fx.blendingMode = .behindWindow; fx.state = .active
          fx.wantsLayer = true; fx.layer?.cornerRadius = 12; fx.layer?.masksToBounds = true
          let host = NSHostingView(rootView: PaletteView(model: model))
          host.translatesAutoresizingMaskIntoConstraints = false
          fx.addSubview(host)
          NSLayoutConstraint.activate([
              host.topAnchor.constraint(equalTo: fx.topAnchor),
              host.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
              host.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
              host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
          ])
          contentView = fx
      }
      override var canBecomeKey: Bool { true }
      override var canBecomeMain: Bool { false }

      override func keyDown(with e: NSEvent) {
          switch Int(e.keyCode) {
          case kVK_DownArrow: model.moveSelection(+1)
          case kVK_UpArrow:   model.moveSelection(-1)
          case kVK_Return, kVK_ANSI_KeypadEnter: model.runSelected()
          case kVK_Escape:    onEscape()
          default: super.keyDown(with: e)
          }
      }
      override func cancelOperation(_ s: Any?) { onEscape() }
  }
  ```
  (`kVK_*` come from `import Carbon.HIToolbox`.)
- **Acceptance check:** A focused UI smoke test (or manual, see §9): summoning shows a rounded, blurred, title-bar-less panel centered on screen; typing fills the field; ↓/↑ move the highlight; Esc closes it; the panel becomes key **without** the previously active window losing its place (the app does not visibly "switch windows").

---

### Step 7 — Controller: prebuild, summon, hide (P12)

- **Goal:** A singleton that builds the panel **once at launch**, summons it in < 50 ms, centers it, focuses the field, and hides/cleans up.
- **Do:**
  1. In `PaletteController.swift` define `@MainActor final class PaletteController` with `static let shared`.
  2. `private var panel: PalettePanel?` and `private let model: PaletteModel`.
  3. `func prepare()` — called from PRP-08's `applicationDidFinishLaunching`. Construct `PaletteModel` (inject `CommandRegistry.shared` + `RecentFilesSource`), wire `model.onRun = { [weak self] in self?.hide() }`, `model.openFile = { url in /* PRP-08 open path */ }`, then **construct the `PalettePanel` now** (eager) and set `panel.onEscape = { [weak self] in self?.hide() }`. Do **not** order it front. This is the P12 trick: all allocation/layout cost is paid at launch.
  4. `func toggle()` — if visible call `hide()`, else `show()`.
  5. `func show()` — `model.reset()`; center the panel on the **active** screen (`NSScreen.main` or the screen of the key window; position slightly above center, ~20% from top, Spotlight-style) via `setFrameOrigin`; `orderFrontRegardless()`; `makeKey()`; `panel.makeFirstResponder(panel.contentView)` so the field is typable immediately. No view construction here.
  6. `func hide()` — `panel.orderOut(nil)`; `model.reset()`.
  7. Add `func registerBuiltInCommands()` (called from `prepare`) that registers core actions as a seam example: `file.new`, `file.open`, `file.save`, `edit.find`, `view.toggleWrap`, each `action` calling into PRP-08/other modules' existing handlers. These prove the registry works and give the palette real content.
- **Code sketch:**
  ```swift
  @MainActor
  final class PaletteController {
      static let shared = PaletteController()
      private let model = PaletteModel(registry: .shared,
                                       fileSource: RecentFilesSource(recents: { RecentFiles.urls }))
      private var panel: PalettePanel?

      func prepare() {                          // launch-time; pays P12 cost upfront
          model.onRun = { [weak self] in self?.hide() }
          model.openFile = { url in DocumentOpener.open(url) }   // PRP-08 seam
          let p = PalettePanel(model: model)
          p.onEscape = { [weak self] in self?.hide() }
          panel = p
          registerBuiltInCommands()
      }
      func toggle() { (panel?.isVisible ?? false) ? hide() : show() }
      func show() {
          guard let p = panel else { return }
          model.reset()
          if let scr = (NSApp.keyWindow?.screen ?? NSScreen.main) {
              let f = scr.visibleFrame
              let x = f.midX - p.frame.width / 2
              let y = f.maxY - f.height * 0.22 - p.frame.height
              p.setFrameOrigin(NSPoint(x: x, y: y))
          }
          p.orderFrontRegardless(); p.makeKey()
          p.makeFirstResponder(p.contentView)
      }
      func hide() { panel?.orderOut(nil); model.reset() }
  }
  ```
- **Acceptance check:** Calling `prepare()` then `show()` twice (hide between) does not re-allocate the panel (assert the panel instance is identity-stable). The panel appears centered-upper on the active screen. Field is first responder after `show()`. P12 measured in Step 8.

---

### Step 8 — Hotkey + menu wiring; P12 measurement

- **Goal:** Bind the summon shortcut and a menu item; assert summon < 50 ms.
- **Do:**
  1. In `HotKeyRegistrar.swift` define `protocol HotKeyRegistrar { func register(_ handler: @escaping @MainActor () -> Void) }` and a default `final class CarbonHotKeyRegistrar: HotKeyRegistrar` using `RegisterEventHotKey` (e.g. `⌘⇧Space`) with an `InstallEventHandler` that dispatches to the handler on the main actor. Document that this is the optional global tier; the required path is the menu equivalent.
  2. In PRP-08's `MainMenu.swift`, add to the **View** menu an item titled "Command Palette…" with key equivalent `keyEquivalent: "p", keyEquivalentModifierMask: [.command, .shift]`, target/selector calling `PaletteController.shared.toggle()`. This is the baseline summon and needs no entitlement.
  3. In PRP-08's `applicationDidFinishLaunching`, call `PaletteController.shared.prepare()` **before** the app is fully interactive (so the panel is prebuilt), and optionally `CarbonHotKeyRegistrar().register { PaletteController.shared.toggle() }`.
  4. Write `PaletteSummonPerfTests` (P12): in a host that has already called `prepare()`, measure the time from `show()` start to the panel being `isVisible && panel.firstResponder` accepting text. Use `XCTClock`/`ContinuousClock` or `measure { }`. Assert median < 50 ms. (Because the panel is prebuilt, `show()` is just origin math + `orderFront` + `makeKey`.)
- **Code sketch:**
  ```swift
  // MainMenu.swift (PRP-08), inside the View menu:
  let palette = NSMenuItem(title: "Command Palette…",
                           action: #selector(AppActions.togglePalette),
                           keyEquivalent: "p")
  palette.keyEquivalentModifierMask = [.command, .shift]
  viewMenu.addItem(palette)

  // AppActions:
  @objc func togglePalette(_ sender: Any?) { PaletteController.shared.toggle() }

  // Perf test:
  func testSummonUnder50ms() {
      PaletteController.shared.prepare()
      measure(metrics: [XCTClockMetric()]) {
          PaletteController.shared.show()
          PaletteController.shared.hide()
      }
      // assert average < 0.050s via measure baseline, or hand-time with ContinuousClock.
  }
  ```
- **Acceptance check:** Pressing `⌘⇧P` in the running app shows the palette and the field is typable; the perf test reports median summon < 50 ms (P12). Selecting a command from the palette runs it and the palette dismisses.

---

## 7. Tests

| File | Cases |
|---|---|
| `Editor/Tests/AppShellTests/CommandRegistryTests.swift` | register/replace-by-id (count stays 2, latest title wins); `unregister` removes + reindexes; convenience overload builds the right command. |
| `Editor/Tests/AppShellTests/FuzzyMatcherTests.swift` | subsequence match indices; non-match → `nil`; contiguous beats spread; boundary bonus; shortness tiebreak; empty query → score 0 / empty indices; `best(in:)` picks the strongest of title+keywords. |
| `Editor/Tests/AppShellTests/PaletteModelTests.swift` | `query="open"` ⇒ Open command at `results[0]`; commands rank above files; files merge in after commands; `moveSelection` clamps; `runSelected()` invokes the right action; empty query lists all commands; `reset()` clears state. |
| `Editor/Tests/AppShellTests/PaletteSummonPerfTests.swift` | **P12**: after `prepare()`, `show()`→typable median < 50 ms; panel instance identity stable across repeated show/hide. |

All test files end in `Tests.swift`, one `XCTestCase` per type under test (PRP-00 §6). Model/registry/matcher tests are headless (no window); the panel/controller tests run on `@MainActor`.

---

## 8. Definition of done

- [ ] `CommandRegistry` + `PaletteCommand` exist; later layers can `register(...)` commands (seam documented).
- [ ] `FuzzyMatcher` implements subsequence scoring with contiguous/boundary/earliness/shortness bonuses and reports matched indices; all `FuzzyMatcherTests` pass.
- [ ] `FileSearchSource` protocol + `RecentFilesSource` default; palette searches **both** commands and files; file results stream via `AsyncStream` and never block field focus.
- [ ] `PaletteModel` ranks commands-first, merges streamed files, tracks selection, runs the selection; all `PaletteModelTests` pass.
- [ ] `PaletteView` (SwiftUI leaf, via `NSHostingView`) renders field + ranked list, focuses on appear, highlights selection, bolds matched chars, clear background so blur shows.
- [ ] `PalettePanel` is an `NSPanel` with `.nonactivatingPanel` + `.hudWindow`, `canBecomeKey == true`, floating level, transparent, `NSVisualEffectView` (`.hudWindow` material, `.behindWindow` blending, rounded corners) — native blur, not a custom box; follows light/dark automatically.
- [ ] ↑/↓ navigate, Enter runs, Esc dismisses, summoning is keyboard-only operable; nav keys routed at the panel so they work regardless of SwiftUI focus.
- [ ] `PaletteController` prebuilds the panel at launch and `show()` only orders-front/centers/focuses (no construction); panel identity stable across summons.
- [ ] Summon shortcut wired: required menu equivalent (`⌘⇧P`) + optional Carbon global-hotkey seam (`HotKeyRegistrar`).
- [ ] **P12**: `PaletteSummonPerfTests` reports summon (key→visible & typable) median < 50 ms on the reference machine.
- [ ] PRP-08 `applicationDidFinishLaunching` calls `PaletteController.shared.prepare()`; built-in commands registered.
- [ ] All §7 tests green via `swift test`.

---

## 9. Manual verification

Run from the repo root (`Editor/`):

1. **Unit + perf tests:**
   ```sh
   cd Editor && swift test --filter AppShellTests
   ```
   Expect: `CommandRegistryTests`, `FuzzyMatcherTests`, `PaletteModelTests`, `PaletteSummonPerfTests` all pass; the perf test prints a summon time and the assertion `< 0.050s` holds.

2. **Build & run the app** (Xcode):
   ```sh
   open App/TextCoreApp.xcodeproj   # then ⌘R
   ```
   With the app frontmost (any or no document window):
   - Press **⌘⇧P**. A rounded, **blurred** (you can see the desktop through it), title-bar-less panel appears **centered, upper-third** of the active screen, with a focused search field — *immediately*, no visible delay (P12).
   - The look matches macOS Spotlight (system material, rounded, vibrant), **not** a flat custom box. Toggle System Settings ▸ Appearance light↔dark: the palette follows automatically.
   - Type `open` — the **Open File** command appears at the top; recent **files** matching appear below the commands and stream in without the field stalling.
   - Press **↓ / ↑** — the selection highlight moves and auto-scrolls to stay visible. Matched characters in each row are **bold**.
   - Press **Enter** on a command — it runs and the palette dismisses. Re-summon, press **Esc** — it dismisses with no action.
   - Confirm the previously active document window did **not** lose its place / did not visibly "switch" when the palette took focus (effect of `.nonactivatingPanel`).
   - Open the **View** menu — "Command Palette… ⇧⌘P" is listed (native menu integration).

3. **P12 stopwatch (optional sanity):** add a temporary `let t = ContinuousClock().now` at the top of `show()` and print `t.duration(to: .now)` after `makeFirstResponder`; it should read well under 50 ms. Remove before commit.
