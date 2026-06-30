import AppKit
import SwiftUI
import Carbon.HIToolbox

final class PalettePanel: NSPanel {
    private let model: PaletteModel
    var onEscape: () -> Void = {}

    init(model: PaletteModel) {
        self.model = model
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.nonactivatingPanel, .hudWindow, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .utilityWindow

        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach {
            standardWindowButton($0)?.isHidden = true
        }

        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 12
        fx.layer?.masksToBounds = true

        let host = NSHostingView(rootView: PaletteView(model: model))
        host.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: fx.topAnchor),
            host.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
        ])
        contentView = fx
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with e: NSEvent) {
        switch Int(e.keyCode) {
        case kVK_DownArrow:  model.moveSelection(+1)
        case kVK_UpArrow:    model.moveSelection(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.runSelected()
        case kVK_Escape:     onEscape()
        default:             super.keyDown(with: e)
        }
    }

    override func cancelOperation(_ s: Any?) { onEscape() }
}
