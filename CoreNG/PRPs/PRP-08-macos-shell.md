# PRP-08 — AppShell: NSApplication, Status Item, Native Menus & Lifecycle

| Field | Value |
|---|---|
| **ID** | PRP-08 |
| **Title** | AppShell — NSApplication, always-present menu-bar icon, native menu bar, window lifecycle, drag-and-drop |
| **Module(s)** | `AppShell/` (new code in this PRP; PRP-09 adds the palette to the same module) |
| **Depends on** | PRP-02 (RenderKit viewport view), PRP-03 (EditKit), PRP-04 (FileKit open/save) — all must be `Status: DONE` |
| **Status** | TODO |

---

## 2. Objective

Deliver the native macOS shell that hosts the editor: an `NSApplication` running with
`.accessory` activation policy so the app can live icon-only with **no window**, an
always-present **menu-bar (status-bar) icon** (`NSStatusItem`), a curated **native menu bar**
(App / File / Edit / Find / View / Window / Help) with standard shortcuts and the Services menu,
**drag-and-drop** of files onto the status icon, and a correct **window lifecycle** (launch,
reopen-from-dock, NSWindow restoration of last position, multi-window, graceful quit that never
loses unsaved work and never hangs). The Spotlight palette is **out of scope here** — it is
PRP-09; this PRP only exposes the seam (`summonPalette()`) that PRP-09 fills in.

---

## 3. Contract coverage

Covers `../PRP.md` §6 (macOS integration) **except** the Spotlight-style command modal (PRP-09):

- **Menu-bar icon, always present** — `NSStatusItem` created at launch, lives with no window open. (§6 bullet 1)
- **Drag-and-drop onto the icon** — status item button registered as an `NSDraggingDestination`; dropped files open immediately. (§6 bullet 2)
- **Quick access from the icon** — click opens an `NSMenu` with Recent Files, Favorites, New, Open, "Open Command Palette" (seam) — works before any window exists. (§6 bullet 3)
- **Native menu bar, curated** — App/File/Edit/Find/View/Window/Help with only used items; empty placeholders acceptable; reads as a real native Mac app; standard shortcuts (⌘N/O/S/Z/⇧⌘Z/⌘F/⌘W/⌘Q…) wired; **Services menu** installed. (§6 bullet 4)
- **System-native everything** — real window chrome/title bar, automatic light/dark (no manual appearance code), full-screen, standard drag-and-drop. (§6 bullet 6)
- **Lifecycle done right** — launch, reopen-from-dock, restore-last-window/position via `NSWindowRestoration`, multi-window, graceful quit that never loses unsaved work and never hangs. (§6 bullet 7)
- **Light footprint at rest** — `.accessory` policy + no idle timers/polling ⇒ idle (icon only, no window). (§6 bullet 8)

Performance targets:

- **P1** — Cold launch to interactive (icon + empty window) **< 300 ms**. Asserted in §7 launch test.
- **P10** — Idle footprint (icon only, no window) **< 30 MB resident, ~0% CPU**. Asserted in §7 idle test.

Satisfies these `../PRP.md` §10 acceptance items: "Idle menu-bar-only mode is light (P10) and the
icon opens dropped files" and "Graceful quit never loses unsaved work and never hangs."

---

## 4. Background the executor needs

Assume the executor does **not** know AppKit. Spell out every API.

### 4.1 NSApplication & activation policy

- An AppKit app needs an `NSApplication` instance (`NSApplication.shared`) and an object conforming
  to `NSApplicationDelegate` set as `NSApplication.shared.delegate`.
- **Activation policy** controls Dock/menu-bar presence:
  - `.regular` — normal app: Dock icon + menu bar.
  - `.accessory` — **no Dock icon**, no global menu bar until activated; can show windows and
    panels and a status item. This is what lets us run "icon only, no window."
  - `.prohibited` — UI-less.
- We use `.accessory` (locked in PRP-00 §2). Set it **before** finishing launch:
  `NSApp.setActivationPolicy(.accessory)`.
- Because we are `.accessory`, the app does **not** auto-activate or auto-show the global menu bar.
  When the user opens a document window we must call
  `NSApp.activate(ignoringOtherApps: true)` and make the window key+front so the menu bar appears.
  When the last window closes we stay alive as a menu-bar agent (do **not** terminate).
- **Do NOT** use SwiftUI `@main App` lifecycle. PRP-00 §2 locks AppKit shell. Use a classic
  `@main`-annotated entry that builds `NSApplication` manually, or an `@NSApplicationMain`-style
  delegate. We use an explicit `main.swift`-free `@main struct` calling `NSApplicationMain`.

### 4.2 NSStatusItem (the menu-bar icon)

- `NSStatusBar.system.statusItem(withLength:)` returns an `NSStatusItem`. Use
  `NSStatusItem.variableLength` for length.
- **Keep a strong reference** to the `NSStatusItem` for the lifetime of the app (store it on the
  delegate / a `StatusController`). If it is deallocated the icon vanishes.
- The clickable part is `statusItem.button` (an `NSStatusBarButton`, an `NSButton` subclass).
  - Set its image: `button.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: "TextCore")`.
    Mark it as a template so it auto-adapts to light/dark menu bar:
    `button.image?.isTemplate = true`.
- **Two behaviors on one button** (menu on click, but also a drop target):
  - For a plain click-to-open-menu, you can set `statusItem.menu = theMenu`. BUT if you set
    `.menu`, the button no longer sends its action on click, and drag-and-drop on the button is
    awkward.
  - We instead set a **target/action** on the button and pop the menu manually, so the same button
    can also be a drag destination. Set:
    `button.target = self; button.action = #selector(statusButtonClicked); button.sendAction(on: [.leftMouseUp])`.
  - In the action, show the menu with
    `statusItem.menu = menu; button.performClick(nil); statusItem.menu = nil` — OR the cleaner
    approach: `menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)`.
    Use `popUp(...)` so the button stays a drag destination.

### 4.3 Drag-and-drop onto the status button

- The status button is an `NSView`; make it accept file drags:
  `button.registerForDraggedTypes([.fileURL])` (`.fileURL` is `NSPasteboard.PasteboardType.fileURL`).
- `NSStatusBarButton` already forwards dragging methods if its `target` (or a subclass) implements
  them. The robust path is to **subclass** `NSStatusBarButton` is not possible (the system creates
  it). Instead, AppKit forwards drag operations to the button's *cell*/view delegate chain only if
  overridden. The reliable approach: assign the button a custom `draggingDestination` by making the
  **status controller** conform to `NSDraggingDestination` and using a thin `NSView`/`NSButton`
  cannot be swapped in. **Therefore** we use the documented working pattern: keep `statusItem.button`
  and override drag handling by setting the button's
  `button.window`? — no. Use this concrete, known-good approach: create the status item, then call
  `button.registerForDraggedTypes([.fileURL])` and implement the dragging methods by assigning the
  button's target to a `StatusItemDragView` that we add as a subview filling the button OR by
  subclassing via `object_setClass`. **Chosen, simplest reliable path:** add a custom
  `NSView` subclass (`StatusDropView`) as a subview of `button`, sized to fill it, with
  `autoresizingMask = [.width, .height]`; it implements `NSDraggingDestination`. The subview sits
  on top, handles drops, and lets clicks fall through (`hitTest` returns `nil` for non-drag so the
  button still gets the click — see Step 4 for the exact override).
- Dragging protocol methods to implement on `StatusDropView`:
  - `draggingEntered(_:) -> NSDragOperation` — return `.copy` if the pasteboard has `.fileURL`,
    else `[]`. Optionally `button.highlight(true)`.
  - `performDragOperation(_:) -> Bool` — read URLs from
    `sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]`,
    open each via `OpenCoordinator.open(url:)`, return `true`.
  - `draggingExited(_:)` / `draggingEnded(_:)` — `button.highlight(false)`.

### 4.4 NSMenu construction

- `NSMenu(title:)` then add `NSMenuItem(title:action:keyEquivalent:)` items; nest submenus by
  setting `parentItem.submenu = NSMenu(...)`.
- **The main menu bar** is `NSApp.mainMenu = menu`. The top-level items are themselves menu items
  whose `.submenu` is the actual App/File/Edit/… menu.
- **Key equivalents:** `keyEquivalent: "n"` + `keyEquivalentModifierMask: [.command]` ⇒ ⌘N.
  For ⇧⌘Z use `"z"` + `[.command, .shift]`. The lowercase letter + `.shift` modifier is the
  correct way (do **not** pass `"Z"`).
- **First-responder action routing:** standard items use `nil` target + a selector like
  `#selector(NSText.copy(_:))` / `#selector(UndoManager...)`. AppKit walks the responder chain;
  if the key view (our text view) implements the selector it's enabled, else greyed. This is why
  ⌘C/⌘V/⌘Z "just work" when our RenderKit/EditKit view implements the standard selectors.
  Our editor view (from PRP-02/03) MUST implement `cut:`, `copy:`, `paste:`, `selectAll:`,
  `undo:`, `redo:`. If a selector is missing the item is auto-disabled (that's fine for now).
- **Services menu:** create a submenu and assign it:
  `NSApp.servicesMenu = servicesSubmenu`. The system populates it.
- **Window menu:** `NSApp.windowsMenu = windowSubmenu` so AppKit auto-adds Minimize/Zoom and the
  list of open windows.
- **Help menu:** `NSApp.helpMenu = helpSubmenu` enables the search field at the top of Help.

### 4.5 Window lifecycle & restoration

- A document window is an `NSWindow` with style mask
  `[.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]` (fullSizeContentView
  optional; titled gives native chrome/title bar). The editor view (PRP-02) is the window's
  `contentView` (wrapped in an `NSScrollView` per RenderKit; AppShell just hosts it).
- Manage windows with `NSWindowController` subclasses, one per document. Keep them in a strong
  `Set<EditorWindowController>` on the app so they aren't deallocated; remove on close
  (`windowWillClose`).
- **Reopen-from-dock / no-window state:** implement
  `applicationShouldHandleReopen(_:hasVisibleWindows:) -> Bool`. If `!hasVisibleWindows`, open a new
  empty document (or restore) and return `true`.
- **`applicationShouldTerminateAfterLastWindowClosed(_:) -> Bool` must return `false`** — we are a
  menu-bar agent and keep running with no window (this is what enables the always-present icon and
  P10 idle).
- **Window restoration (`NSWindowRestoration`):**
  - Set `window.isRestorable = true` and
    `window.restorationClass = EditorWindowController.self` (the type, conforming to
    `NSWindowRestoration`).
  - Give each window a stable identifier:
    `window.identifier = NSUserInterfaceItemIdentifier("EditorWindow.<docID>")`.
  - Implement the static method
    `static func restoreWindow(withIdentifier:state:completionHandler:)` on the restoration class.
    Decode the document URL/scroll position you encoded in
    `window.encodeRestorableState(with:)` (override on the controller) and rebuild the window.
  - Call `window.setFrameAutosaveName("EditorWindow")` so frame (position/size) is remembered
    across launches via user defaults (the simplest "restore last position").
  - To enable restoration at all the process must be allowed to persist state — AppKit does this
    automatically for restorable windows; nothing extra needed beyond the above.
- **Graceful quit (never lose unsaved work, never hang):**
  - Implement `applicationShouldTerminate(_:) -> NSApplication.TerminateReply`.
  - Gather windows with unsaved changes (`window.isDocumentEdited == true`, which we set when the
    buffer is dirty). If none, return `.terminateNow`.
  - If some are dirty, return `.terminateLater` and present a review (use
    `NSDocumentController`-style review **or** our own sheet per window). When the user has decided
    every window, call `NSApp.reply(toApplicationShouldTerminate: true/false)`.
  - **Never hang:** all save work is `async` on FileKit's actor; the review sheets are non-blocking;
    if a save is in flight we await it with a bounded approach but never call a synchronous blocking
    save on the main thread. We also write a lightweight crash-safety autosave (see Step 8) so even
    a hard kill loses nothing.

### 4.6 Known gotchas

- **`.accessory` + no menu bar:** with no window key, the global menu bar is hidden. That's
  expected. The status item is still there. Activate + key-window to reveal the menu bar.
- **Status item disappears** if not retained — store it strongly.
- **Setting `statusItem.menu` disables the button action.** We avoid that by using `popUp`.
- **Drag onto status button:** the system status button does not forward drags by default; use the
  `StatusDropView` subview approach in Step 4. Test it manually.
- **`setFrameAutosaveName` must be set after the window has an identifier and before showing**, and
  must be unique per logical window or frames collide.
- **No idle timers.** Do not create any repeating `Timer`/`DispatchSourceTimer` that fires while
  idle, or P10 (~0% CPU) fails. FS watching (PRP-04) is event-driven (kqueue/FSEvents), not polled.

---

## 5. Files

Create under `Editor/Sources/AppShell/`:

| Path | Purpose |
|---|---|
| `Editor/Sources/AppShell/AppMain.swift` | `@main` entry; builds `NSApplication`, sets delegate. |
| `Editor/Sources/AppShell/AppDelegate.swift` | `NSApplicationDelegate`: launch, policy, lifecycle, terminate. |
| `Editor/Sources/AppShell/StatusItemController.swift` | Owns `NSStatusItem`, builds its menu, click handling. |
| `Editor/Sources/AppShell/StatusDropView.swift` | `NSView` + `NSDraggingDestination` overlay on the status button. |
| `Editor/Sources/AppShell/MainMenuBuilder.swift` | Builds App/File/Edit/Find/View/Window/Help `NSMenu`. |
| `Editor/Sources/AppShell/EditorWindowController.swift` | `NSWindowController` + `NSWindowRestoration` per document. |
| `Editor/Sources/AppShell/OpenCoordinator.swift` | Central "open a URL / new doc" routing used by drops, menus, reopen. |
| `Editor/Sources/AppShell/RecentFilesStore.swift` | Recent + favorites persistence (UserDefaults / NSDocumentController recents). |
| `Editor/Sources/AppShell/PaletteSeam.swift` | Protocol `PalettePresenting` + no-op default; PRP-09 implements it. |

Modify:

| Path | Change |
|---|---|
| `Editor/Package.swift` | Add `AppShell` library target depending on `RenderKit`, `EditKit`, `FileKit`. |
| `App/TextCoreApp.xcodeproj` | App target links `AppShell`; `Info.plist` adds `LSUIElement`/document types (Step 1). |

Tests under `Editor/Tests/AppShellTests/`:

| Path | Purpose |
|---|---|
| `Editor/Tests/AppShellTests/MainMenuBuilderTests.swift` | Menu shape + shortcuts. |
| `Editor/Tests/AppShellTests/OpenCoordinatorTests.swift` | URL routing, recents update. |
| `Editor/Tests/AppShellTests/StatusDropViewTests.swift` | Drag operation accepted for file URLs. |
| `Editor/Tests/AppShellTests/LifecycleTests.swift` | terminate reply with/without dirty windows. |
| `Editor/Bench/LaunchBench.swift` | P1 cold-launch timing; P10 idle RSS probe. |

---

## 6. Steps

### Step 1 — Target, entry point & `.accessory` policy

**Goal:** App launches as a menu-bar agent with no Dock icon and no auto-window.

**Do:**
1. In `Editor/Package.swift` add a `.library(name: "AppShell")` target with
   `dependencies: ["RenderKit", "EditKit", "FileKit"]` and a matching test target.
2. In `App/.../Info.plist` set `LSUIElement` = `YES` (belt-and-suspenders with `.accessory`; the
   programmatic call below is authoritative). Add `CFBundleDocumentTypes` declaring a generic
   `public.text` / `public.data` viewer/editor so Finder "Open With" and drops resolve to us.
3. Create `AppMain.swift` with the entry point that creates the delegate and runs the app.
4. Create `AppDelegate.swift`; in `applicationWillFinishLaunching` call
   `NSApp.setActivationPolicy(.accessory)`.
5. In `applicationDidFinishLaunching`: build the status item (Step 3), build the main menu (Step 5),
   restore windows if any (Step 7); do **not** unconditionally open a window.

**Code sketch:**
```swift
// AppMain.swift
import AppKit

@main
enum AppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

// AppDelegate.swift
final class AppDelegate: NSObject, NSApplicationDelegate {
    let openCoordinator = OpenCoordinator()
    private var statusController: StatusItemController!

    func applicationWillFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)   // icon-only, no Dock, no auto window
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = MainMenuBuilder.build(target: self)
        statusController = StatusItemController(open: openCoordinator)
        // window restoration runs automatically; nothing else opened here.
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}
```

**Acceptance check:** `swift build` succeeds. Launching the built app shows a menu-bar icon, **no**
Dock icon, **no** window. `Activity Monitor` shows the process running.

---

### Step 2 — OpenCoordinator (single open path)

**Goal:** One function everything calls to open a URL or make a new empty doc; updates recents.

**Do:**
1. `final class OpenCoordinator`: holds the set of `EditorWindowController` and a `RecentFilesStore`.
2. `func open(url: URL)`: if a window already shows that URL, bring it front; else build a window via
   `EditorWindowController.forFile(url:)`, show it, activate the app, record in recents.
3. `func newDocument()`: build `EditorWindowController.empty()`, show + activate.
4. `func bringToFrontAndActivate(_:)`: `NSApp.activate(ignoringOtherApps: true)`,
   `window.makeKeyAndOrderFront(nil)` — this is what reveals the menu bar under `.accessory`.
5. File opening itself delegates to **FileKit** (PRP-04) `OpenPipeline`; AppShell only owns the
   window + recents. Errors from FileKit are shown via an `NSAlert` (never crash on binary/huge).

**Code sketch:**
```swift
final class OpenCoordinator {
    private var controllers = Set<EditorWindowController>()
    let recents = RecentFilesStore()

    func open(url: URL) {
        if let existing = controllers.first(where: { $0.fileURL == url }) {
            present(existing); return
        }
        let wc = EditorWindowController.forFile(url: url)   // builds RenderKit view + FileKit open
        controllers.insert(wc)
        wc.onClose = { [weak self] in self?.controllers.remove(wc) }
        present(wc)
        recents.record(url)
        NSDocumentController.shared.noteNewRecentDocumentURL(url) // feeds File ▸ Open Recent
    }

    func newDocument() { let wc = EditorWindowController.empty(); controllers.insert(wc); present(wc) }

    private func present(_ wc: EditorWindowController) {
        NSApp.activate(ignoringOtherApps: true)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
    }
    var hasWindows: Bool { !controllers.isEmpty }
}
```

**Acceptance check:** Unit test `OpenCoordinatorTests`: opening the same URL twice yields one
controller; opening records the URL in recents and in `NSDocumentController.shared.recentDocumentURLs`.

---

### Step 3 — StatusItemController (the always-present icon + menu)

**Goal:** A retained `NSStatusItem` with a template icon and a click-to-show menu that works with no
window open.

**Do:**
1. `final class StatusItemController`: store `let statusItem = NSStatusBar.system.statusItem(withLength: .variableLength)` (strong).
2. Configure `statusItem.button`: template `systemSymbolName` image; set `target`/`action` to
   `statusButtonClicked`; `sendAction(on: [.leftMouseUp])`.
3. `statusButtonClicked`: build the menu (Step below) and `menu.popUp(positioning:at:in: button)`.
4. Build menu items: **New** (calls `open.newDocument()`), **Open…** (runs `NSOpenPanel`),
   **Open Command Palette** (calls the `PaletteSeam` — no-op until PRP-09), a separator, a
   **Recent Files** submenu and a **Favorites** submenu from `RecentFilesStore`, a separator,
   **Quit**.
5. Add the `StatusDropView` overlay (Step 4) and `registerForDraggedTypes`.

**Code sketch:**
```swift
final class StatusItemController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: .variableLength)
    private let open: OpenCoordinator
    private let dropView = StatusDropView()

    init(open: OpenCoordinator) {
        self.open = open; super.init()
        let b = statusItem.button!
        b.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: "TextCore")
        b.image?.isTemplate = true
        b.target = self; b.action = #selector(clicked); b.sendAction(on: [.leftMouseUp])
        dropView.frame = b.bounds; dropView.autoresizingMask = [.width, .height]
        dropView.onDropURLs = { [weak open] urls in urls.forEach { open?.open(url: $0) } }
        b.addSubview(dropView)
        b.registerForDraggedTypes([.fileURL])
    }

    @objc private func clicked() {
        let menu = buildMenu()
        let b = statusItem.button!
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(item("New", #selector(menuNew)))
        m.addItem(item("Open…", #selector(menuOpen)))
        m.addItem(item("Open Command Palette", #selector(menuPalette)))
        m.addItem(.separator())
        m.addItem(recentsSubmenuItem())     // from RecentFilesStore
        m.addItem(favoritesSubmenuItem())
        m.addItem(.separator())
        m.addItem(item("Quit TextCore", #selector(NSApplication.terminate(_:)), target: NSApp))
        return m
    }
    // item(...) helper sets target=self by default; menuNew/menuOpen/menuPalette call `open`.
}
```

**Acceptance check:** With no window open, clicking the icon shows the menu; **New** opens an empty
window; **Open…** opens a chosen file; Recent/Favorites list populated entries. Verified manually
(menu interaction is not unit-testable headlessly).

---

### Step 4 — StatusDropView (drag-and-drop onto the icon)

**Goal:** Dropping a file on the status icon opens it immediately; clicks still reach the button.

**Do:**
1. `final class StatusDropView: NSView, NSDraggingDestination` with `var onDropURLs: ([URL]) -> Void`.
2. In `init`/`viewDidMoveToWindow` call `registerForDraggedTypes([.fileURL])`.
3. Override `hitTest(_:)` to return `nil` for normal mouse events so the click falls through to the
   status button, while drag sessions still route to this view (AppKit consults registered drag
   types on the view hierarchy independently of `hitTest` for drag tracking).
4. Implement the three dragging methods:
   - `draggingEntered`: return `.copy` iff pasteboard has a `.fileURL`; highlight the button.
   - `performDragOperation`: read `[URL]`, call `onDropURLs`, return true.
   - `draggingEnded`/`draggingExited`: unhighlight.
5. A helper `hasFileURLs(_:) -> Bool` checks
   `sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil)`.

**Code sketch:**
```swift
final class StatusDropView: NSView {
    var onDropURLs: ([URL]) -> Void = { _ in }
    override func viewDidMoveToWindow() { registerForDraggedTypes([.fileURL]) }
    override func hitTest(_ p: NSPoint) -> NSView? { nil } // let clicks pass to the status button

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        hasFileURLs(s) ? .copy : []
    }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let urls = s.draggingPasteboard
            .readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty else { return false }
        onDropURLs(urls); return true
    }
    private func hasFileURLs(_ s: NSDraggingInfo) -> Bool {
        s.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil)
    }
}
```

**Acceptance check:** `StatusDropViewTests` builds a fake `NSDraggingInfo` (or asserts
`hasFileURLs` logic via a stub pasteboard) and confirms `.copy` for file URLs, `[]` otherwise.
Manual: drag a `.txt` from Finder onto the icon — a window opens with that file.

---

### Step 5 — MainMenuBuilder (native menu bar)

**Goal:** A curated, native-feeling App/File/Edit/Find/View/Window/Help menu bar with standard
shortcuts and the Services menu.

**Do:**
1. `enum MainMenuBuilder { static func build(target: AppDelegate) -> NSMenu }`.
2. **App menu** (first item, title is the app name automatically): About, separator,
   **Services** submenu (assign `NSApp.servicesMenu`), separator, Hide / Hide Others / Show All
   (`hide:` / `hideOtherApplications:` / `unhideAllApplications:`), separator,
   **Quit TextCore** ⌘Q (`terminate:`).
3. **File:** New ⌘N, Open… ⌘O, **Open Recent** submenu (AppKit auto-fills if you add a
   `clearRecentDocuments:`-bearing submenu and use `noteNewRecentDocumentURL`), separator,
   Close ⌘W (`performClose:`), Save ⌘S (`saveDocument:` → routed to window's controller),
   Save As… ⇧⌘S, separator, Revert / "Reload from disk".
4. **Edit:** Undo ⌘Z (`undo:`), Redo ⇧⌘Z (`redo:`), separator, Cut ⌘X, Copy ⌘C, Paste ⌘V,
   Delete, Select All ⌘A — all `nil`-target standard selectors (responder chain).
5. **Find:** Find… ⌘F, Find Next ⌘G, Find Previous ⇧⌘G, **Use Selection for Find** ⌘E,
   Replace… ⌥⌘F — routed to SearchKit-backed first responder actions (seam: selectors
   `performFindPanelAction:` or custom `showFind:`).
6. **View:** Toggle Line Numbers, Toggle Invisibles, Toggle Soft Wrap (custom selectors on editor
   view; empty/placeholder acceptable per PRP-00/§6), separator, Enter Full Screen
   (`toggleFullScreen:`).
7. **Window:** assign as `NSApp.windowsMenu` with Minimize ⌘M (`performMiniaturize:`), Zoom,
   separator, Bring All to Front — AppKit auto-manages the open-window list.
8. **Help:** assign `NSApp.helpMenu`; a single "TextCore Help" item is fine (placeholder ok).
9. A small helper `mi(_ title:_ sel:_ key: String = "", _ mods: NSEvent.ModifierFlags = .command)`
   building items with `nil` target (responder chain) unless a target is given.

**Code sketch:**
```swift
enum MainMenuBuilder {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        main.addItem(appMenu())
        main.addItem(fileMenu(target))
        main.addItem(editMenu())
        main.addItem(findMenu())
        main.addItem(viewMenu())
        main.addItem(windowMenu())
        main.addItem(helpMenu())
        return main
    }
    private static func editMenu() -> NSMenuItem {
        let m = NSMenu(title: "Edit")
        m.addItem(mi("Undo", #selector(UndoManager.undo), "z"))
        m.addItem(mi("Redo", #selector(UndoManager.redo), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(mi("Cut", #selector(NSText.cut(_:)), "x"))
        m.addItem(mi("Copy", #selector(NSText.copy(_:)), "c"))
        m.addItem(mi("Paste", #selector(NSText.paste(_:)), "v"))
        m.addItem(mi("Select All", #selector(NSResponder.selectAll(_:)), "a"))
        return wrap("Edit", m)
    }
    private static func appMenu() -> NSMenuItem {
        let m = NSMenu()
        m.addItem(mi("About TextCore", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", []))
        m.addItem(.separator())
        let services = NSMenu(title: "Services"); NSApp.servicesMenu = services
        let sItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: ""); sItem.submenu = services
        m.addItem(sItem); m.addItem(.separator())
        m.addItem(mi("Hide TextCore", #selector(NSApplication.hide(_:)), "h"))
        m.addItem(.separator())
        m.addItem(mi("Quit TextCore", #selector(NSApplication.terminate(_:)), "q"))
        return wrap("TextCore", m)
    }
    // mi(), wrap(name,menu) helpers; wrap makes the top-level NSMenuItem carrying the submenu.
}
```

**Acceptance check:** `MainMenuBuilderTests` asserts: top-level titles are exactly
`[App, File, Edit, Find, View, Window, Help]`; ⌘N/⌘O/⌘S/⌘Z/⇧⌘Z/⌘F items exist with correct
`keyEquivalent` + `keyEquivalentModifierMask`; `NSApp.servicesMenu`, `NSApp.windowsMenu`,
`NSApp.helpMenu` are non-nil after build. Manual: menu bar appears native when a window is key.

---

### Step 6 — EditorWindowController (window + native chrome)

**Goal:** A native document window hosting the RenderKit editor view, with real title bar and
light/dark following the system automatically.

**Do:**
1. `final class EditorWindowController: NSWindowController`. Factory methods `forFile(url:)` and
   `empty()` build the `NSWindow` with mask
   `[.titled, .closable, .miniaturizable, .resizable]` and set the RenderKit scroll view as
   `contentViewController`/`contentView`.
2. Do **not** set any `appearance` — leaving it `nil` means the window follows the system
   light/dark automatically (requirement: "automatic light/dark").
3. Set `window.title` to the file name (or "Untitled"); set
   `window.representedURL = url` so the proxy icon + title path work natively.
4. Track dirtiness: when the buffer changes (EditKit/PRP-03 publishes a dirty flag) set
   `window.isDocumentEdited = true`; on save set it `false`. This drives the close-dot and the
   terminate review.
5. Implement `windowWillClose` → call `onClose` so OpenCoordinator drops the reference; if dirty,
   prompt save first (sheet) and cancel close if the user cancels.
6. Wire `saveDocument:`/`performClose:` selectors to controller methods so File-menu items route
   here via the responder chain (the controller is in the chain as the window's delegate/next
   responder).

**Code sketch:**
```swift
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    var fileURL: URL?
    var onClose: () -> Void = {}

    static func empty() -> EditorWindowController { make(url: nil) }
    static func forFile(url: URL) -> EditorWindowController { make(url: url) }

    private static func make(url: URL?) -> EditorWindowController {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = url?.lastPathComponent ?? "Untitled"
        w.representedURL = url
        w.isRestorable = true
        w.restorationClass = EditorWindowController.self
        w.identifier = NSUserInterfaceItemIdentifier("EditorWindow")
        w.setFrameAutosaveName("EditorWindow")        // remembers last position/size
        w.contentView = RenderViewport.scrollView(forBufferOf: url)  // PRP-02 host
        let wc = EditorWindowController(window: w)
        w.delegate = wc; wc.fileURL = url
        return wc
    }

    func windowWillClose(_ n: Notification) { onClose() }
}
```

**Acceptance check:** Opening a file shows a titled window with the file name + proxy icon; toggling
macOS appearance flips the window light/dark with no code; resizing then quitting and relaunching
(after restoration, Step 7) restores the same frame.

---

### Step 7 — Reopen-from-dock & NSWindowRestoration

**Goal:** Last window/position restored on relaunch; clicking the (re-activated) app with no window
opens one.

**Do:**
1. Conform `EditorWindowController` to `NSWindowRestoration` and implement
   `static func restoreWindow(withIdentifier:state:completionHandler:)`.
2. Override `window.encodeRestorableState(with:)` on the controller to encode `fileURL` (as bookmark
   data, so it survives moves) and the scroll offset.
3. In `restoreWindow`, decode the bookmark → URL, rebuild via `forFile(url:)`, register it with the
   shared `OpenCoordinator`, call `completionHandler(window, nil)`.
4. Implement `applicationShouldHandleReopen(_:hasVisibleWindows:)`: if no visible windows, call
   `openCoordinator.newDocument()` (or reopen most-recent) and return `true`.
5. Because we are `.accessory`, also handle activation: when restoration recreates windows the menu
   bar will appear once one becomes key.

**Code sketch:**
```swift
extension EditorWindowController: NSWindowRestoration {
    static func restoreWindow(withIdentifier id: NSUserInterfaceItemIdentifier,
                              state: NSCoder,
                              completionHandler done: @escaping (NSWindow?, Error?) -> Void) {
        guard let bm = state.decodeObject(forKey: "urlBookmark") as? Data,
              var stale = Optional(false),
              let url = try? URL(resolvingBookmarkData: bm, bookmarkDataIsStale: &stale) else {
            done(nil, nil); return
        }
        let wc = EditorWindowController.forFile(url: url)
        AppDelegate.shared.openCoordinator.adopt(wc)   // track it
        done(wc.window, nil)
    }
    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        if let bm = try? fileURL?.bookmarkData() { coder.encode(bm, forKey: "urlBookmark") }
    }
}

// AppDelegate
func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool {
    if !v { openCoordinator.newDocument() }
    return true
}
```

**Acceptance check:** Open a file, move/resize the window, quit, relaunch → the same file reopens at
the same frame. With no window open, re-activating the app (e.g. via the status icon "New" or dock
reopen) creates a window. Frame persistence verified by reading the `NSWindow Frame EditorWindow`
default key.

---

### Step 8 — Graceful quit (never lose work, never hang) + crash-safe autosave

**Goal:** Quit reviews unsaved windows non-blockingly; a hard kill still loses nothing.

**Do:**
1. Implement `applicationShouldTerminate(_:) -> NSApplication.TerminateReply`.
2. Collect `dirty = controllers where window.isDocumentEdited`. If empty → `.terminateNow`.
3. Else return `.terminateLater`; start an async review: for each dirty window present a
   save/don't-save/cancel sheet (or one consolidated review). All saves go through FileKit's async
   atomic save (PRP-04) — **no synchronous disk I/O on the main thread**, so no hang.
4. When every window is resolved, call
   `NSApp.reply(toApplicationShouldTerminate: didNotCancel)` on the main actor.
5. **Crash safety:** on every edit (debounced, event-driven — *not* a polling timer) FileKit writes
   a small autosave/journal next to the doc (or in app support). On launch, AppDelegate checks for
   orphaned autosaves and offers recovery. This guarantees "never loses unsaved work" even on a
   hard kill, complementing the review sheet.
6. Guard against hang: wrap the review in a structured `Task`; the terminate reply is always sent
   exactly once even if a save fails (failure → keep app alive, show error; user re-tries).

**Code sketch:**
```swift
func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
    let dirty = openCoordinator.dirtyControllers
    if dirty.isEmpty { return .terminateNow }
    Task { @MainActor in
        var keepRunning = false
        for wc in dirty {
            switch await wc.presentSaveReview() {   // .saved / .discarded / .cancelled
            case .cancelled: keepRunning = true
            case .saved:     try? await wc.save()   // FileKit async atomic save
            case .discarded: break
            }
            if keepRunning { break }
        }
        NSApp.reply(toApplicationShouldTerminate: !keepRunning)
    }
    return .terminateLater
}
```

**Acceptance check:** `LifecycleTests`: with zero dirty controllers,
`applicationShouldTerminate` returns `.terminateNow`; with a dirty controller it returns
`.terminateLater` and a stubbed review that "saves" leads to a single
`reply(toApplicationShouldTerminate: true)`. Manual: edit a doc, ⌘Q → save sheet; choosing Cancel
keeps the app alive; nothing ever hangs; `kill -9` then relaunch offers recovery of the edit.

---

### Step 9 — PaletteSeam (handoff to PRP-09) & footprint discipline

**Goal:** Expose the palette entry point without implementing it, and ensure nothing polls at idle.

**Do:**
1. `PaletteSeam.swift`: `protocol PalettePresenting { func summon() }` and a default
   `NoOpPalette` that does nothing (logs once). `OpenCoordinator`/`StatusItemController` call
   `palette.summon()` for "Open Command Palette". PRP-09 replaces `NoOpPalette` with the real panel.
2. Audit the module: **no** repeating `Timer`, `RunLoop` work, or polling at idle. FS watch
   (PRP-04) must be kqueue/FSEvents-based and dormant when no file changes.
3. Ensure the status item and its menu are built lazily on click (menu rebuilt per click) so nothing
   is recomputed while idle.

**Code sketch:**
```swift
public protocol PalettePresenting: AnyObject { func summon() }
final class NoOpPalette: PalettePresenting { func summon() { /* PRP-09 fills this in */ } }
```

**Acceptance check:** "Open Command Palette" menu item exists and invokes `palette.summon()` (no-op
now). Idle probe in `LaunchBench` (Step §7) shows ~0% CPU over a 10 s window with no window open.

---

## 7. Tests

| File | Cases |
|---|---|
| `Editor/Tests/AppShellTests/MainMenuBuilderTests.swift` | Top-level titles == `[App,File,Edit,Find,View,Window,Help]`; ⌘N/O/S, ⌘Z, ⇧⌘Z, ⌘F items present with correct `keyEquivalent`+modifiers; `NSApp.servicesMenu/windowsMenu/helpMenu` non-nil. |
| `Editor/Tests/AppShellTests/OpenCoordinatorTests.swift` | Open same URL twice → 1 controller; open records into recents + `NSDocumentController.recentDocumentURLs`; `newDocument()` adds a controller. |
| `Editor/Tests/AppShellTests/StatusDropViewTests.swift` | `hasFileURLs` true for file-URL pasteboard, false otherwise; `draggingEntered` returns `.copy` only for file URLs; `performDragOperation` calls `onDropURLs` with decoded URLs. |
| `Editor/Tests/AppShellTests/LifecycleTests.swift` | `applicationShouldTerminate` → `.terminateNow` with no dirty; `.terminateLater` with dirty; reply sent exactly once via stubbed review; `applicationShouldTerminateAfterLastWindowClosed` == `false`; `applicationShouldHandleReopen(_, hasVisibleWindows:false)` opens a window and returns true. |
| `Editor/Bench/LaunchBench.swift` | **P1**: spawn the built app, measure from `exec` to "status item present + empty window painted" → assert `< 300 ms`. **P10**: launch icon-only, idle 10 s, sample RSS (`task_info`/`ps -o rss`) → assert `< 30 MB` and CPU `~0%`. |

Headless note: menu *presentation* and real drag sessions aren't unit-testable; those are covered
by §9 manual verification. Logic (menu shape, drag decision, terminate reply, routing) is unit-tested.

---

## 8. Definition of done

- [ ] `AppShell` target builds; app links it and launches.
- [ ] App runs `.accessory`: menu-bar icon present, **no Dock icon**, **no auto window** at launch.
- [ ] `NSStatusItem` is retained and always visible while the app runs (even with zero windows).
- [ ] Clicking the icon shows a menu with New, Open…, Open Command Palette (seam), Recent Files,
      Favorites, Quit — and these work with no window open.
- [ ] Dropping a file on the icon opens it immediately.
- [ ] Native menu bar present (App/File/Edit/Find/View/Window/Help); standard shortcuts wired;
      Services, Window, Help menus assigned to `NSApp`.
- [ ] Document windows have real native chrome, proxy icon, and follow system light/dark
      automatically; full-screen works.
- [ ] `applicationShouldTerminateAfterLastWindowClosed` returns `false` (stays as menu-bar agent).
- [ ] Reopen-from-dock opens a window; `NSWindowRestoration` restores last document + frame.
- [ ] Graceful quit reviews unsaved windows non-blockingly, never loses work, never hangs; crash-safe
      autosave/recovery in place.
- [ ] `PalettePresenting` seam exposed (no-op) for PRP-09; no idle timers/polling in the module.
- [ ] **P1** asserted (< 300 ms cold launch). **P10** asserted (< 30 MB, ~0% CPU idle).
- [ ] All §7 unit tests pass.

---

## 9. Manual verification

Run from `Editor/` unless noted.

1. **Build & run:**
   ```sh
   swift build
   xcodebuild -project App/TextCoreApp.xcodeproj -scheme TextCore -configuration Debug build
   open App/build/Debug/TextCore.app   # adjust to your DerivedData path
   ```
   *Proves:* menu-bar icon appears; **no** Dock icon; **no** window.

2. **Icon menu without a window:** click the menu-bar icon → menu appears → **New** opens an empty
   window; **Open…** opens a chosen file; Recent/Favorites populated.

3. **Drag-and-drop:** drag a `.txt` from Finder onto the menu-bar icon → a window opens showing it.

4. **Native menu bar:** with a window key, verify App/File/Edit/Find/View/Window/Help; press
   ⌘N (new), ⌘O (open), ⌘S (save), ⌘Z/⇧⌘Z (undo/redo), ⌘F (find), ⌘W (close), ⌘Q (quit) — all
   behave natively. Check `Services` populates and `Help` shows the search field.

5. **Light/dark:** System Settings ▸ Appearance toggle → open window flips automatically.

6. **Restoration:** open a file, move/resize, ⌘Q, relaunch → same file reopens at same frame.
   Confirm: `defaults read <bundle-id> "NSWindow Frame EditorWindow"` prints a saved frame.

7. **Reopen-from-dock:** with no window, re-activate the app (status "New" or dock) → window opens.

8. **Graceful quit:** edit a doc, ⌘Q → save sheet; Cancel keeps app running; Save then quit loses
   nothing. `kill -9` mid-edit, relaunch → recovery offered. Confirm the app never beachballs.

9. **P1 (cold launch < 300 ms):**
   ```sh
   swift run -c release LaunchBench --p1
   ```
   *Proves:* prints `cold-launch: NNN ms` and asserts `< 300`.

10. **P10 (idle footprint):** launch icon-only, then:
    ```sh
    swift run -c release LaunchBench --p10        # samples RSS + CPU over 10s
    # or manually:
    ps -o rss=,%cpu= -p "$(pgrep -x TextCore)"
    ```
    *Proves:* resident `< 30 MB` (RSS < ~30720 KB) and CPU `~0%` at idle.
