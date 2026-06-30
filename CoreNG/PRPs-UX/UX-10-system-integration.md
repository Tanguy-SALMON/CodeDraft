# UX-10 — System Integration & Appearance (the native-citizen layer)

| Field | Value |
|---|---|
| **ID** | UX-10 |
| **Surface** | The connective tissue that makes the app feel first-party: the full **native menu bar** (App / File / Edit / Find / View / Window / Help), **automatic light/dark**, **full-screen**, the **Services** menu, **standard drag-and-drop**, and the whole **window lifecycle** (launch, reopen-from-dock, restore-last-window/position, multi-window, graceful quit). Not a single screen — a system-behavior map. |
| **Appears when** | Always, from launch to quit. The menu bar exists for the process lifetime (revealed when a window is key, under `.accessory`); appearance, full-screen, Services, drag-drop, and restoration are live whenever the app is running. |
| **Binds to APIs** | `AppShell` (`../PRPs/PRP-08-macos-shell.md`): `MainMenuBuilder`, `AppDelegate` (lifecycle/terminate/reopen), `EditorWindowController` (+ `NSWindowRestoration`), `OpenCoordinator`, `StatusItemController`/`StatusDropView` (drag-drop), `RecentFilesStore`, `PaletteSeam` (→ `../PRPs/PRP-09-spotlight-palette.md`). Menu actions route by the responder chain into `EditKit` (`../PRPs/PRP-03`), `FileKit` (`../PRPs/PRP-04`), `SearchKit` (`../PRPs/PRP-06`), `RenderKit` (`../PRPs/PRP-02`/`07`). Item enablement honors `ProfileKit` capabilities (`../PRPs/PRP-10`). |
| **Status** | Draft |

---

## 2. The feature

Everything else in this folder is a *place* — a window, a bar, a palette. **This surface is the
feeling that the app belongs on the Mac.** It is the menu bar a Mac user reads without thinking,
the ⌘-shortcuts that do exactly what they always do, the window that flips to dark with the system,
the full-screen that hides the chrome cleanly, the file you can drag from Finder straight onto the
text, the Services that other apps' "Open in…" reaches into — and the lifecycle that means the app
launches instantly, reopens where you left it, and never, ever eats your unsaved work on quit.

What the user is trying to do here is *nothing in particular* — and that is the point. They are not
"using the system-integration feature." They are pressing ⌘S and trusting it saves; pressing ⌘W and
trusting it closes only this window; toggling system appearance and expecting the editor to follow;
quitting with confidence. The job is to **never make them think about the app as an app** — to be so
conventional that the connective tissue is invisible.

**Apple-principles intent.** *Deference:* we invent no menu, no shortcut, no appearance toggle —
every one of these is the system's, used as-is, so our app is indistinguishable from a first-party
one. *Clarity:* the menu bar is curated to only what this editor does, so it reads as honest, not
padded with dead commands. *Depth:* full-screen, light/dark, and window layering are the system's
own; we sit inside them rather than reimplementing them.

---

## 3. Design — Think Apple

**Be a first-party citizen.** The single overriding rule: *if macOS already provides the behavior,
we use macOS's version of it, unmodified.* The menu bar is a real `NSMenu` set as `NSApp.mainMenu`;
Services is `NSApp.servicesMenu`; the Window menu is `NSApp.windowsMenu` (so the OS auto-manages
Minimize/Zoom and the live window list); Help is `NSApp.helpMenu` (so the OS adds the Help search
field). Full-screen is `toggleFullScreen:`. Light/dark is *nothing* — we set no `appearance`, so the
window follows the system. A user must never be able to tell our menu bar, our window controls, or
our appearance handling from Apple's own.

**Standard shortcuts are sacred.** ⌘N, ⌘O, ⌘S, ⇧⌘S, ⌘W, ⌘Z, ⇧⌘Z, ⌘X/C/V, ⌘A, ⌘F, ⌘G, ⇧⌘G, ⌘E, ⌘M,
⌘Q, ⌘, — each does *exactly* what a Mac user expects, with the exact glyphs the OS shows, routed
through the responder chain so they light up only when meaningful. We do **not** repurpose a standard
chord for a non-standard action, and we do **not** invent a chord where a standard one exists. Where
we have nothing for a conventional slot, we omit it rather than fake it (restraint over padding).

**Light/dark is automatic and instant.** No theme switch in chrome, no app-side appearance code.
Chrome uses semantic system colors and system materials (UX-00 §2), so it re-tints the moment the
system appearance changes — across *every* open window and the menu, in the same frame, with no
flicker. The only place literal colors live is the editor **Theme** (syntax/background/caret), which
also switches live with light/dark (owned by RenderKit/HighlightKit, surfaced in UX-09). Honor
Increase Contrast and Reduce Transparency the same way — they are system signals, not our settings.

**Restraint in the menus.** The bar carries *only* commands this editor actually performs. Empty
sections that are genuinely reserved for later (e.g. View toggles, a single Help item) are present as
honest placeholders so the *shape* reads native — but we never list a command we can't perform.
Capability-absent items (a palette with no implementation yet; a View toggle for a feature the
current engine tier disables) are **greyed, never hidden mid-bar and never present-but-broken**
(UX-00 §5, ProfileKit).

**What we deliberately DON'T add:**
- No custom title bar, no custom traffic-light buttons, no custom appearance picker for chrome.
- No non-standard global shortcuts; no remapping of system chords; no menu command without a real action.
- No tab bar of our own (native window tabbing comes free from the system if enabled; we don't reinvent it).
- No "minimize to tray," no custom full-screen, no custom window animations — all system.
- No modal nag on quit when nothing is dirty; no blocking save on the main thread (no beachball).

---

## 4. Layout

### Wireframe — the full native menu bar (a window is key)

```
┌──────────────────────────────────────────────────────────────────────────────────────────────┐
│  TextCore   File   Edit   Find   View   Window   Help                      [light/dark: auto]  │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
   │         │       │       │       │      │        │
   ▼         ▼       ▼       ▼       ▼      ▼        ▼
 ┌──────────────────┐  ┌──────────────────────┐  ┌──────────────────────┐
 │ About TextCore   │  │ File                 │  │ Edit                 │
 │ ──────────────── │  │ New Document    ⌘N   │  │ Undo            ⌘Z   │
 │ Settings…   ⌘,   │  │ Open…           ⌘O   │  │ Redo           ⇧⌘Z   │
 │ ──────────────── │  │ Open Recent      ▸   │  │ ──────────────────   │
 │ Services      ▸  │  │ ──────────────────   │  │ Cut             ⌘X   │
 │ ──────────────── │  │ Close           ⌘W   │  │ Copy            ⌘C   │
 │ Hide TextCore ⌘H │  │ Save            ⌘S   │  │ Paste           ⌘V   │
 │ Hide Others ⌥⌘H  │  │ Save As…       ⇧⌘S   │  │ Delete               │
 │ Show All         │  │ Revert to Saved      │  │ ──────────────────   │
 │ ──────────────── │  │                      │  │ Select All      ⌘A   │
 │ Quit TextCore ⌘Q │  └──────────────────────┘  └──────────────────────┘
 └──────────────────┘

 ┌──────────────────────────┐  ┌──────────────────────────┐
 │ Find                     │  │ View                     │
 │ Find…             ⌘F     │  │ Show Line Numbers    ✓   │  ← toggle (state-bearing)
 │ Find Next         ⌘G     │  │ Show Invisibles          │  ← toggle
 │ Find Previous    ⇧⌘G     │  │ Soft Wrap            ✓   │  ← toggle
 │ Use Selection for Find ⌘E│  │ ──────────────────────   │
 │ ──────────────────────   │  │ (reserved: appearance/   │  ← empty-but-reserved
 │ Replace…         ⌥⌘F     │  │  zoom — placeholder)     │
 └──────────────────────────┘  │ ──────────────────────   │
                               │ Enter Full Screen  ⌃⌘F   │  ← system toggle
 ┌──────────────────────────┐  └──────────────────────────┘
 │ Window  (NSApp.windowsMenu)│  ┌──────────────────────────┐
 │ Minimize          ⌘M     │  │ Help    (NSApp.helpMenu) │
 │ Zoom                     │  │ [ Search          🔍 ]   │  ← OS-provided search field
 │ ──────────────────────   │  │ TextCore Help            │  ← single item (placeholder ok)
 │ Bring All to Front       │  └──────────────────────────┘
 │ ──────────────────────   │
 │ ✓ <Untitled>             │  ← OS auto-fills the open-window list (multi-window)
 │   server.log             │
 └──────────────────────────┘

 Drag-and-drop targets:
   • onto the menu-bar status icon  → opens the file (UX-01 / StatusDropView)
   • from Finder onto an open window's text area → opens / inserts (RenderKit drop, std .fileURL)
```

> Note the **empty-but-reserved** sections: the View menu reserves a slot for future
> appearance/zoom commands as an honest placeholder; Help carries one item plus the OS search field.
> These keep the *shape* native without listing commands we cannot perform.

### Block-by-block walkthrough

- **Menu-bar strip (top-left).** The seven top-level titles, in the canonical macOS order:
  **TextCore (App) · File · Edit · Find · View · Window · Help**. Visible only when a window is key
  (we are `.accessory`); revealed by the OS the instant `OpenCoordinator` activates + key-fronts a
  window. The whole strip re-tints automatically with light/dark.

- **App menu (TextCore).** About TextCore → *Settings… ⌘,* → **Services ▸** (OS-populated) → Hide /
  Hide Others / Show All → *Quit TextCore ⌘Q*. Standard placement of Settings (just below About) and
  Quit (always last) so muscle memory matches every Mac app.

- **File menu.** *New Document ⌘N* · *Open… ⌘O* · **Open Recent ▸** (OS-managed, fed by recents) ·
  *Close ⌘W* · *Save ⌘S* · *Save As… ⇧⌘S* · *Revert to Saved* (reload from disk). Only file verbs we
  actually do; no Print/Export the core doesn't support.

- **Edit menu.** *Undo ⌘Z* · *Redo ⇧⌘Z* · *Cut ⌘X* · *Copy ⌘C* · *Paste ⌘V* · *Delete* · *Select All
  ⌘A*. All standard responder-chain selectors — they enable/disable themselves against the key view.

- **Find menu.** *Find… ⌘F* · *Find Next ⌘G* · *Find Previous ⇧⌘G* · *Use Selection for Find ⌘E* ·
  *Replace… ⌥⌘F*. Routes to the Find & Replace bar (UX-05) and SearchKit.

- **View menu.** State-bearing **toggles** (checkmark when on): *Show Line Numbers*, *Show
  Invisibles*, *Soft Wrap* (RenderKit/PRP-07); an **empty-but-reserved** placeholder block; then
  *Enter Full Screen ⌃⌘F* (system). Toggles grey out when the engine tier disables the feature.

- **Window menu.** Assigned as `NSApp.windowsMenu`: *Minimize ⌘M* · *Zoom* · *Bring All to Front*,
  then the **OS-managed live list of open windows** with a checkmark on the key one (multi-window).

- **Help menu.** Assigned as `NSApp.helpMenu`: the **OS-provided search field** at top plus a single
  *TextCore Help* item (placeholder acceptable).

- **Drag-and-drop targets (not a menu).** The menu-bar status icon (UX-01) and each open window's
  text area accept standard `.fileURL` drags from Finder — the same system drag-and-drop everywhere.

---

## 5. Blocks — behavior & API binding

| Block / behavior | States / interactions | API it calls (module · function intent) |
|---|---|---|
| **Menu bar construction** | Built once at launch; revealed when a window is key; re-tints with light/dark. Top-level order fixed `[App,File,Edit,Find,View,Window,Help]`. | `AppShell · MainMenuBuilder.build(...)` → `NSApp.mainMenu`; `NSApp.servicesMenu/windowsMenu/helpMenu` assigned so the OS manages those. |
| **App ▸ About** | Standard About panel. | AppKit `orderFrontStandardAboutPanel(_:)` (no app code). |
| **App ▸ Settings… ⌘,** | Opens Preferences. | `AppShell` routes to Preferences controller (UX-09). |
| **App ▸ Services ▸** | OS-populated; acts on current selection. Greyed when no usable selection. | `NSApp.servicesMenu` (OS owns population); selection comes from the key text view (RenderKit/EditKit). |
| **App ▸ Hide / Hide Others / Show All** | Standard app hiding. | AppKit `hide:` / `hideOtherApplications:` / `unhideAllApplications:`. |
| **App ▸ Quit ⌘Q** | Graceful quit; reviews dirty windows; never hangs, never loses work. | `AppShell · AppDelegate.applicationShouldTerminate(_:)` → async review + `FileKit` atomic save. |
| **File ▸ New ⌘N** | New empty window, app activated front. | `AppShell · OpenCoordinator.newDocument()` → `EditorWindowController.empty()`. |
| **File ▸ Open… ⌘O** | `NSOpenPanel`; chosen file(s) open; cancel no-op. | `AppShell` → `NSOpenPanel` → `OpenCoordinator.open(url:)`; recents updated. |
| **File ▸ Open Recent ▸** | OS-managed recents; entry opens (or fronts existing); Clear Menu empties. | `RecentFilesStore` ↔ `NSDocumentController` (noteNewRecentDocumentURL / clearRecentDocuments); entry → `OpenCoordinator.open(url:)`. |
| **File ▸ Close ⌘W** | Closes *this* window only; prompts if dirty. | `performClose:` → `EditorWindowController.windowShouldClose` (sheet if dirty) → `onClose` drops the controller. |
| **File ▸ Save ⌘S / Save As… ⇧⌘S** | Atomic save; preserves encoding + line endings; read-only blocked with a sheet. | `saveDocument:`/`saveDocumentAs:` routed to `EditorWindowController` → `FileKit` atomic async save (PRP-04). |
| **File ▸ Revert to Saved** | Reloads from disk, discarding edits after confirm. | Routed to controller → `FileKit` reopen pipeline. |
| **Edit ▸ Undo/Redo/Cut/Copy/Paste/Delete/Select All** | Enable per key-view capability; one logical action per undo step. | Responder-chain selectors → `EditKit` (PRP-03) `undo:`/`redo:`, `NSText.cut/copy/paste`, `NSResponder.selectAll`. |
| **Find ▸ Find… ⌘F / Next ⌘G / Prev ⇧⌘G / Use Selection ⌘E / Replace… ⌥⌘F** | Open/drive the Find bar; streaming match feedback; replace-all = one undo step. | Routed (e.g. `performFindPanelAction:` / custom `showFind:`) → Find bar (UX-05) → `SearchKit` (PRP-06). |
| **View ▸ Show Line Numbers / Invisibles / Soft Wrap** | State-bearing toggles (checkmark reflects current); grey when tier disables. | Custom selectors on the editor view → `RenderKit`/PRP-07; checkmark via `validateMenuItem`; capability from `ProfileKit` (PRP-10). |
| **View ▸ Enter/Exit Full Screen ⌃⌘F** | Toggles native full-screen; chrome auto-hides; title flips Enter↔Exit. | `toggleFullScreen:` on the window (system); no app code beyond the menu item. |
| **Window menu** | Minimize/Zoom/Bring-All-to-Front; OS auto-lists open windows, checks key one. | `NSApp.windowsMenu`; `performMiniaturize:` / `zoom:` (system manages the list). |
| **Help menu** | OS search field + a TextCore Help item. | `NSApp.helpMenu` (OS adds search). |
| **Light/dark (automatic)** | System appearance change → all chrome + menu re-tint instantly; editor Theme switches with it. | No app code: `appearance == nil` on windows → follow system; semantic colors/materials (UX-00 §2); Theme switch in RenderKit/HighlightKit. |
| **Full-screen** | Clean enter/exit; multi-window each independent. | Per-window `toggleFullScreen:`; window style mask includes resizable. |
| **Drag-and-drop (Finder → window / icon)** | `.fileURL` drag highlights target, drop opens. | Status icon: `StatusDropView` → `OpenCoordinator.open`. Window: RenderKit text-area drop → `OpenCoordinator.open` (open as document). |
| **Launch** | Cold launch to icon + (restored or empty) window. | `AppDelegate.applicationDidFinishLaunching` builds menu + status item; restoration runs automatically. |
| **Reopen-from-dock / re-activate** | No visible windows → open one. | `AppDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)` → `OpenCoordinator.newDocument()` (or most-recent). |
| **Restore-last-window/position** | Same file(s) reopen at same frame after relaunch. | `EditorWindowController` + `NSWindowRestoration.restoreWindow(...)`; `encodeRestorableState` (URL bookmark + scroll); `setFrameAutosaveName`. |
| **Multi-window** | Each window independent (own doc, dirty state, full-screen, frame). | `OpenCoordinator` holds a `Set<EditorWindowController>`; per-window state on each controller. |
| **Graceful quit** | Clean → terminate now; dirty → async review then single reply; hard-kill → recovery. | `AppDelegate.applicationShouldTerminate` (async) + crash-safe autosave/recovery (PRP-08 Step 8). |

---

## 6. Building the API (no code)

All of the below live in **`AppShell`** (`../PRPs/PRP-08-macos-shell.md`). Nothing here runs work at
idle; menus are built once (toggles validated lazily on open), appearance is OS-driven, restoration
and lifecycle are event callbacks — no timers, no polling (protects P10).

- **Native menu construction** *(MainMenuBuilder)* — **Job:** build one `NSMenu` whose top-level
  items are exactly App/File/Edit/Find/View/Window/Help, each carrying a curated submenu with the
  standard titles, key-equivalents, and modifier masks, and assign the system-managed menus
  (`servicesMenu`, `windowsMenu`, `helpMenu`). **Inputs:** the app delegate (for app-level targets);
  otherwise items use `nil` target so the responder chain resolves them. **Outputs:** `NSApp.mainMenu`
  set; the three OS-managed menus assigned. **Errors/edge:** an item whose selector no responder
  implements auto-disables (expected for not-yet-built features); reserved placeholders stay present
  but inert. **Threading:** main thread, once at launch. **Owner:** PRP-08 Step 5.

- **Menu validation & enablement (capability-aware)** *(validateMenuItem / responder chain)* —
  **Job:** decide, per open, whether each item is enabled and (for toggles) checked. Standard Edit
  items defer to the key view's selector availability; Find items enable when a document is open;
  View toggles reflect the current RenderKit state **and** grey out when `ProfileKit`'s active tier
  disables the feature (e.g. highlighting/wrap limited on a giant file in Fast/Scan mode). **Inputs:**
  the current key window / first responder; the document's active capability set. **Outputs:** per-item
  enabled + checkmark state at menu-open time. **Errors/edge:** no key window → document-scoped items
  grey out; capability absent → greyed, never hidden mid-list, never present-but-broken. **Threading:**
  main, lazily at menu-open (no cost at rest). **Owner:** PRP-08 (controllers) + PRP-10 (capabilities).

- **Appearance propagation (automatic light/dark)** *(window appearance + semantic colors)* —
  **Job:** ensure every surface follows the system appearance with no app-side theming of chrome.
  **Inputs:** the system `NSAppearance` (the OS broadcasts changes). **Outputs:** all windows + the
  menu re-tint in the same frame; the editor Theme picks its light/dark variant. **How:** leave each
  window's `appearance` unset (follow system); chrome draws only with semantic system colors and
  system materials (UX-00 §2); RenderKit/HighlightKit map the active Theme to the current appearance.
  **Errors/edge:** honor Increase Contrast / Reduce Transparency as the same kind of system signal; a
  user-pinned editor theme still re-derives correct caret/selection contrast. **Threading:** main; the
  OS drives the change — no observers we must poll. **Owner:** PRP-08 Step 6 (window) + RenderKit/UX-09.

- **Full-screen** *(toggleFullScreen:)* — **Job:** enter/exit native full-screen per window with the
  chrome auto-hiding and the menu item title flipping Enter↔Exit. **Inputs:** the menu command / the
  green traffic-light button. **Outputs:** the window goes full-screen on its own Space; multi-window
  state stays independent. **Errors/edge:** a window mid-transition ignores a second toggle until the
  OS animation completes; Reduce Motion is handled by the system. **Threading:** main, system-driven.
  **Owner:** PRP-08 Step 6 (window style mask includes resizable; no custom full-screen code).

- **Window restoration state** *(EditorWindowController + NSWindowRestoration)* — **Job:** remember,
  across launches, which documents were open, at what frame and scroll position, and rebuild them on
  relaunch. **Inputs (encode):** each window's file URL (as **bookmark data**, so it survives moves)
  + scroll offset, written in `encodeRestorableState`; the frame is persisted via `setFrameAutosaveName`.
  **Outputs (decode):** `restoreWindow(withIdentifier:state:completionHandler:)` resolves the bookmark
  → URL, rebuilds via `EditorWindowController.forFile(url:)`, registers it with the shared
  `OpenCoordinator`, and hands the window back to the OS. **Errors/edge:** a moved file resolves via the
  bookmark; a deleted file fails gracefully (open empty / skip), never crashing restore; restoration
  never blocks on disk on the main thread (file body loads async via FileKit). **Threading:** decode on
  main; the document read is async. **Owner:** PRP-08 Step 7.

- **Multi-window document handling** *(OpenCoordinator)* — **Job:** treat every document window as an
  independent unit while keeping one open-path and one dedup rule. **Inputs:** open requests from any
  source (drop, menu, ⌘N/⌘O, palette, reopen, restore). **Outputs:** a `Set<EditorWindowController>`,
  each with its own document, dirty flag, frame, and full-screen state; opening an already-open URL
  fronts that window instead of duplicating. **Errors/edge:** closing one window never affects others;
  the last window closing leaves the app alive as a menu-bar agent (no terminate). **Threading:**
  window lifecycle on main; file I/O async. **Owner:** PRP-08 Step 2.

- **Lifecycle: launch / reopen / terminate** *(AppDelegate)* — **Job:** (a) at launch set
  `.accessory` policy, build the menu + status item, and let restoration recreate any windows — never
  unconditionally forcing a window; (b) on dock re-activation with no visible windows, open one
  (`applicationShouldHandleReopen`); (c) keep running after the last window closes
  (`applicationShouldTerminateAfterLastWindowClosed == false`); (d) quit gracefully
  (`applicationShouldTerminate`): clean → terminate now, dirty → `.terminateLater`, run an async
  save/discard/cancel review, then send the reply exactly once. **Inputs:** the set of dirty
  controllers; the reopen flag. **Outputs:** instant cold launch (P1), restored-or-empty windows, a
  quit that never loses work and never hangs. **Errors/edge:** save failure keeps the app alive and
  reports; crash-safe autosave (event-driven, debounced — *not* a polling timer) covers hard kills with
  a launch-time recovery offer. **Threading:** review is async; **no synchronous disk I/O on main** (no
  beachball); reply sent on the main actor. **Owner:** PRP-08 Steps 1, 7, 8.

- **Standard drag-and-drop** *(StatusDropView + window text-area drop → OpenCoordinator)* — **Job:**
  accept Finder file drags both onto the menu-bar icon and onto an open window, routing each to the one
  open path. **Inputs:** a dragging session's pasteboard (`.fileURL`). **Outputs:** `.copy` operation +
  target highlight when file URLs are present; on drop, one `open(url:)` per URL. **Errors/edge:**
  non-file drags rejected up front (no highlight); a file that fails to open is handled inside FileKit
  (safe readable form or non-fatal alert), never crashes; multiple files → multiple windows.
  **Threading:** drag callbacks on main; reads async in FileKit. **Owner:** PRP-08 Step 4 (icon) +
  RenderKit window drop + PRP-08 Step 2 (coordinator).

---

## 7. Tests to validate

### UX acceptance (look / feel / HIG)
- **Reads native:** top-level titles are exactly App/File/Edit/Find/View/Window/Help in that order;
  every item uses the system menu font and the OS-standard glyphs for its shortcut; Services, Window,
  and Help are the OS-managed menus (Help shows the system search field; Window auto-lists open windows).
- **Every standard shortcut behaves as expected:** ⌘N/⌘O/⌘S/⇧⌘S/⌘W/⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A/⌘F/⌘G/⇧⌘G/⌘E/
  ⌥⌘F/⌘M/⌘Q/⌘,/⌃⌘F each do precisely the conventional thing — no chord repurposed, none invented where
  a standard exists. Verified key-by-key against a window that is key.
- **Light/dark instant everywhere:** toggling system appearance (even with a menu open and multiple
  windows) re-tints all chrome and the menu in the same frame, with no flicker and no app code; the
  editor Theme switches its light/dark variant; Increase Contrast / Reduce Transparency are honored.
- **Full-screen clean:** entering full-screen hides chrome cleanly, the menu item flips to Exit Full
  Screen, and exiting restores the prior frame; no custom animation; Reduce Motion respected (system).
- **Restraint:** no command appears that the editor cannot perform; reserved placeholders read as
  honest empty sections; capability-absent items are greyed, never missing mid-list, never broken.
- **Keyboard-only & VoiceOver:** the whole menu bar is reachable and navigable by keyboard; each item
  announces title + shortcut + checkmark state; Services/Window/Help announce correctly.

### Functional (block ↔ API)
- **Enablement per context & capability:** with no window, document-scoped items (Save, Find, Close,
  View toggles) are greyed; with a window, Edit items enable per the key view's selectors; View toggles
  show the correct checkmark and grey out when the active engine tier (ProfileKit) disables the feature.
- **Save fidelity:** ⌘S writes atomically and preserves encoding + line endings; a read-only file is not
  silently overwritten (sheet); ⇧⌘S routes through Save As; Revert reloads from disk.
- **Open Recent / drag-drop:** Open Recent and Finder-drag (icon *and* window) both route through the one
  open path; opening an already-open file fronts it rather than duplicating; recents stay in sync with
  `NSDocumentController`.
- **Restore-last-window works:** open file(s), move/resize, quit, relaunch → the same file(s) reopen at
  the same frame and scroll position (frame persisted via the autosave key; URL via bookmark, surviving a
  move); a deleted file degrades gracefully without crashing restore.
- **Multi-window independent:** two windows have independent documents, dirty states, frames, and
  full-screen; closing one leaves the other untouched; the Window menu checks the key one; closing the
  last window keeps the app alive as a menu-bar agent.
- **Graceful quit:** clean → terminates immediately; dirty → async review, never terminates without
  resolution, reply sent exactly once; Cancel keeps the app alive; a save failure keeps it alive and
  reports; `kill -9` mid-edit then relaunch offers recovery — nothing ever lost, nothing ever hangs.

### Felt-performance (the relevant `../PRP.md` §7 targets, as experienced)
- **P1 — cold launch (< 300 ms):** from launch, the menu-bar icon is present and the (restored or empty)
  window is interactive within a third of a second; the user perceives the app as *already there*, with
  a fully native menu bar the instant a window becomes key. Measured `exec` → "status item + window
  painted" in `LaunchBench`.
- **P10 — idle footprint (< 30 MB, ~0% CPU):** with the icon present and no window, RSS and CPU stay
  under budget over a 10-second idle sample; verified that the menu is built once with no live updates,
  appearance/lifecycle/drag are all event-driven, and **no timer or poll runs at rest** — the
  connective tissue costs nothing when nothing is happening.
