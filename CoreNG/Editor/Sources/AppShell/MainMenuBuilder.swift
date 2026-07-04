import AppKit
import Features

enum MainMenuBuilder {
    static func build(delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()
        main.addItem(appMenu(delegate))
        main.addItem(fileMenu(delegate))
        main.addItem(editMenu(delegate))
        main.addItem(findMenu())
        main.addItem(viewMenu(delegate))
        main.addItem(favoritesMenu(delegate))
        main.addItem(windowMenu(delegate))
        main.addItem(helpMenu())
        return main
    }

    private static func appMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu()
        let about = NSMenuItem(title: "About CodeDraft", action: #selector(AppDelegate.showAboutPanel(_:)), keyEquivalent: "")
        about.target = del
        m.addItem(about)
        m.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        settings.target = del
        m.addItem(settings)
        m.addItem(.separator())
        let svc = NSMenu(title: "Services")
        NSApp.servicesMenu = svc
        let si = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        si.submenu = svc
        m.addItem(si)
        m.addItem(.separator())
        m.addItem(mi("Hide CodeDraft", #selector(NSApplication.hide(_:)), "h"))
        m.addItem(mi("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        m.addItem(mi("Show All", #selector(NSApplication.unhideAllApplications(_:)), "", []))
        m.addItem(.separator())
        m.addItem(mi("Quit CodeDraft", #selector(NSApplication.terminate(_:)), "q"))
        return wrap("CodeDraft", m)
    }

    private static func fileMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu(title: "File")
        let newItem = NSMenuItem(title: "New", action: #selector(AppDelegate.newDocument(_:)), keyEquivalent: "n")
        newItem.target = del
        m.addItem(newItem)
        let openItem = NSMenuItem(title: "Open…", action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "o")
        openItem.target = del
        m.addItem(openItem)
        // Sentinel: AppDelegate.menuNeedsUpdate("File") inserts recent-file items (tag 99)
        // immediately before this separator (tag 98) so keyboard shortcuts stay intact.
        let sentinel = NSMenuItem.separator()
        sentinel.tag = 98
        m.addItem(sentinel)
        m.addItem(mi("Close", #selector(NSWindow.performClose(_:)), "w"))
        m.addItem(mi("Save", #selector(EditorWindowController.saveCurrentDocument), "s"))
        m.addItem(mi("Save As…", #selector(NSSavePanel.ok(_:)), "s", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(mi("Revert to Saved", #selector(EditorWindowController.revertCurrentDocument), "", []))
        m.delegate = del
        return wrap("File", m)
    }

    private static func editMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu(title: "Edit")
        m.addItem(mi("Undo", Selector(("undo:")), "z"))
        m.addItem(mi("Redo", Selector(("redo:")), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(mi("Cut", #selector(NSText.cut(_:)), "x"))
        m.addItem(mi("Copy", #selector(NSText.copy(_:)), "c"))
        m.addItem(mi("Paste", #selector(NSText.paste(_:)), "v"))
        m.addItem(mi("Delete", #selector(NSText.delete(_:)), "", []))
        m.addItem(mi("Select All", #selector(NSResponder.selectAll(_:)), "a"))
        m.addItem(.separator())
        let surroundItem = NSMenuItem(title: "Surround Selection With", action: nil, keyEquivalent: "")
        surroundItem.submenu = surroundSelectionMenu(del)
        m.addItem(surroundItem)
        return wrap("Edit", m)
    }

    /// Ported from v1's "Surround Selection With" submenu (`Main.storyboard`) — same six items,
    /// same order. v1 ships no key equivalents for any of them (every item there has an empty
    /// `keyEquivalentModifierMask`), so none are added here either; each item dispatches through
    /// `AppContext.commands` by id (see `SurroundSelectionFeature`), same pattern as the Theme
    /// submenu above dispatching by `representedObject`.
    private static func surroundSelectionMenu(_ del: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "Surround Selection With")
        func item(_ title: String, _ commandID: String) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: #selector(AppDelegate.runSurroundCommand(_:)), keyEquivalent: "")
            i.target = del
            i.representedObject = commandID
            return i
        }
        m.addItem(item("Single Quotes", "edit.surround.singleQuotes"))
        m.addItem(item("Double Quotes", "edit.surround.doubleQuotes"))
        m.addItem(item("Parentheses", "edit.surround.parentheses"))
        m.addItem(item("Braces", "edit.surround.braces"))
        m.addItem(item("Brackets", "edit.surround.squareBrackets"))
        m.addItem(.separator())
        m.addItem(item("Custom…", "edit.surround.custom"))
        return m
    }

    /// The in-editor find UI covers everything this menu used to expose, so it no longer earns
    /// a visible top-level slot — but ⌘F/⌘G/⇧⌘G/⌘E/⌥⌘F must keep working. `isHidden` +
    /// `allowsKeyEquivalentWhenHidden` (macOS 14+) keeps every key equivalent live without
    /// showing the menu, instead of re-registering each shortcut through a separate mechanism.
    private static func findMenu() -> NSMenuItem {
        let m = NSMenu(title: "Find")
        m.addItem(mi("Find…", Selector(("performFindPanelAction:")), "f"))
        m.addItem(mi("Find Next", Selector(("findNext:")), "g"))
        m.addItem(mi("Find Previous", Selector(("findPrevious:")), "g", [.command, .shift]))
        m.addItem(mi("Use Selection for Find", Selector(("useSelectionForFind:")), "e"))
        m.addItem(mi("Find and Replace…", Selector(("performFindPanelAction:")), "f", [.command, .option]))
        let item = wrap("Find", m)
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        return item
    }

    private static func viewMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu(title: "View")
        m.addItem(mi("Toggle Line Numbers", Selector(("toggleLineNumbers:")), "", []))
        m.addItem(mi("Toggle Soft Wrap", #selector(EditorWindowController.toggleSoftWrap), "", []))
        let minimap = NSMenuItem(title: "Toggle Minimap", action: #selector(AppDelegate.toggleMinimap(_:)), keyEquivalent: "m")
        minimap.keyEquivalentModifierMask = [.command, .control]
        minimap.target = del
        m.addItem(minimap)
        let picture = NSMenuItem(title: "Show Picture / Hex", action: #selector(AppDelegate.togglePicture(_:)), keyEquivalent: "i")
        picture.keyEquivalentModifierMask = [.command, .control]
        picture.target = del
        m.addItem(picture)
        m.addItem(.separator())

        // Quick one-shortcut dark-mode switcher (⌃⌘D)
        let toggleDark = NSMenuItem(title: "Toggle Dark Mode", action: #selector(AppDelegate.toggleDarkMode(_:)), keyEquivalent: "d")
        toggleDark.keyEquivalentModifierMask = [.command, .control]
        toggleDark.target = del
        m.addItem(toggleDark)
        m.addItem(.separator())

        // Font submenu (moved here from the removed Format menu)
        let fontItem = NSMenuItem(title: "Font", action: nil, keyEquivalent: "")
        fontItem.submenu = fontMenu(del)
        m.addItem(fontItem)
        m.addItem(.separator())

        // Appearance submenu
        let appSub = NSMenu(title: "Appearance")
        let sysItem = NSMenuItem(title: "System", action: #selector(AppDelegate.setAppearanceSystem(_:)), keyEquivalent: "")
        sysItem.target = del
        let lightItem = NSMenuItem(title: "Light", action: #selector(AppDelegate.setAppearanceLight(_:)), keyEquivalent: "")
        lightItem.target = del
        let darkItem = NSMenuItem(title: "Dark", action: #selector(AppDelegate.setAppearanceDark(_:)), keyEquivalent: "")
        darkItem.target = del
        appSub.addItem(sysItem)
        appSub.addItem(lightItem)
        appSub.addItem(darkItem)
        let appItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        appItem.submenu = appSub
        m.addItem(appItem)
        m.addItem(.separator())

        // Theme submenu — one item per variant, grouped by family with section headers.
        let themeSub = NSMenu(title: "Theme")
        let currentName = UserDefaults.standard.string(forKey: "theme.current.name") ?? ""
        var lastFamily = ""
        for variant in ThemeStore.shared.variants {
            // Family = everything before " — " (e.g. "Black Magic Forest")
            let family = variant.name.components(separatedBy: " — ").first ?? variant.name
            if family != lastFamily {
                if lastFamily != "" { themeSub.addItem(.separator()) }
                let header = NSMenuItem(title: family, action: nil, keyEquivalent: "")
                header.isEnabled = false
                themeSub.addItem(header)
                lastFamily = family
            }
            // Short label = variant after " — " (e.g. "Witch Hour")
            let shortTitle = variant.name.components(separatedBy: " — ").last ?? variant.name
            let it = NSMenuItem(title: shortTitle, action: #selector(AppDelegate.applyTheme(_:)), keyEquivalent: "")
            it.target = del
            it.representedObject = variant.name
            it.indentationLevel = 1
            it.state = (variant.name == currentName) ? .on : .off
            themeSub.addItem(it)
        }
        themeSub.addItem(.separator())
        let cycleIt = NSMenuItem(title: "Next Theme", action: #selector(AppDelegate.cycleTheme(_:)), keyEquivalent: "t")
        cycleIt.keyEquivalentModifierMask = [.command, .control]
        cycleIt.target = del
        themeSub.addItem(cycleIt)
        let themeItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        themeItem.submenu = themeSub
        m.addItem(themeItem)
        m.addItem(.separator())

        let palItem = NSMenuItem(title: "Command Palette…", action: #selector(AppDelegate.togglePalette(_:)), keyEquivalent: "p")
        palItem.keyEquivalentModifierMask = [.command]
        palItem.target = del
        m.addItem(palItem)
        m.addItem(.separator())
        m.addItem(mi("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return wrap("View", m)
    }

    /// Favorites — pinned files (⌘B to toggle the front document), listed live below.
    /// Same model as the legacy app's status-bar favorites (FavoritesStore).
    private static func favoritesMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu(title: "Favorites")
        m.delegate = del            // AppDelegate.menuNeedsUpdate populates it on open
        m.autoenablesItems = false
        return wrap("Favorites", m)
    }

    private static func windowMenu(_ del: AppDelegate) -> NSMenuItem {
        let m = NSMenu(title: "Window")
        NSApp.windowsMenu = m
        m.addItem(mi("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        m.addItem(mi("Zoom", #selector(NSWindow.performZoom(_:)), "", []))
        m.addItem(.separator())
        // Pin on Top — float this window above other apps (⌃⌘P). State shown via validateMenuItem.
        let pin = NSMenuItem(title: "Keep Window on Top", action: #selector(AppDelegate.togglePinOnTop(_:)), keyEquivalent: "p")
        pin.keyEquivalentModifierMask = [.command, .control]
        pin.target = del
        m.addItem(pin)
        m.addItem(.separator())
        m.addItem(mi("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), "", []))
        return wrap("Window", m)
    }

    private static func helpMenu() -> NSMenuItem {
        let m = NSMenu(title: "Help")
        NSApp.helpMenu = m
        m.addItem(mi("CodeDraft Help", Selector(("showHelp:")), "?"))
        return wrap("Help", m)
    }

    private static func fontMenu(_ del: AppDelegate) -> NSMenu {
        let fontSub = NSMenu(title: "Font")

        let bigger = NSMenuItem(title: "Bigger", action: #selector(AppDelegate.increaseEditorFont(_:)), keyEquivalent: "+")
        bigger.keyEquivalentModifierMask = [.command]; bigger.target = del
        let smaller = NSMenuItem(title: "Smaller", action: #selector(AppDelegate.decreaseEditorFont(_:)), keyEquivalent: "-")
        smaller.keyEquivalentModifierMask = [.command]; smaller.target = del
        let reset = NSMenuItem(title: "Default Size", action: #selector(AppDelegate.resetEditorFont(_:)), keyEquivalent: "0")
        reset.keyEquivalentModifierMask = [.command]; reset.target = del
        fontSub.addItem(bigger); fontSub.addItem(smaller); fontSub.addItem(reset)
        fontSub.addItem(.separator())

        // Each family item is checked against the *live* current family so the checkmark
        // reflects reality even though the whole menu is only rebuilt after a font change
        // (applyEditorFontToAll swaps in a fresh NSApp.mainMenu, it doesn't mutate this one).
        let curFam = EditorFontStore.currentFamily()
        for fam in EditorFontStore.monospacedFamilies() {
            let it = NSMenuItem(title: fam, action: #selector(AppDelegate.setEditorFontFamily(_:)), keyEquivalent: "")
            it.target = del
            it.representedObject = fam
            it.state = (fam == curFam) ? .on : .off
            // Explicit .labelColor is required: an attributedTitle with no foreground color
            // defaults to black, which is invisible against a dark-mode menu — looked like the
            // whole submenu did nothing when it was actually just unreadable.
            it.attributedTitle = NSAttributedString(
                string: fam,
                attributes: [.font: EditorFontStore.font(family: fam, size: 13), .foregroundColor: NSColor.labelColor])
            fontSub.addItem(it)
        }

        // Curated fonts the user hasn't downloaded yet still show up here — greyed-out-by-icon,
        // not hidden — so picking one triggers a scoped background download + apply instead of
        // requiring a detour through "Download More Fonts…" first.
        let installedFamilies = Set(EditorFontStore.monospacedFamilies())
        let downloadable = FontInstaller.catalog.filter { !installedFamilies.contains($0.name) }
        if !downloadable.isEmpty {
            fontSub.addItem(.separator())
            for entry in downloadable {
                let it = NSMenuItem(
                    title: "\(entry.name) (Download)",
                    action: #selector(AppDelegate.downloadAndApplyFont(_:)),
                    keyEquivalent: "")
                it.target = del
                it.representedObject = entry
                it.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "Download")
                fontSub.addItem(it)
            }
        }

        fontSub.addItem(.separator())
        let download = NSMenuItem(title: "Download More Fonts…", action: #selector(AppDelegate.downloadMoreFonts(_:)), keyEquivalent: "")
        download.target = del
        fontSub.addItem(download)
        return fontSub
    }

    private static func mi(_ t: String, _ sel: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        return i
    }

    private static func wrap(_ t: String, _ sub: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.submenu = sub
        return i
    }
}
