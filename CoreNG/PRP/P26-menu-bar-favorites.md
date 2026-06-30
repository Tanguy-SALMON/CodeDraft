# PRP 26 — Menu-Bar Favorites

**Section:** Workspace & looks  ·  **CoreNG status:** PORTED with a dedupe risk (difficulty 1/5)

---

## 1. What it is (user-facing)

A menu-bar icon opens files fast — drop one onto the icon to open it, pin your favorites, and browse recently opened files.

---

## 2. Legacy (v1) implementation

- **`FavoritesManager`** (`CodeDraft/Sources/Application/FavoritesManager.swift`) — `@Observable` singleton; persists favorites as security-scoped bookmarks under `UserDefaults.standard[.favoriteFiles]`; capped at 20; resolves stale bookmarks on load.
- **`AppDelegate.setupStatusItem()`** (`CodeDraft/Sources/Application/AppDelegate.swift`, line 730) — creates an `NSStatusItem` with a custom `StatusBarIcon` logo; attaches `StatusBarDropView` (drag target) to the button.
- **`AppDelegate.populateStatusMenu(_:optionHeld:)`** (line 768) — builds the menu on every click: **Favorites** section (with "Add Current File" ⌘⇧B, "Add Folder…", option-held = remove mode), **Previous Files** (recent files + drafts history), **Settings…**, and a Quit/Close pair.
- Drop to open: `StatusBarDropView` (`AppDelegate.swift`, line 1282) — `NSView` that accepts `.fileURL` drag types and calls `openDocument(url:)`.
- "Add Current File" shortcut is ⌘⇧B (same as CoreNG's `favorites.toggle`).

---

## 3. Current state in CoreNG

**What exists — fully ported:**

- **`StatusItemController`** (`AppShell/StatusItemController.swift`) — `NSStatusItem` with `doc.text` icon, `StatusDropView` drop target wired to `OpenCoordinator.open(url:)`, left-click builds and pops a menu.
- **Menu structure** (`StatusItemController.buildMenu()`) — New Document, Open…, Open Command Palette, separator, **Recent Files** submenu (up to 15, grays out missing-on-disk), **Favorites** submenu ("Manage Favorites…" placeholder at bottom), HostKit status sections, About, Quit.
- **`RecentFilesStore`** (`AppShell/RecentFilesStore.swift`) — stores recents under `"com.textcore.recents"` and favorites under `"com.textcore.favorites"` in `UserDefaults`. Drop-in add/remove/clear methods.
- **`StatusDropView`** (`AppShell/StatusDropView.swift`) — `NSView` drag target for `.fileURL`, calls `onDropURLs`.
- **`FavoritesStore`** (`Features/Favorites/FavoritesStore.swift`) — richer store: security-scoped bookmarks (primary) + plain paths (fallback), `AsyncStream<[FavoriteEntry]>` change stream, capped at 20, `toggle(url:)`, `all()`.
- **`FavoritesFeature`** (`Features/Favorites/FavoritesFeature.swift`) — registers `favorites.toggle` command (⌘⇧B); contributes a live **Favorites** `StatusItemSection` to `app.status` (opens via `services.openURL`).

**The dedupe risk:**

Two parallel favorites stores exist:
- `RecentFilesStore.favoriteURLs()` / `addFavorite` / `removeFavorite` — used by `StatusItemController.favoritesItem()` to populate the Favorites submenu.
- `FavoritesStore.shared` — used by `FavoritesFeature` to drive the HostKit status section (which also appears in the `StatusItemController` menu via the `app.status.allSections()` block).

A user pinning a file via `favorites.toggle` (⌘⇧B) writes to `FavoritesStore` but NOT to `RecentFilesStore`. The Favorites submenu built by `StatusItemController.favoritesItem()` reads from `RecentFilesStore` and will be empty. Conversely, any future "Add Favorite" action wired to `RecentFilesStore.addFavorite` won't appear in the HostKit status section. These two lists will diverge.

**The "Manage Favorites…" item** has no action (`action: nil`) — it is a placeholder stub.

---

## 4. Implementation plan to parity

### Step 1 — Eliminate the dual-store split

Choose `FavoritesStore` as the single source of truth (it has the better implementation: security-scoped bookmarks, `AsyncStream`, idiomatic API).

Remove `RecentFilesStore.favoriteURLs()`, `addFavorite(_:)`, and `removeFavorite(_:)` (or leave as no-ops if other code calls them, but deprecate).

Update `StatusItemController.favoritesItem()` to read from `FavoritesStore.shared.all()`:

```swift
private func favoritesItem() -> NSMenuItem {
    let entries = FavoritesStore.shared.all()
    let wrapper = NSMenuItem(title: "Favorites", action: nil, keyEquivalent: "")
    let sub = NSMenu(title: "Favorites")
    if entries.isEmpty {
        let i = NSMenuItem(title: "No Favorites", action: nil, keyEquivalent: "")
        i.isEnabled = false
        sub.addItem(i)
    } else {
        for entry in entries {
            let item = NSMenuItem(title: entry.displayName,
                                  action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.url
            item.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            item.image?.size = NSSize(width: 16, height: 16)
            if !FileManager.default.fileExists(atPath: entry.url.path) { item.isEnabled = false }
            sub.addItem(item)
        }
        sub.addItem(.separator())
    }
    // "Add Current File" ⌘⇧B — mirrors legacy "Add Current File" shortcut
    let add = NSMenuItem(title: "Pin Current File",
                         action: #selector(toggleFavorite), keyEquivalent: "b")
    add.keyEquivalentModifierMask = [.command, .shift]
    add.target = self
    sub.addItem(add)
    wrapper.submenu = sub
    return wrapper
}
```

Add `@objc func toggleFavorite()` that reads `NSApp.keyWindow?.representedURL` and calls `FavoritesStore.shared.toggle(url:)`.

### Step 2 — Wire live updates

Subscribe to `FavoritesStore.shared.changes` in `StatusItemController` and rebuild the menu on mutation. Since the menu is rebuilt fresh on every click (`buildMenu()` is called in `clicked()`), the stream subscription is only needed if the menu is already open when a change fires. This is unlikely in practice — skip the live rebuild for now; next click shows fresh state.

### Step 3 — Wire the icon to the CodeDraft asset

`StatusItemController` uses SF Symbol `"doc.text"` as a fallback. Add the real status-bar icon (`StatusBarIcon` from legacy) to the CoreNG asset catalog, then load it with `NSImage(named: "StatusBarIcon")` (with the same padding-top trick from `AppDelegate.setupStatusItem`).

### Step 4 — Implement "Manage Favorites…"

Wire the stub menu item to a simple `NSAlert`-based remove picker, or open the command palette pre-filtered to `"favorites"`. For parity a minimal implementation is a palette-open (one line via `PaletteController.shared.toggle()`).

---

## 5. Test scenarios

1. Drop a `.swift` file onto the menu-bar icon → file opens in a new editor window. ✓
2. Open a file → press ⌘⇧B → click menu-bar icon → Favorites submenu shows the file. ✓
3. Press ⌘⇧B again (toggle) → Favorites submenu shows "No Favorites". ✓
4. Open 5 files → Recent Files submenu shows them in reverse-open order, up to 15. ✓
5. Delete one of the recent files from disk → its menu item is grayed out. ✓
6. The HostKit status section ("Favorites") and the Favorites submenu show the same list. ✓ (post Step 1)
