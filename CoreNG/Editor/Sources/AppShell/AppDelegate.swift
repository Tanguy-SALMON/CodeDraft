import AppKit
import CoreText
import HostKit
import Features
import FileKit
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
    private var commandKeyDispatcher: CommandKeyDispatcher?
    private var statusController: StatusItemController!

    override init() {
        super.init()
    }

    func applicationWillFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        // Minimap is ON by default (matching the legacy app's `showsMinimap = true`). A registered
        // default means an untouched install shows it; the View-menu toggle / palette still flips it.
        UserDefaults.standard.register(defaults: ["minimap.isVisible": true])
        // Regular app: Dock icon + visible window on launch. Set EDITOR_MENUBAR_AGENT=1
        // for the PRP-08 accessory (menu-bar-only, no Dock icon, light idle) mode.
        let agent = ProcessInfo.processInfo.environment["EDITOR_MENUBAR_AGENT"] == "1"
        NSApp.setActivationPolicy(agent ? .accessory : .regular)
        Self.registerBundledFonts()
    }

    /// Bundles JetBrains Mono (OFL-1.1, github.com/JetBrains/JetBrainsMono) directly inside the
    /// app so a fresh install has a good-looking coding font available without the user needing
    /// to visit Font ▸ Download More Fonts… first. Purely additive: "SF Mono" stays the default
    /// (EditorFontStore.sfMono); this just makes "JetBrains Mono" show up in the family list.
    private static func registerBundledFonts() {
        let names = ["JetBrainsMono-Regular", "JetBrainsMono-Bold"]
        for name in names {
            // Packaged .app: build.sh copies the ttf payload to Contents/Resources/Fonts (a
            // codesign-safe standard location). Fast `make run` dev loop: there's no Contents/
            // structure at all, so fall back to the SwiftPM-generated resource bundle.
            let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                ?? Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            guard let url else { continue }
            var error: Unmanaged<CFError>?
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            // Ignore duplicate-registration errors (e.g. relaunching a debug build); anything
            // else is silently non-fatal too — worst case the family is simply unavailable and
            // the Font menu just shows fewer entries.
        }
    }

    /// Finder double-click, the `open` command, dock drops, and "Open With…" all arrive here.
    /// Without this, the app launches but opens nothing — route every URL through the standard
    /// open pipeline (so archives extract, folders show the navigator, etc.).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { openCoordinator.open(url: url) }
    }

    // Deprecated but still invoked on some launch paths — forward to the same pipeline.
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        openCoordinator.open(url: URL(fileURLWithPath: filename))
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for f in filenames { openCoordinator.open(url: URL(fileURLWithPath: f)) }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        openCoordinator.appContext = appContext
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)
        statusController = StatusItemController(coordinator: openCoordinator, appContext: appContext)
        PaletteController.shared.prepare(openCoordinator: openCoordinator, registry: appContext.commands)
        registerBuiltInCommands()
        let dispatcher = CommandKeyDispatcher(registry: appContext.commands)
        dispatcher.install()
        commandKeyDispatcher = dispatcher
        checkAutosaveRecovery()
        // Re-apply the editor font to all open windows when Settings changes it.
        NotificationCenter.default.addObserver(forName: .editorFontChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyEditorFontToAll() }
        }
        // Flush dirty drafts immediately on sleep/shutdown — the periodic .autosaveTick alone
        // could otherwise lose up to its own interval's worth of edits if the lid closes or the
        // machine powers off between ticks.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.willPowerOffNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushDirtyDraftsNow() }
            }
        }
        // Ported CodeDraft features attach to the HostKit seams here — the only app-level touch point.
        FeatureBootstrap.registerAll(
            appContext,
            services: FeatureServices(
                openURL: { [openCoordinator] url in openCoordinator.open(url: url) },
                showHUDInKeyWindow: { symbol, message in
                    guard let host = NSApp.keyWindow?.contentView else { return }
                    RunnerHUD.show(in: host, symbol: symbol, message: message)
                }
            )
        )
        Log.lifecycle.info("FeatureBootstrap.registerAll complete")
        DemoAddon.bootstrapIfEnabled(appContext: appContext, openCoordinator: openCoordinator)
        // Restore appearance preference.
        restoreAppearance()
        // Open a window on launch (unless menu-bar-agent mode) so the app is visible.
        if ProcessInfo.processInfo.environment["EDITOR_MENUBAR_AGENT"] != "1" {
            openCoordinator.newDocument()
            NSApp.activate(ignoringOtherApps: true)
            // A window now exists, so the status strip has somewhere to show progress.
            scheduleAutoFontInstallIfNeeded()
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
        if ProcessInfo.processInfo.environment["EDITOR_SWITCH_SELFTEST"] == "1" {
            runSwitchSelfTest()
        }
        if ProcessInfo.processInfo.environment["EDITOR_EXTRACT_SELFTEST"] == "1" {
            runExtractSelfTest()
        }
    }

    /// End-to-end check of the archive round-trip on a real `.sql.gz`: classify → extract →
    /// verify the decompressed file → repack → verify the repacked `.gz` decompresses identically.
    private func runExtractSelfTest() {
        func shell(_ tool: String, _ args: [String], to out: URL) -> Bool {
            FileManager.default.createFile(atPath: out.path, contents: nil)
            guard let fh = try? FileHandle(forWritingTo: out) else { return false }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = fh
            defer { try? fh.close() }
            do { try p.run(); p.waitUntilExit() } catch { return false }
            return p.terminationStatus == 0
        }
        Task { @MainActor in
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("extract-\(UUID().uuidString)")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let sql = dir.appendingPathComponent("magento_stg.sql")
            let payload = String(repeating: "INSERT INTO t VALUES (1,'x');\n", count: 200_000)
            try? payload.write(to: sql, atomically: true, encoding: .utf8)
            let gz = dir.appendingPathComponent("magento_stg.sql.gz")
            _ = shell("/usr/bin/gzip", ["-c", sql.path], to: gz)
            try? fm.removeItem(at: sql)   // simulate: only the .gz remains

            let kind = NGBinaryClassifier.classify(gz)
            fputs("EXTRACT: classified as \(kind) (isArchive=\(kind.isArchive))\n", stderr)

            let extractor = NGArchiveExtractor()
            switch await extractor.extract(gz, kind: kind) {
            case .success(let folder, let focus):
                let out = folder.appendingPathComponent("magento_stg.sql")
                let ok = fm.fileExists(atPath: out.path)
                let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                fputs("EXTRACT: success folder=\(folder.lastPathComponent) focus=\(focus?.lastPathComponent ?? "nil") out-exists=\(ok) size=\(size)\n", stderr)
                // Repack: must produce a gzip (not a zip) that decompresses identically.
                let err = await extractor.repack(extractedFolder: folder, to: gz)
                fputs("EXTRACT: repack err=\(err ?? "nil")\n", stderr)
                let verify = dir.appendingPathComponent("verify.sql")
                _ = shell("/usr/bin/gunzip", ["-c", gz.path], to: verify)
                let same = (try? Data(contentsOf: verify)) == Data(payload.utf8)
                fputs("EXTRACT: repack round-trip identical=\(same)\n", stderr)
                fputs(ok && same ? "EXTRACT: PASS ✓\n" : "EXTRACT: FAIL ✗\n", stderr)
            case .failure(let note):
                let msg = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
                fputs("EXTRACT: FAIL ✗ — \(msg)\n", stderr)
            }
            exit(0)
        }
    }

    /// Exercises the in-place navigator file switch (click file A → click file B) and lets the
    /// `[OPEN]` timing laps in EditorWindowController print, to locate the switch stall.
    private func runSwitchSelfTest() {
        Task { @MainActor in
            let fm = FileManager.default
            try? await Task.sleep(for: .milliseconds(600))
            let dir = fm.temporaryDirectory.appendingPathComponent("switch-\(UUID().uuidString)")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let a = dir.appendingPathComponent("a.ts")
            let b = dir.appendingPathComponent("b.ts")
            try? "const a = 1\nconsole.log(a)\n".write(to: a, atomically: true, encoding: .utf8)
            try? "const b = 2\nconsole.log(b)\n".write(to: b, atomically: true, encoding: .utf8)
            openCoordinator.openFolder(dir, focus: a, displayName: dir.lastPathComponent)
            try? await Task.sleep(for: .milliseconds(1500))
            guard let wc = openCoordinator.controllers.first else { fputs("SWITCH ERROR: no wc\n", stderr); exit(1) }
            // Switch back and forth; watch whether buildUI time grows (leak) via EDITOR_OPEN_TRACE.
            for i in 0..<20 {
                wc.openFromNavigator(i % 2 == 0 ? b : a)
                try? await Task.sleep(for: .milliseconds(250))
            }
            fputs("SWITCH: done 20 switches\n", stderr)
            exit(0)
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
                wc.toggleLeftPanel(nil)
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

    private var isDownloadingFonts = false
    private static let autoInstallFontsKey = "hasAutoInstalledFonts"

    /// One shared status-strip progress callback for every font-install entry point (batch
    /// "Download More Fonts…", the one-time first-launch auto-install, and the per-font
    /// on-demand picker) so progress always renders identically on every open window.
    private func fontInstallStatusHandler(for windows: some Sequence<EditorWindowController>) -> (FontInstaller.InstallEvent) -> Void {
        { event in
            switch event {
            case .starting(let name):
                windows.forEach { $0.showStatusTiming(label: "Downloading \(name)", duration: 0.006) }
            case .failed(let name, let reason):
                windows.forEach { $0.showStatusTiming(label: "\(name) failed: \(reason)", duration: 0.006) }
            case .done(let count):
                windows.forEach { $0.showStatusTiming(label: "Installed \(count) font file(s)", duration: 0.006) }
            }
        }
    }

    /// Fetches the curated font catalog straight from each project's GitHub release into
    /// `~/Library/Fonts` (see `FontInstaller`) — no bundling, no Homebrew. Reuses the status
    /// strip's timing display for progress since every open window already shows it.
    @objc func downloadMoreFonts(_ sender: Any?) {
        guard !isDownloadingFonts else { return }
        isDownloadingFonts = true
        let windows = openCoordinator.controllers
        Task { @MainActor in
            await FontInstaller.installAll(onEvent: fontInstallStatusHandler(for: windows))
            self.isDownloadingFonts = false
            NSApp.mainMenu = MainMenuBuilder.build(delegate: self)   // refresh the Font family list
        }
    }

    /// First-launch-only background font install: kicks off the same download used by
    /// "Download More Fonts…" without any modal, so the curated catalog (JetBrains Mono, Fira
    /// Code, etc.) shows up as selectable in the Font menu without the user needing to find the
    /// manual menu item. The flag is set *before* the download runs so a killed/interrupted app
    /// never re-triggers it on the next launch — "Download More Fonts…" stays available to
    /// finish or retry a partial install.
    private func scheduleAutoFontInstallIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.autoInstallFontsKey) else { return }
        defaults.set(true, forKey: Self.autoInstallFontsKey)
        guard !isDownloadingFonts else { return }
        isDownloadingFonts = true
        let windows = openCoordinator.controllers
        Task { @MainActor in
            await FontInstaller.installAll(onEvent: fontInstallStatusHandler(for: windows))
            self.isDownloadingFonts = false
            NSApp.mainMenu = MainMenuBuilder.build(delegate: self)   // reveal newly-available families
        }
    }

    /// Downloads (if needed) and immediately switches to a single curated font picked from the
    /// "not yet installed" group in the Font menu — no detour through "Download More Fonts…".
    @objc func downloadAndApplyFont(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? FontInstaller.FontCatalogEntry else { return }
        let windows = openCoordinator.controllers
        Task { @MainActor in
            await FontInstaller.install(entry, onEvent: fontInstallStatusHandler(for: windows))
            // The installed family name matches the catalog entry's display name for every
            // curated font today; fall back to whatever NSFontManager now reports if a future
            // entry's font-file family differs from its catalog label.
            let families = EditorFontStore.monospacedFamilies()
            let resolvedFamily = families.first { $0 == entry.name }
                ?? families.first { $0.localizedCaseInsensitiveContains(entry.name) }
                ?? entry.name
            EditorFontStore.setFamily(resolvedFamily)
            self.applyEditorFontToAll()
        }
    }

    private func applyEditorFontToAll() {
        let f = EditorFontStore.current()
        for wc in openCoordinator.controllers { wc.applyEditorFont(f) }  // rich + viewport tiers
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)  // refresh font checkmarks
    }

    // MARK: — Theme actions (menu + palette share the same path)

    @objc func applyTheme(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let variant = ThemeStore.shared.variant(named: name) else { return }
        appContext.theme.set(variant.theme)
        UserDefaults.standard.set(name, forKey: "theme.current.name")
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)   // refresh checkmarks
    }

    @objc func cycleTheme(_ sender: Any?) {
        let variants = ThemeStore.shared.variants
        guard !variants.isEmpty else { return }
        let current = UserDefaults.standard.string(forKey: "theme.current.name") ?? ""
        let idx = variants.firstIndex(where: { $0.name == current }) ?? -1
        let next = variants[(idx + 1) % variants.count]
        appContext.theme.set(next.theme)
        UserDefaults.standard.set(next.name, forKey: "theme.current.name")
        NSApp.mainMenu = MainMenuBuilder.build(delegate: self)
    }

    private func applyAppearance(_ mode: String, applyTheme: Bool = true) {
        UserDefaults.standard.set(mode, forKey: kAppearancePref)
        switch mode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
            if applyTheme { appContext.theme.set(.defaultLight) }
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
            if applyTheme { appContext.theme.set(.defaultDark) }
        default:
            NSApp.appearance = nil
            if applyTheme {
                // Derive theme from the effective appearance after resetting.
                let isDark = NSApp.effectiveAppearance.name == .darkAqua
                    || NSApp.effectiveAppearance.name == .vibrantDark
                appContext.theme.set(isDark ? .defaultDark : .defaultLight)
            }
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
        // A saved theme.current.name means ThemesFeature.registerApp (run just before this,
        // in FeatureBootstrap.registerAll) already restored a specific custom variant — don't
        // let this separate light/dark-only preference immediately stomp it back to the plain
        // built-in theme. Still sync NSApp.appearance + menu checkmarks either way.
        let hasCustomTheme = UserDefaults.standard.string(forKey: "theme.current.name") != nil
        applyAppearance(mode, applyTheme: !hasCustomTheme)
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
        // Draft-first: never prompt. Untitled scratches are archived by the Drafts
        // feature on willClose (emitted when each window tears down). File-backed
        // dirty documents are saved silently; if a save fails we still terminate —
        // the error is non-recoverable at quit time.
        let dirty = openCoordinator.dirtyControllers.filter { $0.fileURL != nil }
        guard !dirty.isEmpty else { return .terminateNow }
        Task { @MainActor in
            for wc in dirty {
                try? await wc.saveDocument()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc func newDocument(_ s: Any? = nil) { openCoordinator.newDocument() }
    @objc func openDocument(_ s: Any? = nil) { openCoordinator.runOpenPanel() }
    @objc func togglePalette(_ s: Any? = nil) { PaletteController.shared.toggle() }
    /// Run the front document via the Runner feature's registered command (⌘R).
    @objc func runCurrentDocument(_ s: Any? = nil) { appContext.commands.command(id: "run.play")?.run() }
    /// Show/hide the minimap for the key window (⌃⌘M).
    @objc func toggleMinimap(_ s: Any? = nil) { appContext.commands.command(id: "minimap.toggle")?.run() }
    /// Toggle Hex ⇄ Picture for the key window's image document (⌃⌘I).
    @objc func togglePicture(_ s: Any? = nil) { appContext.commands.command(id: "hexImage.toggle")?.run() }
    /// Dispatches one of the "Surround Selection With" Edit-menu items by the `Command` id
    /// stashed in `representedObject` — same one-selector-many-items pattern the Theme submenu
    /// uses above with `applyTheme(_:)`.
    @objc func runSurroundCommand(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        appContext.commands.command(id: id)?.run()
    }
    /// Open the standard macOS Settings window (⌘,).
    @objc func showSettings(_ s: Any? = nil) { SettingsWindowController.shared.show() }

    /// Show the About panel with the colour brand mark (C + dot matrix) and the tagline,
    /// routed from both the app menu and the menu-bar status item so they stay consistent.
    @objc func showAboutPanel(_ s: Any? = nil) {
        let tagline = NSAttributedString(
            string: BrandMark.tagline,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationIcon: BrandMark.appIcon(),
            .credits: tagline,
        ])
    }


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
                    shortcut: KeyShortcut(key: "p", modifiers: Int(NSEvent.ModifierFlags([.command]).rawValue)),
                    run: { PaletteController.shared.toggle() }),
            Command(id: "nav.back", title: "Navigate Back", subtitle: "Jump back to the previous cursor position",
                    symbolName: "arrow.left",
                    shortcut: KeyShortcut(key: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
                                          modifiers: Int(NSEvent.ModifierFlags([.command, .control]).rawValue)),
                    run: { (NSApp.keyWindow?.delegate as? EditorWindowController)?.navigateBack() }),
            Command(id: "nav.forward", title: "Navigate Forward", subtitle: "Jump forward to the next cursor position",
                    symbolName: "arrow.right",
                    shortcut: KeyShortcut(key: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                                          modifiers: Int(NSEvent.ModifierFlags([.command, .control]).rawValue)),
                    run: { (NSApp.keyWindow?.delegate as? EditorWindowController)?.navigateForward() }),
            Command(id: "file.toggleLock", title: "Toggle Lock", subtitle: "Lock or unlock the current file for editing",
                    symbolName: "lock",
                    run: { (NSApp.keyWindow?.delegate as? EditorWindowController)?.toggleFileLock() }),
        ])
    }

    /// Fires the same `.autosaveTick` every dirty window already flushes on its periodic timer —
    /// just immediately, right before the system sleeps or powers off, instead of waiting for the
    /// next tick to come around.
    private func flushDirtyDraftsNow() {
        for wc in openCoordinator.dirtyControllers {
            wc.docContext?.lifecycle.emit(.autosaveTick)
        }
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

// MARK: - Favorites & Open Recent menus (live, same model as the legacy app)

extension AppDelegate: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        switch menu.title {
        case "File":        rebuildFileRecents(menu)
        case "Favorites":   rebuildFavoritesMenu(menu)
        default:            break
        }
    }

    /// Injects recent-file items inline into the File menu, immediately above the sentinel
    /// separator (tag 98). All injected items carry tag 99 so they can be removed cleanly
    /// on the next update without touching the static items (New, Open, Close, Save, …).
    private func rebuildFileRecents(_ menu: NSMenu) {
        // Strip previously-injected dynamic items.
        for item in menu.items.filter({ $0.tag == 99 }) { menu.removeItem(item) }

        guard let sentinelIdx = menu.items.firstIndex(where: { $0.tag == 98 }) else { return }
        let urls = openCoordinator.recents.recentURLs()
        guard !urls.isEmpty else { return }

        var idx = sentinelIdx

        let header = NSMenuItem(title: "Recent Files", action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.tag = 99
        menu.insertItem(header, at: idx); idx += 1

        for url in urls.prefix(12) {
            let it = NSMenuItem(title: url.lastPathComponent,
                                action: #selector(openRecentFile(_:)),
                                keyEquivalent: "")
            it.target = self
            it.representedObject = url
            it.toolTip = url.path
            it.tag = 99
            menu.insertItem(it, at: idx); idx += 1
        }

        let clear = NSMenuItem(title: "Clear Recents",
                               action: #selector(clearRecentFiles(_:)),
                               keyEquivalent: "")
        clear.target = self
        clear.isEnabled = true
        clear.tag = 99
        menu.insertItem(clear, at: idx)
    }

    private func rebuildFavoritesMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let url = NSApp.keyWindow?.representedURL
        let isFav = url.map { FavoritesStore.shared.contains(url: $0) } ?? false

        let toggle = NSMenuItem(title: isFav ? "Remove from Favorites" : "Add to Favorites",
                                action: #selector(toggleFavorite(_:)), keyEquivalent: "b")
        toggle.keyEquivalentModifierMask = [.command]
        toggle.target = self
        toggle.isEnabled = (url != nil)
        menu.addItem(toggle)

        let entries = FavoritesStore.shared.all()
        if !entries.isEmpty {
            menu.addItem(.separator())
            for entry in entries {
                let it = NSMenuItem(title: entry.displayName, action: #selector(openFavorite(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = entry.url
                it.toolTip = entry.url.path
                it.image = NSImage(systemSymbolName: entry.symbolName, accessibilityDescription: nil)
                menu.addItem(it)
            }
        }
    }

    @objc func toggleFavorite(_ sender: Any?) {
        guard let url = NSApp.keyWindow?.representedURL else { return }
        FavoritesStore.shared.toggle(url: url)
    }

    @objc func openFavorite(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openCoordinator.open(url: url)
    }

    @objc func openRecentFile(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openCoordinator.open(url: url)
    }

    @objc func clearRecentFiles(_ sender: Any?) {
        openCoordinator.recents.clearRecents()
    }

    /// Pin on Top — toggles the key window between floating (above other apps) and normal.
    @objc func togglePinOnTop(_ sender: Any?) {
        guard let w = NSApp.keyWindow else { return }
        w.level = (w.level == .floating) ? .normal : .floating
    }
}

// MARK: - Menu validation (Pin-on-Top checkmark)

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(togglePinOnTop(_:)) {
            item.state = (NSApp.keyWindow?.level == .floating) ? .on : .off
            return NSApp.keyWindow != nil
        }
        return true
    }
}
