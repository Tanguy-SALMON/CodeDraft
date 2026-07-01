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
        b.image = StatusItemController.makeMenuBarIcon()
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

// MARK: - Menu bar icon (C + dot matrix, template, no background)

private extension StatusItemController {

    /// Draws the CodeDraft logo mark — chunky C + 7-dot matrix — as a monochrome
    /// template NSImage. isTemplate=true lets macOS invert it automatically on dark/light
    /// menu bars. Coordinates match `PRP/assets/StatusBarLogo.svg` (viewBox 160 235 975 680).
    static func makeMenuBarIcon() -> NSImage {
        let pt: CGFloat = 18
        let image = NSImage(size: NSSize(width: pt, height: pt))
        image.lockFocus()
        defer { image.unlockFocus() }

        // --- coordinate transform: SVG → NSView ---
        // SVG viewBox: origin (160, 235), size 975 × 680, y-axis points DOWN.
        // NSView: y-axis points UP. We scale to fit with 1.5 pt padding each side.
        let srcX: CGFloat = 160, srcY: CGFloat = 235
        let srcW: CGFloat = 975, srcH: CGFloat = 680
        let pad: CGFloat = 1.5
        let avail = pt - 2 * pad
        let scale = min(avail / srcW, avail / srcH)
        let rendW = srcW * scale, rendH = srcH * scale
        let offX = pad + (avail - rendW) / 2
        let offY = pad + (avail - rendH) / 2

        // Convert an SVG point to its NSView equivalent.
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: (x - srcX) * scale + offX,
                    y: pt - (y - srcY) * scale - offY)
        }

        NSColor.black.setFill()
        NSColor.black.setStroke()

        // --- C shape ---
        // Stroked open path: two horizontal arms joined by a vertical segment,
        // each inner corner rounded with radius 135 (in SVG units).
        let cPath = NSBezierPath()
        cPath.lineWidth    = 195 * scale
        cPath.lineCapStyle = .round
        cPath.lineJoinStyle = .round

        cPath.move(to: p(477.5, 347.5))
        cPath.line(to: p(407.5, 347.5))
        // Top-left inner corner: tangent from the horizontal arm to the vertical arm.
        cPath.appendArc(from: p(272.5, 347.5), to: p(272.5, 482.5), radius: 135 * scale)
        cPath.line(to: p(272.5, 667.5))
        // Bottom-left inner corner: tangent from the vertical arm to the bottom arm.
        cPath.appendArc(from: p(272.5, 802.5), to: p(407.5, 802.5), radius: 135 * scale)
        cPath.line(to: p(477.5, 802.5))

        cPath.stroke()

        // --- dot matrix (7 rounded rectangles) ---
        // SVG tuples: (x, y, w, h, cornerRadius) — y increases downward in SVG.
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
            // NSRect origin is bottom-left; SVG rect top-left (x,y) → NSView bottom-left = p(x, y+h)
            let origin = p(x, y + h)
            let rect = NSRect(origin: origin, size: NSSize(width: w * scale, height: h * scale))
            NSBezierPath(roundedRect: rect, xRadius: rx * scale, yRadius: rx * scale).fill()
        }

        image.isTemplate = true
        return image
    }
}
