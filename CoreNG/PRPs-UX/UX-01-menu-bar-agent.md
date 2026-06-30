# UX-01 — Menu-Bar Agent (Status Item + Menu/Popover)

| Field | Value |
|---|---|
| **ID** | UX-01 |
| **Surface** | The always-present menu-bar (top-bar) status item and its dropdown menu — the app's persistent home, present even with no window open. |
| **Appears when** | Always, from launch to quit. The `NSStatusItem` is created at `applicationDidFinishLaunching` and lives for the entire process lifetime, independent of any document window. |
| **Binds to APIs** | `AppShell` (`../PRPs/PRP-08-macos-shell.md`): `StatusItemController`, `StatusDropView`, `OpenCoordinator`, `RecentFilesStore`, `MainMenuBuilder` (shared shortcuts), `PaletteSeam` (→ palette in `../PRPs/PRP-09-spotlight-palette.md`), `EditorWindowController`. File opening delegates to `FileKit` (`../PRPs/PRP-04-file-io.md`) via the coordinator. |
| **Status** | Draft |

---

## 2. The feature

This is the app's **front door when there is no window**. A person should be able to do the
three things that matter most — *open something I had recently*, *open something new*, and *start
typing* — without first conjuring a window, hunting a Dock icon (there is none; we run
`.accessory`), or learning anything. The menu bar is the one piece of our UI that is *always*
on screen, so it carries the whole "open anything, anytime" promise of `../PRP.md` §6.

Three moments, all reachable in one click or one drag:

- **Drag a file onto the icon → it opens immediately.** The icon is a reliable drop target, even
  with the app otherwise dormant.
- **Click the icon → a menu of recents, favorites, and core actions** (New, Open…, Summon
  Command Palette) appears, usable before any window exists.
- **At rest the app is nearly invisible** — a single template glyph in the menu bar, costing
  almost nothing (P10).

**Apple-principles intent.** *Deference:* this is a native `NSMenu` off a native `NSStatusItem` —
nothing custom, nothing branded, indistinguishable from a first-party menu-bar agent. *Clarity:*
one precise template glyph; a short, scannable menu with system-standard ordering. *Depth:* the
menu is a transient layer that floats over everything and dismisses the instant focus leaves —
it never competes with content because there may be no content yet.

---

## 3. Design — Think Apple

**Material.** The dropdown is a real `NSMenu` rendered in the system **`.menu`** material —
vibrant, translucent, exactly like every other menu-bar agent (Spotlight, Wi-Fi, Time Machine).
We do **not** build a custom `NSPopover` with a styled body for the default click: a menu is the
HIG-correct affordance for "a list of commands and recent items off a menu-bar icon," it gets
keyboard navigation, type-select, and VoiceOver for free, and it reads as native. (`.popover`
material is reserved by UX-00 for anchored *pickers*; this surface is a command list, so `.menu`.)

**Icon.** A single **SF Symbol**, `doc.text`, set as a **template image**
(`image.isTemplate = true`) so the system tints it for light/dark menu bars and for the
highlighted (menu-open) state automatically. Weight matches adjacent menu-bar glyphs. No badge,
no color, no animation at rest — a colored or animating menu-bar icon is exactly the "look-at-me
box" UX-00 forbids.

**Type.** Menu item titles use the system menu font (`NSFont.menuFont`) — we never override it.
Recent/Favorite entries show the **file name** as the title; the containing folder is conveyed by
the menu item's standard secondary affordances (tooltip / full path on the represented URL), not
by cramming a path into the title. File-type leading glyphs use the document's real icon
(`NSWorkspace.icon(forFile:)`) at menu-icon size, matching Finder.

**Symbols used in the menu.** `plus` (New) is implied by the standard ⌘N item; we lean on
**text titles with key-equivalents** rather than decorating every row with a symbol — menu-bar
menus are text-first per HIG. Where a leading icon clarifies (recent files), we use the file's
own document icon, not a generic SF Symbol, so it matches Finder and Open Recent.

**Motion.** None of our own. The menu uses the standard system open/close animation; on **Reduce
Motion** the system already suppresses it. Drag-hover feedback is the standard status-button
**highlight** (`button.highlight(true)`), the same flash a native drop-capable menu item shows —
no custom glow.

**What we deliberately DON'T add:**
- No custom popover UI, no search field inside the menu, no thumbnails or previews — that is the
  command palette's job (UX-06), summoned *from* this menu.
- No colored/animated/badged icon, no "unread"-style counts, no menu-bar clock or stats.
- No idle timer, no polling, no live-updating menu while closed — the menu is **rebuilt lazily on
  each click** so nothing is computed at rest (protects P10).
- No settings UI here — Preferences lives behind ⌘, routed to UX-09, not crammed into this menu.
- No nested chrome beyond two standard submenus (Recent, Favorites).

---

## 4. Layout

### Wireframe — the icon and its dropdown

```
 menu bar ───────────────────────────────────────────────────────────────────────┐
                                                        ◳ 🔋 📶 🔍   [▤]  Tue 14:32 │
                                                                      └ status item │
 ──────────────────────────────────────────────────────────────────────────────────
                                                                      ┌───────────────────────────┐
                                                                      │  New Document        ⌘N   │  ← A
                                                                      │  Open…               ⌘O   │  ← B
                                                                      │  Open Command Palette ⌘⇧P │  ← C
                                                                      ├───────────────────────────┤
                                                                      │  Recent Files          ▸  │  ← D (submenu)
                                                                      │  Favorites             ▸  │  ← E (submenu)
                                                                      ├───────────────────────────┤
                                                                      │  About TextCore           │  ← F
                                                                      │  Settings…           ⌘,   │  ← G
                                                                      ├───────────────────────────┤
                                                                      │  Quit TextCore       ⌘Q   │  ← H
                                                                      └───────────────────────────┘

         Recent Files submenu (D ▸)                  Favorites submenu (E ▸)
         ┌──────────────────────────────┐            ┌──────────────────────────────┐
         │ 📄 notes.md                   │            │ 📄 todo.md                    │
         │ 📄 server.log                 │            │ 📄 ~/.zshrc                    │
         │ 📄 main.swift                 │            │ ─────────────────────────────│
         │ 📄 config.yaml                │            │ Manage Favorites…             │
         │ ──────────────────────────── │            └──────────────────────────────┘
         │ Clear Menu                    │            (empty state: a single disabled
         └──────────────────────────────┘             item "No Favorites")

         Drag-and-drop:  a file dragged from Finder over [▤] → button highlights → drop → opens.
```

### Block-by-block placement

- **Status item `[▤]`** — top-right cluster of the menu bar, positioned by the system among other
  agents (`NSStatusItem.variableLength`, ordering not ours to control). The clickable surface is
  `statusItem.button`. A transparent **`StatusDropView`** fills the button as a subview (drag
  destination) while letting clicks fall through to the button. This is the only persistent pixel
  of the app.

- **Block A — New Document** (top of menu). Primary "start typing now" action. Title `New
  Document`, key-equivalent **⌘N** shown right-aligned (the menu mirrors the File-menu shortcut so
  muscle memory matches).

- **Block B — Open…** Trailing ellipsis (opens a panel). Key-equivalent **⌘O**.

- **Block C — Open Command Palette.** Hands off to the Spotlight modal (UX-06 / PRP-09). Shown
  with its standard shortcut **⌘⇧P**. Greyed if the palette seam is the no-op (capability-driven
  UI, UX-00 §5) so it is never present-but-broken.

- *Separator 1.*

- **Block D — Recent Files ▸.** A submenu of the most-recent documents (file-name title, real
  document icon leading). A trailing separator + **Clear Menu** item at the bottom. When empty,
  the *whole row* is disabled and reads `No Recent Files` (no empty submenu to open).

- **Block E — Favorites ▸.** A submenu of user-pinned files, same row format. Footer item
  **Manage Favorites…**. Empty state: disabled `No Favorites` plus the Manage item so a person can
  discover how to add one.

- *Separator 2.*

- **Block F — About TextCore.** Standard About panel.

- **Block G — Settings…** **⌘,** — opens Preferences (UX-09). Standard macOS placement (just above
  Quit, with About) so it sits exactly where Mac users expect.

- *Separator 3.*

- **Block H — Quit TextCore.** **⌘Q**, always last. Routes through the graceful-quit path so
  unsaved work is reviewed, never lost.

> Placement rationale: the three "do something now" actions sit at the very top (least travel);
> the two history submenus in the middle; the app-level/standard items (About, Settings, Quit) at
> the bottom — the conventional shape of a native menu-bar agent menu.

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module · function intent) |
|---|---|---|
| **Status item `[▤]`** | Always visible while running. Click (left mouse up) → builds + pops the menu. Highlights while menu open. Survives all windows closing. | `AppShell · StatusItemController`: owns the retained `NSStatusItem`, configures the template `doc.text` button, target/action on `.leftMouseUp`, pops the menu via `menu.popUp(...)`. |
| **Drop target (over `[▤]`)** | Drag-enter with file URL(s) → `.copy` cursor + button highlight. Drag-enter with non-file → no-op (`[]`). Drop → each file opens immediately; button un-highlights. | `AppShell · StatusDropView` (drag destination overlay) → `OpenCoordinator.open(url:)` per dropped URL; opening goes through `FileKit` open pipeline. |
| **A · New Document** | Click / ⌘N → new empty window, app activated to front. | `AppShell · OpenCoordinator.newDocument()` → `EditorWindowController.empty()`, then activate + key-front. |
| **B · Open…** | Click / ⌘O → standard `NSOpenPanel`; chosen file(s) open; cancel = no-op. | `AppShell · StatusItemController` presents `NSOpenPanel` → `OpenCoordinator.open(url:)` per selection → recents updated. |
| **C · Open Command Palette** | Click / ⌘⇧P → palette summons (centered, keyboard-first). Disabled if palette capability absent. | `AppShell · PaletteSeam.summon()` (filled by PRP-09). Disabled state from the seam being the `NoOpPalette`. |
| **D · Recent Files ▸** | Hover/right-arrow opens submenu; each entry click → that file opens (or front if already open). Missing-on-disk entries are greyed. **Clear Menu** empties the list. Empty → disabled row. | `AppShell · RecentFilesStore.recentEntries()` builds the submenu; entry → `OpenCoordinator.open(url:)`; **Clear Menu** → `RecentFilesStore.clearRecents()` + `NSDocumentController.clearRecentDocuments(_:)`. |
| **E · Favorites ▸** | Same open behavior. **Manage Favorites…** → Favorites management (UX-09 / a small management surface). Empty → disabled row + Manage. | `AppShell · RecentFilesStore.favoriteEntries()`; entry → `OpenCoordinator.open(url:)`; Manage → routes to Preferences. |
| **F · About TextCore** | Click → standard About panel. | AppKit `orderFrontStandardAboutPanel(_:)` (no app code). |
| **G · Settings…** | Click / ⌘, → Preferences window. | `AppShell` routes to Preferences controller (UX-09). |
| **H · Quit TextCore** | Click / ⌘Q → graceful quit; dirty windows reviewed; never hangs, never loses work. | `AppShell · AppDelegate.applicationShouldTerminate(_:)` (async review via `FileKit` atomic save). |

---

## 6. Building the API (no code)

All of the below live in **`AppShell`** (`../PRPs/PRP-08-macos-shell.md`). None of it runs work
while idle; everything is event-driven or lazy-on-click.

- **Status-item lifecycle** *(StatusItemController)* — **Job:** create and *strongly retain* one
  `NSStatusItem` at launch, configure its button with the template `doc.text` glyph and an
  accessibility description, and wire a target/action that fires on left-mouse-up to build and pop
  the menu. **Inputs:** the shared `OpenCoordinator`, `RecentFilesStore`, and `PaletteSeam`.
  **Outputs:** a live menu-bar icon for the app's lifetime; a freshly built `NSMenu` each click.
  **Errors/edge:** if the status item ever fails to allocate (no menu bar), fail silently — the
  app still functions via Dock-reopen and document windows. **Threading:** main thread only (UI);
  the click handler does no I/O. **Footprint:** nothing scheduled at rest; the menu is rebuilt per
  click, so no live state is held open (protects P10). **Owner:** PRP-08 Step 3.

- **Open-from-drop handler** *(StatusDropView + OpenCoordinator.open)* — **Job:** accept file-URL
  drags onto the status button and route each to the single open path. **Inputs:** a dragging
  session's pasteboard. **Outputs:** `.copy` operation when file URLs are present (else none); on
  drop, one `open(url:)` call per URL. **Errors/edge:** non-file drags rejected up front; a URL
  that fails to open (binary, missing, huge) is handled *inside* the open pipeline — it opens in a
  safe readable form or shows a non-fatal alert, never crashes the agent; multiple files open
  multiple windows. **Threading:** drag callbacks on main; the actual read is async in `FileKit`
  so the menu bar never blocks. **Owner:** PRP-08 Step 4 (view) + Step 2 (coordinator).

- **Single open path** *(OpenCoordinator.open / .newDocument)* — **Job:** the one funnel every
  entry (drop, menu, ⌘N/⌘O, palette, reopen) calls, so behavior is identical everywhere.
  **Inputs:** a `URL` (or none, for new). **Outputs:** a shown, activated window; the app brought
  to front (this is what reveals the menu bar under `.accessory`); the URL recorded in recents.
  De-duplicates: opening an already-open URL brings that window front instead of a second copy.
  **Errors/edge:** delegates file reading to `FileKit`; surfaces failures as alerts, not crashes.
  **Threading:** window creation on main; file load async. **Owner:** PRP-08 Step 2.

- **Recents & favorites store** *(RecentFilesStore)* — **Job:** persist and serve the recent and
  favorite file lists. **Inputs:** a URL to record; requests for the current entries; clear/pin
  commands. **Outputs:** ordered, de-duplicated entry lists (most-recent first), each carrying the
  URL, display name, and on-disk-existence flag for greying; recents also mirrored into
  `NSDocumentController` so File ▸ Open Recent stays in sync. **Errors/edge:** files moved/deleted
  are kept but flagged stale (greyed); a capped list length avoids unbounded growth; storage is
  small `UserDefaults` (or document-controller recents) — no heavy index. **Threading:** cheap,
  main-thread reads on click; no background polling. **Owner:** PRP-08 (RecentFilesStore).

- **Palette seam** *(PaletteSeam.summon)* — **Job:** expose "Open Command Palette" without owning
  the palette. **Inputs:** none. **Outputs:** summons the modal when PRP-09 has filled the seam;
  no-op (and the menu item disabled) until then. **Threading:** main. **Owner:** PRP-08 Step 9 →
  PRP-09.

- **Graceful-quit entry** *(AppDelegate.applicationShouldTerminate)* — **Job:** quit from Block H
  without losing work or hanging. **Inputs:** the set of dirty windows. **Outputs:** terminate-now
  when clean; an async review (save/discard/cancel) then a single terminate reply when dirty.
  **Errors/edge:** save failures keep the app alive and report; crash-safe autosave covers hard
  kills. **Threading:** review is async; **no synchronous disk I/O on main** (no beachball).
  **Owner:** PRP-08 Step 8.

---

## 7. Tests to validate

### UX acceptance (look / feel / HIG)
- **Native indistinguishable:** the icon is a template glyph that tints correctly in light, dark,
  and the menu-open highlighted state; placed in the agent cluster like any first-party item.
- **Menu shape & order:** New / Open… / Palette · Recent / Favorites · About / Settings… · Quit,
  with separators exactly as wireframed; titles in the system menu font; ⌘N/⌘O/⌘⇧P/⌘,/⌘Q shown
  right-aligned.
- **Keyboard-only:** the menu opens from the keyboard where the OS permits, and once open is fully
  navigable by arrows + type-select + Return; Esc dismisses. Every action has its standard
  shortcut working *without a window open*.
- **Light/dark:** toggle system appearance with the menu open → glyph and menu re-tint with no app
  code, no flicker.
- **VoiceOver:** the status button announces its accessibility description ("TextCore"); each menu
  item announces title + shortcut; submenus and disabled empty-state rows announce correctly.
- **Reduce Motion:** no custom animation anywhere; system handles menu open/close.
- **Empty states:** with no history, Recent Files and Favorites rows read as disabled
  "No Recent Files" / "No Favorites" (Favorites still offers Manage…), never an empty open submenu.
- **Capability:** Open Command Palette is greyed (not missing, not broken) until the palette
  capability is present.

### Functional (block ↔ API)
- **Drop opens:** dragging a `.txt` from Finder onto the icon highlights the button and opens that
  file in a window; dragging multiple opens multiple; dragging a non-file is rejected (no highlight).
- **No-window actions:** with zero windows, New opens an empty window; Open… → chosen file opens;
  both activate the app and reveal the menu bar.
- **De-dup:** opening an already-open file via a Recent entry brings that window front rather than
  duplicating it.
- **Recents sync:** opening any file adds it to Recent Files *and* to `NSDocumentController`'s
  recent documents; Clear Menu empties both; moved/deleted files appear greyed.
- **Favorites:** pinning a file makes it appear under Favorites and persist across relaunch;
  Manage Favorites… reaches the management surface.
- **Quit:** Quit with no dirty windows terminates immediately; with a dirty window it reviews and
  never terminates without resolution; cancelling keeps the agent alive.
- **Persistence:** the status item survives closing the last window (app keeps running as agent).

### Felt-performance (the relevant `../PRP.md` §7 targets, as experienced)
- **P1 — cold launch to icon (< 300 ms):** from app launch, the menu-bar icon is present and the
  menu is clickable within one third of a second; measured `exec` → "status item present" in
  `LaunchBench`. The user perceives the icon as simply *already there*.
- **P10 — idle footprint (< 30 MB, ~0% CPU):** with the icon present and no window, sampling RSS
  and CPU over a 10-second idle window stays under budget; verified that the menu is rebuilt only
  on click and that **no timer or poll runs at rest** (drag/click/FS-watch are all event-driven).
- **P12 (felt, via this surface):** choosing Open Command Palette summons the modal within one
  frame of activation — the menu item is just a fast, native route into the palette's own
  < 50 ms budget (owned by UX-06 / PRP-09).
