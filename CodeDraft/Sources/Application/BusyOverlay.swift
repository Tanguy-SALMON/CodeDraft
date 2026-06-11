//
//  BusyOverlay.swift
//
//  CodeDraft
//
//  A floating HUD ("Opening…" + spinner) shown while the app is busy with a long operation,
//  so a slow open (large file, binary/Office extraction) is visibly indicated wherever the
//  user is looking — not just on the menu-bar icon.
//

import AppKit

@MainActor final class BusyOverlay {

    static let shared = BusyOverlay()

    private var panel: NSPanel?
    private var showWork: DispatchWorkItem?


    private init() { }


    /// Shows the HUD after a short delay while busy (so quick opens never flicker it),
    /// and hides it immediately once idle.
    func setBusy(_ busy: Bool) {

        self.showWork?.cancel()

        guard busy else { return self.hide() }

        let work = DispatchWorkItem { [weak self] in self?.show() }
        self.showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }


    // MARK: Private Methods

    private func show() {

        let panel = self.panel ?? self.makePanel()
        self.panel = panel

        // center on the screen under the pointer, falling back to the main screen
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let screen {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - panel.frame.width / 2,
                                         y: screen.frame.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
    }


    private func hide() {

        self.panel?.orderOut(nil)
    }


    private func makePanel() -> NSPanel {

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 168, height: 104),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true

        let effect = NSVisualEffectView(frame: panel.contentLayoutRect)
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.startAnimation(nil)
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: String(localized: "Opening…"))
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [spinner, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
        ])

        return panel
    }
}
