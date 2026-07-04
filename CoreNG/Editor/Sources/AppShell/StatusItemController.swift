import AppKit
import HostKit
import Features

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
        m.addItem(.separator())
        let frontURL = NSApp.keyWindow?.representedURL
        let isFav = frontURL.map { FavoritesStore.shared.contains(url: $0) } ?? false
        let toggleFav = NSMenuItem(title: isFav ? "Remove from Favorites" : "Add to Favorites",
                                    action: #selector(toggleFavorite), keyEquivalent: "")
        toggleFav.target = self
        toggleFav.isEnabled = (frontURL != nil)
        m.addItem(toggleFav)

        let favURLs = coordinator.recents.favoriteURLs()
        if !favURLs.isEmpty {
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
    @objc private func menuAbout() { AppDelegate.shared?.showAboutPanel(nil) }
    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { coordinator.open(url: url) }
    }
    @objc private func clearRecents() { coordinator.recents.clearRecents() }
    @objc private func toggleFavorite() {
        guard let url = NSApp.keyWindow?.representedURL else { return }
        FavoritesStore.shared.toggle(url: url)
    }

    private func mi(_ t: String, _ sel: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        return i
    }
}

// MARK: - Menu bar icon (C + dot matrix, template, no background)

private extension StatusItemController {

    /// Draws the CodeDraft logo mark — the open "C" + dot matrix, the same mark as the app
    /// icon — as a monochrome template NSImage. isTemplate=true lets macOS invert it
    /// automatically on dark/light menu bars. Coordinates match `PRP/assets/StatusBarLogo.svg`
    /// (viewBox 160 235 975 680).
    static func makeMenuBarIcon() -> NSImage {
        // SVG viewBox: origin (160, 235), size 975 × 680, y-axis points DOWN.
        // NSView: y-axis points UP. The mark is wider than tall, so scale by HEIGHT (fill the
        // bar's vertical space) and let the image be as wide as the mark needs — a taller read
        // than a square canvas, which would leave the mark short.
        let srcX: CGFloat = 160, srcY: CGFloat = 235
        let srcW: CGFloat = 975, srcH: CGFloat = 680
        let barH: CGFloat = 18            // menu-bar icon height
        let vpad: CGFloat = 2.0           // vertical breathing room (top & bottom)
        let hpad: CGFloat = 1.0           // horizontal breathing room (each side)
        let scale = (barH - 2 * vpad) / srcH
        let imageW = srcW * scale + 2 * hpad

        let image = NSImage(size: NSSize(width: imageW, height: barH))
        image.lockFocus()
        defer { image.unlockFocus() }

        // Convert an SVG point to its NSView equivalent (hpad left, vpad bottom).
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: (x - srcX) * scale + hpad,
                    y: barH - (y - srcY) * scale - vpad)
        }

        NSColor.black.setFill()
        NSColor.black.setStroke()

        // --- C shape: two horizontal arms joined by a vertical segment, inner corners r=135 ---
        let cPath = NSBezierPath()
        cPath.lineWidth    = 195 * scale
        cPath.lineCapStyle = .round
        cPath.lineJoinStyle = .round

        cPath.move(to: p(477.5, 347.5))
        cPath.line(to: p(407.5, 347.5))
        cPath.appendArc(from: p(272.5, 347.5), to: p(272.5, 482.5), radius: 135 * scale)
        cPath.line(to: p(272.5, 667.5))
        cPath.appendArc(from: p(272.5, 802.5), to: p(407.5, 802.5), radius: 135 * scale)
        cPath.line(to: p(477.5, 802.5))

        cPath.stroke()

        // --- dot matrix (7 rounded rectangles): (x, y, w, h, cornerRadius), y down ---
        let dots: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (625, 258, 130, 130, 40),   // top-left
            (815, 258, 130, 130, 40),   // top-right
            (625, 505, 130, 130, 40),   // mid-left
            (815, 505, 130, 130, 40),   // mid-right
            (1010, 515, 110, 110, 34),  // mid-trailing (smaller)
            (625, 752, 130, 130, 40),   // bottom-left
            (815, 752, 130, 130, 40),   // bottom-right
        ]
        for (x, y, w, h, rx) in dots {
            let origin = p(x, y + h)   // SVG rect top-left → NSView bottom-left
            let rect = NSRect(origin: origin, size: NSSize(width: w * scale, height: h * scale))
            NSBezierPath(roundedRect: rect, xRadius: rx * scale, yRadius: rx * scale).fill()
        }

        image.isTemplate = true
        return image
    }
}
