import AppKit
import HostKit
import SwiftUI

/// Borderless floating panel that can still become key (so the search field accepts typing).
private final class FloatingSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosts the two-pane `DraftSearchView` in a Spotlight-style floating window, routes keyboard
/// navigation (↑ ↓ ⏎ ⎋) to the model, and springs the window between its compact and
/// preview sizes as results appear. The window is sized explicitly — an `NSHostingView`'s
/// intrinsic size will not drive a free-floating panel.
@MainActor
final class DraftSearchPanelController: NSObject {

    private var panel: FloatingSearchPanel?
    private var keyMonitor: Any?
    private let model: DraftSearchModel
    private var previewVisible = false

    /// Compact (search only) and expanded (with preview) window sizes. Each is clamped to
    /// 94 % of the visible screen at apply time.
    private let compactSize = NSSize(width: 680, height: 460)
    private let previewSize = NSSize(width: 1320, height: 880)

    init(store: DraftStore, themeProvider: ThemeProviding?, openURL: @escaping @MainActor (URL) -> Void) {
        self.model = DraftSearchModel(store: store, themeProvider: themeProvider)
        super.init()
        self.model.onOpen = openURL
        self.model.onClose = { [weak self] in self?.hide() }
    }

    func toggle() { panel == nil ? show() : hide() }

    func show() {
        let panel = makePanel()
        self.panel = panel
        previewVisible = false
        installKeyMonitor()
        positionInitially(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        // The search field takes first responder via the view's @FocusState onAppear.
    }

    func hide() {
        removeKeyMonitor()
        model.deactivate()
        panel?.orderOut(nil)
        panel = nil
        model.input = ""
    }

    // MARK: Building

    private func makePanel() -> FloatingSearchPanel {
        let panel = FloatingSearchPanel(
            contentRect: NSRect(origin: .zero, size: compactSize),
            styleMask: [.borderless, .titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.animationBehavior = .utilityWindow
        panel.delegate = self

        let root = DraftSearchView(model: model) { [weak self] visible in
            self?.setPreviewVisible(visible)
        }
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: compactSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setContentSize(compactSize)
        return panel
    }

    // MARK: Sizing

    /// The target content size for a given preview state, clamped to 94 % of the visible screen.
    private func targetSize(previewVisible: Bool) -> NSSize {
        var size = previewVisible ? previewSize : compactSize
        if let visible = (panel?.screen ?? NSScreen.main)?.visibleFrame {
            size.width = min(size.width, visible.width * 0.94)
            size.height = min(size.height, visible.height * 0.94)
        }
        return size
    }

    /// A frame of `size` centered on `panel`'s current center, kept fully on-screen.
    private func centeredFrame(size: NSSize) -> NSRect {
        guard let panel else { return NSRect(origin: .zero, size: size) }
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        var origin = NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        return NSRect(origin: origin, size: size)
    }

    /// Springs the window between compact and preview sizes, symmetrically around its center.
    private func setPreviewVisible(_ visible: Bool) {
        guard let panel, visible != previewVisible else { return }
        previewVisible = visible
        let frame = centeredFrame(size: targetSize(previewVisible: visible))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.36
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// Places the compact panel centered horizontally in the upper third, Spotlight-style.
    private func positionInitially(_ panel: NSPanel) {
        let size = targetSize(previewVisible: false)
        guard let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else {
            panel.center(); return
        }
        let x = visible.midX - size.width / 2
        let y = visible.maxY - size.height - visible.height * 0.18
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: false)
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel != nil else { return event }
            switch event.keyCode {
            case 125: self.model.moveSelection(down: true); return nil   // ↓
            case 126: self.model.moveSelection(down: false); return nil  // ↑
            case 36, 76: self.model.activateSelection(); return nil       // ⏎ / numpad ⏎
            case 53: self.model.cancel(); return nil                      // ⎋
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

// MARK: - NSWindowDelegate

extension DraftSearchPanelController: NSWindowDelegate {

    /// Dismiss when focus leaves the panel (click-away / another window becomes key), keeping
    /// the controller's open/closed state consistent so the next ⌘⇧K re-opens rather than toggles.
    func windowDidResignKey(_ notification: Notification) {
        guard panel != nil else { return }
        hide()
    }
}
