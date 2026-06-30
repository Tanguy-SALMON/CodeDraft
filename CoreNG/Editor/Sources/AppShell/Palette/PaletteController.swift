import AppKit
import os
import HostKit

private enum PaletteSignpost {
    static let enabled = ProcessInfo.processInfo.environment["EDITOR_PROFILE"] != nil
    static let log = OSLog(subsystem: "TextCore", category: "palette")
    @inline(__always) static func event(_ name: StaticString) {
        guard enabled else { return }
        os_signpost(.event, log: log, name: name)
    }
    @inline(__always) static func begin(_ name: StaticString) -> OSSignpostID {
        guard enabled else { return OSSignpostID.invalid }
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        return id
    }
    @inline(__always) static func end(_ name: StaticString, id: OSSignpostID) {
        guard enabled else { return }
        os_signpost(.end, log: log, name: name, signpostID: id)
    }
}

@MainActor
final class PaletteController {
    static let shared = PaletteController()

    private var model: PaletteModel?
    private var panel: PalettePanel?

    private init() {}

    func prepare(openCoordinator: OpenCoordinator, registry: HostKit.CommandRegistry) {
        let m = PaletteModel(
            registry: registry,
            fileSource: RecentFilesSource(recents: {
                UserDefaults.standard.data(forKey: "com.textcore.recents")
                    .flatMap { try? JSONDecoder().decode([String].self, from: $0) }
                    .map { $0.compactMap { URL(fileURLWithPath: $0) } } ?? []
            })
        )
        m.onRun = { [weak self] in self?.hide() }
        m.openFile = { [weak openCoordinator] url in openCoordinator?.open(url: url) }
        let p = PalettePanel(model: m)
        p.onEscape = { [weak self] in self?.hide() }
        model = m
        panel = p
    }

    func toggle() {
        guard let p = panel else {
            Log.palette.error("toggle() called but panel is nil (prepare() never ran?)")
            return
        }
        Log.palette.info("toggle() panel.isVisible=\(p.isVisible, privacy: .public) → \(p.isVisible ? "hide" : "show", privacy: .public)")
        p.isVisible ? hide() : show()
    }

    func show() {
        guard let p = panel else { return }
        let spid = PaletteSignpost.begin("palette-summon")
        model?.reset()
        if let scr = NSApp.keyWindow?.screen ?? NSScreen.main {
            let f = scr.visibleFrame
            let x = f.midX - p.frame.width / 2
            let y = f.maxY - f.height * 0.22 - p.frame.height
            p.setFrameOrigin(NSPoint(x: x, y: y))
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            p.orderFrontRegardless()
        } else {
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 1
            }
        }
        p.makeKey()
        p.makeFirstResponder(p.contentView)
        Log.palette.info("show() done: visible=\(p.isVisible, privacy: .public) frame=\(NSStringFromRect(p.frame), privacy: .public) alpha=\(p.alphaValue, privacy: .public)")
        PaletteSignpost.end("palette-summon", id: spid)
        PaletteSignpost.event("palette-visible")
    }

    func hide() {
        panel?.orderOut(nil)
        model?.reset()
    }
}
