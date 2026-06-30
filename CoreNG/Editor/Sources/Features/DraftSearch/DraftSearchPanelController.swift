import AppKit
import SwiftUI
import HostKit

/// Borderless floating panel that can still become key (so the search field accepts typing).
private final class FloatingSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosts the SwiftUI `DraftSearchPanel` in a Spotlight-style floating window and routes
/// keyboard navigation (↑ ↓ ⏎ ⎋) to the view model. The window is sized explicitly — an
/// `NSHostingView`'s intrinsic size will not drive a free-floating panel.
@MainActor
final class DraftSearchPanelController {

    private var panel: FloatingSearchPanel?
    private var keyMonitor: Any?
    private let model: DraftSearchViewModel

    private let size = NSSize(width: 620, height: 420)

    init(store: DraftStore, openURL: @escaping @MainActor (URL) -> Void) {
        self.model = DraftSearchViewModel(store: store)
        self.model.onOpen = openURL
        self.model.onClose = { [weak self] in self?.hide() }
    }

    func toggle() {
        panel == nil ? show() : hide()
    }

    func show() {
        let panel = makePanel()
        self.panel = panel
        installKeyMonitor()
        position(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.reload()
        Log.drafts.info("search panel show(): visible=\(panel.isVisible, privacy: .public) frame=\(NSStringFromRect(panel.frame), privacy: .public) key=\(panel.isKeyWindow, privacy: .public)")
    }

    func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
        panel = nil
        model.query = ""
    }

    // MARK: Building

    private func makePanel() -> FloatingSearchPanel {
        let panel = FloatingSearchPanel(
            contentRect: NSRect(origin: .zero, size: size),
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

        let host = NSHostingView(rootView: DraftSearchPanel(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setContentSize(size)
        return panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { panel.center(); return }
        let visible = screen.visibleFrame
        let x = visible.midX - size.width / 2
        // Sit in the upper third, Spotlight-style.
        let y = visible.maxY - size.height - visible.height * 0.18
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel != nil else { return event }
            switch event.keyCode {
            case 125: self.model.moveSelection(1); return nil   // ↓
            case 126: self.model.moveSelection(-1); return nil  // ↑
            case 36, 76: self.model.activateSelection(); return nil  // ⏎ / numpad ⏎
            case 53: self.model.cancel(); return nil            // ⎋
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
