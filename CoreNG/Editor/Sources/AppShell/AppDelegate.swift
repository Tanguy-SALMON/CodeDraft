import AppKit
import HostKit
import Features
import RenderKit
import HighlightKit

// Persisted appearance preference keys.
private let kAppearancePref = "TextCoreAppearance"   // "system" | "light" | "dark"

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    static var launchMillis: Double?   // process start → editor ready, shown in the status strip

    // AppContext built once at launch — single source for commands, routing, theme, status
    let appContext = AppContext(
        commands: HostKit.CommandRegistry(),
        openRouter: OpenRouter(),
        theme: ThemeProvider(),
        status: StatusContributions()
    )

    let openCoordinator = OpenCoordinator()
    private var statusController: StatusItemController!

    override init() {
        super.init()
    }

    func applicationWillFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        // Regular app: Dock icon + visible window on launch. Set EDITOR_MENUBAR_AGENT=1
        // for the PRP-08 accessory (menu-bar-only, no Dock icon, light idle) mode.
        let agent = ProcessInfo.processInfo.environment["EDITOR_MENUBAR_AGENT"] == "1"
        NSApp.setActivationPolicy(agent ? .accessory : .regular)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        openCoordinator.appContext = appContext
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)
        statusController = StatusItemController(coordinator: openCoordinator, appContext: appContext)
        PaletteController.shared.prepare(openCoordinator: openCoordinator, registry: appContext.commands)
        registerBuiltInCommands()
        checkAutosaveRecovery()
        // Ported CodeDraft features attach to the HostKit seams here — the only app-level touch point.
        FeatureBootstrap.registerAll(
            appContext,
            services: FeatureServices(openURL: { [openCoordinator] url in openCoordinator.open(url: url) })
        )
        DemoAddon.bootstrapIfEnabled(appContext: appContext, openCoordinator: openCoordinator)
        // Restore appearance preference.
        restoreAppearance()
        // Open a window on launch (unless menu-bar-agent mode) so the app is visible.
        if ProcessInfo.processInfo.environment["EDITOR_MENUBAR_AGENT"] != "1" {
            openCoordinator.newDocument()
            NSApp.activate(ignoringOtherApps: true)
        }
        AppDelegate.launchMillis = (ProcessInfo.processInfo.systemUptime - appProcessStart) * 1000
        if ProcessInfo.processInfo.environment["EDITOR_SELFTEST"] == "1" {
            runSelfTest()
        }
        if ProcessInfo.processInfo.environment["EDITOR_SELFTEST_DARK"] == "1" {
            runDarkSelfTest()
        }
        if ProcessInfo.processInfo.environment["EDITOR_RENDER_PNG"] == "1" {
            renderToPNG()
        }
    }

    private func renderToPNG() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard let wc = openCoordinator.controllers.first, let w = wc.window, let root = w.contentView else {
                fputs("RENDER ERROR: no window\n", stderr); exit(1)
            }
            w.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 700), display: true)
            let dark = ProcessInfo.processInfo.environment["EDITOR_RENDER_DARK"] == "1"
            if dark { NSApp.appearance = NSAppearance(named: .darkAqua) }
            if ProcessInfo.processInfo.environment["EDITOR_RENDER_PANELS"] == "1" {
                wc.toggleLeftPanel(nil); wc.toggleRightPanel(nil)
            }
            w.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(700))
            let view = root
            let pdf = view.dataWithPDF(inside: view.bounds)
            try? pdf.write(to: URL(fileURLWithPath: "/tmp/textcore_render.pdf"))
            fputs("RENDER ok pdf \(pdf.count) bytes\n", stderr)
            exit(0)
        }
    }

    // MARK: — Appearance actions

    @objc func setAppearanceSystem(_ sender: Any?) {
        applyAppearance("system")
    }

    @objc func setAppearanceLight(_ sender: Any?) {
        applyAppearance("light")
    }

    @objc func setAppearanceDark(_ sender: Any?) {
        applyAppearance("dark")
    }

    @objc func toggleDarkMode(_ sender: Any?) {
        let cur = UserDefaults.standard.string(forKey: kAppearancePref) ?? "system"
        let goingDark: Bool
        switch cur {
        case "dark": goingDark = false
        case "light": goingDark = true
        default: goingDark = NSApp.effectiveAppearance.name != .darkAqua
        }
        applyAppearance(goingDark ? "dark" : "light")
    }

    // MARK: — Editor font (monospaced)

    @objc func setEditorFontFamily(_ sender: NSMenuItem) {
        guard let fam = sender.representedObject as? String else { return }
        EditorFontStore.setFamily(fam)
        applyEditorFontToAll()
    }

    @objc func increaseEditorFont(_ sender: Any?) {
        EditorFontStore.setSize(EditorFontStore.currentSize() + 1); applyEditorFontToAll()
    }

    @objc func decreaseEditorFont(_ sender: Any?) {
        EditorFontStore.setSize(EditorFontStore.currentSize() - 1); applyEditorFontToAll()
    }

    @objc func resetEditorFont(_ sender: Any?) {
        EditorFontStore.setSize(13); applyEditorFontToAll()
    }

    private func applyEditorFontToAll() {
        let f = EditorFontStore.current()
        for wc in openCoordinator.controllers { wc.codeEditor?.applyEditorFont(f) }
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)  // refresh font checkmarks
    }

    private func applyAppearance(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: kAppearancePref)
        switch mode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
            appContext.theme.set(.defaultLight)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
            appContext.theme.set(.defaultDark)
        default:
            NSApp.appearance = nil
            // Derive theme from the effective appearance after resetting.
            let isDark = NSApp.effectiveAppearance.name == .darkAqua
                || NSApp.effectiveAppearance.name == .vibrantDark
            appContext.theme.set(isDark ? .defaultDark : .defaultLight)
        }
        // Update checkmarks.
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)
        updateAppearanceCheckmarks(mode: mode)
    }

    private func updateAppearanceCheckmarks(mode: String) {
        guard let viewMenu = NSApp.mainMenu?.item(withTitle: "View"),
              let appSub = viewMenu.submenu?.item(withTitle: "Appearance")?.submenu else { return }
        for item in appSub.items {
            switch item.title {
            case "System": item.state = (mode == "system") ? .on : .off
            case "Light":  item.state = (mode == "light")  ? .on : .off
            case "Dark":   item.state = (mode == "dark")   ? .on : .off
            default: break
            }
        }
    }

    private func restoreAppearance() {
        let mode = UserDefaults.standard.string(forKey: kAppearancePref) ?? "system"
        applyAppearance(mode)
    }

    private func runSelfTest() {
        Task { @MainActor in
            // Wait for buildUI to complete and the window to be wired.
            try? await Task.sleep(for: .milliseconds(800))
            fputs("SELFTEST diag: controllers=\(openCoordinator.controllers.count)\n", stderr)
            guard let wc = openCoordinator.controllers.first else {
                fputs("SELFTEST ERROR: no controller\n", stderr); exit(1)
            }
            fputs("SELFTEST diag: codeEditor=\(wc.codeEditor != nil)\n", stderr)
            guard let ce = wc.codeEditor else {
                fputs("SELFTEST ERROR: no codeEditor (buildUI not run)\n", stderr); exit(1)
            }
            // Set text via the public API and read it back
            ce.string = "Hello\nWorld"
            let text = ce.string
            fputs("SELFTEST text=\(text)\n", stderr)
            exit(0)
        }
    }

    private func runDarkSelfTest() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            applyAppearance("dark")
            try? await Task.sleep(for: .milliseconds(200))
            guard let wc = openCoordinator.controllers.first,
                  let ce = wc.codeEditor else {
                fputs("SELFTEST ERROR: no codeEditor for dark test\n", stderr); exit(1)
            }
            // NSTextView uses system colors; background follows appearance automatically
            let bg = ce.textView.backgroundColor
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            bg.getRed(&r, green: &g, blue: &b, alpha: &a)
            fputs("SELFTEST theme=dark\n", stderr)
            fputs("SELFTEST bg=\(String(format: "%.2f,%.2f,%.2f", r, g, b))\n", stderr)
            exit(0)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if !v { openCoordinator.newDocument() }
        return true
    }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        let dirty = openCoordinator.dirtyControllers
        guard !dirty.isEmpty else { return .terminateNow }
        Task { @MainActor in
            var cancel = false
            for wc in dirty {
                let r = await wc.presentSaveReview()
                switch r {
                case .cancel: cancel = true
                case .save:
                    do { try await wc.saveDocument() } catch {
                        cancel = true
                        wc.showSaveError(error)
                    }
                case .discard: break
                }
                if cancel { break }
            }
            NSApp.reply(toApplicationShouldTerminate: !cancel)
        }
        return .terminateLater
    }

    @objc func newDocument(_ s: Any? = nil) { openCoordinator.newDocument() }
    @objc func openDocument(_ s: Any? = nil) { openCoordinator.runOpenPanel() }
    @objc func togglePalette(_ s: Any? = nil) { PaletteController.shared.toggle() }

    private func registerBuiltInCommands() {
        let reg = appContext.commands
        reg.register([
            Command(id: "file.new", title: "New Document", subtitle: "Open a new empty document",
                    symbolName: "doc.badge.plus",
                    shortcut: KeyShortcut(key: "n"),
                    run: { [weak self] in self?.openCoordinator.newDocument() }),
            Command(id: "file.open", title: "Open File", subtitle: "Open a file from disk",
                    symbolName: "folder",
                    shortcut: KeyShortcut(key: "o"),
                    run: { [weak self] in self?.openCoordinator.runOpenPanel() }),
            Command(id: "file.save", title: "Save", subtitle: "Save the current document",
                    symbolName: "square.and.arrow.down",
                    shortcut: KeyShortcut(key: "s"),
                    run: {
                        (NSApp.keyWindow?.delegate as? EditorWindowController)?.saveCurrentDocument()
                    }),
            Command(id: "edit.find", title: "Find", subtitle: "Find text in current document",
                    symbolName: "magnifyingglass",
                    shortcut: KeyShortcut(key: "f"),
                    run: {
                        NSApp.sendAction(Selector(("performFindPanelAction:")), to: nil, from: nil)
                    }),
            Command(id: "view.wrap", title: "Toggle Soft Wrap", subtitle: "Toggle line wrapping",
                    symbolName: "text.alignleft",
                    run: {
                        (NSApp.keyWindow?.delegate as? EditorWindowController)?.toggleSoftWrap()
                    }),
            Command(id: "view.fullscreen", title: "Toggle Full Screen", subtitle: "Enter or exit full screen",
                    symbolName: "arrow.up.left.and.arrow.down.right",
                    run: { NSApp.keyWindow?.toggleFullScreen(nil) }),
            Command(id: "view.palette", title: "Command Palette", subtitle: "Open the command palette",
                    symbolName: "command",
                    shortcut: KeyShortcut(key: "p", modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)),
                    run: { PaletteController.shared.toggle() }),
        ])
    }

    private func checkAutosaveRecovery() {
        let dir = AutosaveStore.directory
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let stale = items.filter { $0.pathExtension == "autosave" }
        guard !stale.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.offerRecovery(stale)
        }
    }

    private func offerRecovery(_ files: [URL]) {
        let alert = NSAlert()
        alert.messageText = "Recover unsaved changes?"
        alert.informativeText = "\(files.count) unsaved document(s) were found from a previous session."
        alert.addButton(withTitle: "Recover")
        alert.addButton(withTitle: "Discard")
        if alert.runModal() == .alertFirstButtonReturn {
            for f in files { openCoordinator.open(url: f) }
        } else {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }
}
