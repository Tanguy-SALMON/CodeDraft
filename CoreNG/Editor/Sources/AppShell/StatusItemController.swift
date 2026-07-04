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
        // Without an autosaveName, macOS has no identity to remember this item's slot by, so its
        // position can drift (or seem to vanish) relative to other menu-bar extras between
        // launches. A stable name pins it to one spot, matching the legacy app's behavior.
        statusItem.autosaveName = "com.codedraft.CodeDraft.statusItem"
        guard let b = statusItem.button else { return }
        b.image = StatusItemController.makeMenuBarIcon()
        b.toolTip = "CodeDraft — drop a file to open it, or a folder for project mode"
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
        m.addItem(mi("Open Command Palette", #selector(menuPalette), "p", [.command]))

        // Favorites — inline, no submenu
        let favURLs = coordinator.recents.favoriteURLs()
        if !favURLs.isEmpty {
            m.addItem(.separator())
            let favHeader = NSMenuItem(title: "Favorites", action: nil, keyEquivalent: "")
            favHeader.isEnabled = false
            m.addItem(favHeader)
            for url in favURLs {
                let it = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = url
                it.image = NSWorkspace.shared.icon(forFile: url.path)
                it.image?.size = NSSize(width: 16, height: 16)
                if !coordinator.recents.isOnDisk(url) { it.isEnabled = false }
                m.addItem(it)
            }
        }

        // Recent Files — inline, no submenu
        let recentURLs = coordinator.recents.recentURLs()
        if !recentURLs.isEmpty {
            m.addItem(.separator())
            let recHeader = NSMenuItem(title: "Recent Files", action: nil, keyEquivalent: "")
            recHeader.isEnabled = false
            m.addItem(recHeader)
            for url in recentURLs.prefix(12) {
                let it = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = url
                it.image = NSWorkspace.shared.icon(forFile: url.path)
                it.image?.size = NSSize(width: 16, height: 16)
                if !coordinator.recents.isOnDisk(url) { it.isEnabled = false }
                m.addItem(it)
            }
            let clear = NSMenuItem(title: "Clear Recents", action: #selector(clearRecents), keyEquivalent: "")
            clear.target = self
            m.addItem(clear)
        }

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
        m.addItem(mi("About CodeDraft", #selector(menuAbout), "", []))
        m.addItem(.separator())
        let q = NSMenuItem(title: "Quit CodeDraft", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        q.target = NSApp
        m.addItem(q)
        return m
    }

    @objc private func runStatusItem(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? (@MainActor () -> Void) {
            action()
        }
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

// MARK: - Menu bar icon (C + dot matrix, template, no background)

private extension StatusItemController {

    /// Draws the CodeDraft logo mark — the "{…}" dot matrix (braces + three dots), the same
    /// glyph as the app icon minus the isolated echo dot — as a monochrome template NSImage.
    /// isTemplate=true lets macOS invert it automatically on dark/light menu bars. The pattern
    /// is vertically and horizontally symmetric, so no coordinate flip is needed.
    static func makeMenuBarIcon() -> NSImage {
        let pt: CGFloat = 18
        let image = NSImage(size: NSSize(width: pt, height: pt))
        image.lockFocus()
        defer { image.unlockFocus() }

        NSColor.black.setFill()

        // 9×7 rounded-square dot matrix. '#' = brace, '*' = middle dot — both filled
        // (menu-bar icons are monochrome). '.'/' ' = empty.
        let glyph = [
            ".##...##.",
            ".#.....#.",
            ".#.....#.",
            "#..***..#",
            ".#.....#.",
            ".#.....#.",
            ".##...##.",
        ]
        let cols = 9, rows = glyph.count
        let pad: CGFloat = 1.0
        let gapRatio: CGFloat = 0.5   // gap = half a dot, matching the app icon's proportions
        let avail = pt - 2 * pad
        // width = cols·d + (cols-1)·gap, with gap = gapRatio·d  →  solve for d, then fit.
        let d = avail / (CGFloat(cols) + CGFloat(cols - 1) * gapRatio)
        let gap = d * gapRatio
        let gw = CGFloat(cols) * d + CGFloat(cols - 1) * gap
        let gh = CGFloat(rows) * d + CGFloat(rows - 1) * gap
        let x0 = (pt - gw) / 2
        let y0 = (pt - gh) / 2
        for (r, line) in glyph.enumerated() {
            let chars = Array(line)
            for c in 0..<cols {
                let ch = c < chars.count ? chars[c] : " "
                guard ch == "#" || ch == "*" else { continue }
                let x = x0 + CGFloat(c) * (d + gap)
                let y = y0 + CGFloat(r) * (d + gap)
                let rect = NSRect(x: x, y: y, width: d, height: d)
                NSBezierPath(roundedRect: rect, xRadius: d * 0.32, yRadius: d * 0.32).fill()
            }
        }

        image.isTemplate = true
        return image
    }
}
