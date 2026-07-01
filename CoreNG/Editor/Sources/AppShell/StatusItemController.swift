import AppKit
import HostKit

@MainActor
final class StatusItemController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let coordinator: OpenCoordinator
    private let appContext: AppContext
    private let dropView = StatusDropView()

    init(coordinator: OpenCoordinator, appContext: AppContext) {
        self.coordinator = coordinator
        self.appContext = appContext
        super.init()
        guard let b = statusItem.button else { return }
        // Use the real dock icon (app-icon.png) instead of a generic SF Symbol.
        // Copy + resize so the original shared instance stays untouched.
        let icon = NSApp.applicationIconImage.copy() as! NSImage
        icon.size = NSSize(width: 18, height: 18)
        b.image = icon
        b.target = self
        b.action = #selector(clicked)
        b.sendAction(on: [.leftMouseUp])
        dropView.frame = b.bounds
        dropView.autoresizingMask = [.width, .height]
        dropView.onDropURLs = { [weak coordinator] urls in
            Task { @MainActor in urls.forEach { coordinator?.open(url: $0) } }
        }
        b.addSubview(dropView)
        b.registerForDraggedTypes([.fileURL])
    }

    @objc private func clicked() {
        guard let b = statusItem.button else { return }
        let menu = buildMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(mi("New Document", #selector(menuNew), "n"))
        m.addItem(mi("Open…", #selector(menuOpen), "o"))
        m.addItem(mi("Open Command Palette", #selector(menuPalette), "p", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(recentsItem())
        m.addItem(favoritesItem())

        // HostKit status sections
        let sections = appContext.status.allSections()
        if !sections.isEmpty {
            m.addItem(.separator())
            for section in sections {
                let sectionHeader = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
                sectionHeader.isEnabled = false
                m.addItem(sectionHeader)
                for item in section.items {
                    let mi = NSMenuItem(title: item.label, action: #selector(runStatusItem(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = item.action as AnyObject
                    if let sym = item.symbolName {
                        mi.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)
                        mi.image?.size = NSSize(width: 16, height: 16)
                    }
                    m.addItem(mi)
                }
            }
        }

        m.addItem(.separator())
        m.addItem(mi("About TextCore", #selector(menuAbout), "", []))
        m.addItem(.separator())
        let q = NSMenuItem(title: "Quit TextCore", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        q.target = NSApp
        m.addItem(q)
        return m
    }

    @objc private func runStatusItem(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? (@MainActor () -> Void) {
            action()
        }
    }

    private func recentsItem() -> NSMenuItem {
        let urls = coordinator.recents.recentURLs()
        let wrapper = NSMenuItem(title: "Recent Files", action: nil, keyEquivalent: "")
        if urls.isEmpty {
            let sub = NSMenu(title: "Recent Files")
            let i = NSMenuItem(title: "No Recent Files", action: nil, keyEquivalent: "")
            i.isEnabled = false
            sub.addItem(i)
            wrapper.submenu = sub
            return wrapper
        }
        let sub = NSMenu(title: "Recent Files")
        for url in urls.prefix(15) {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = NSWorkspace.shared.icon(forFile: url.path)
            item.image?.size = NSSize(width: 16, height: 16)
            if !coordinator.recents.isOnDisk(url) { item.isEnabled = false }
            sub.addItem(item)
        }
        sub.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecents), keyEquivalent: "")
        clear.target = self
        sub.addItem(clear)
        wrapper.submenu = sub
        return wrapper
    }

    private func favoritesItem() -> NSMenuItem {
        let urls = coordinator.recents.favoriteURLs()
        let wrapper = NSMenuItem(title: "Favorites", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "Favorites")
        if urls.isEmpty {
            let i = NSMenuItem(title: "No Favorites", action: nil, keyEquivalent: "")
            i.isEnabled = false
            sub.addItem(i)
        } else {
            for url in urls {
                let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                item.image = NSWorkspace.shared.icon(forFile: url.path)
                item.image?.size = NSSize(width: 16, height: 16)
                if !coordinator.recents.isOnDisk(url) { item.isEnabled = false }
                sub.addItem(item)
            }
            sub.addItem(.separator())
        }
        let manage = NSMenuItem(title: "Manage Favorites…", action: nil, keyEquivalent: "")
        sub.addItem(manage)
        wrapper.submenu = sub
        return wrapper
    }

    @objc private func menuNew() { coordinator.newDocument() }
    @objc private func menuOpen() { coordinator.runOpenPanel() }
    @objc private func menuPalette() { PaletteController.shared.toggle() }
    @objc private func menuAbout() { NSApp.orderFrontStandardAboutPanel(nil) }
    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { coordinator.open(url: url) }
    }
    @objc private func clearRecents() { coordinator.recents.clearRecents() }

    private func mi(_ t: String, _ sel: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        return i
    }
}
