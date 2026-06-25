//
//  AppDelegate.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by nakamuxu on 2004-12-13.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2013-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import SwiftUI
import Observation
import OSLog
import ServiceManagement
import ControlUI
import Defaults
import FileEncoding
import LineEnding
import StringUtils

extension Logger {

    static let app = Logger(subsystem: "com.coteditor.CotEditor", category: "application")
    static let drop = Logger(subsystem: "com.coteditor.CotEditor", category: "drop")
    static let formatter = Logger(subsystem: "com.coteditor.CotEditor", category: "formatter")
}


@MainActor @objc protocol EncodingChanging: AnyObject {

    func changeEncoding(_ sender: NSMenuItem)
}


@MainActor @objc protocol ThemeChanging: AnyObject {

    func changeTheme(_ sender: NSMenuItem)
}


@MainActor @objc protocol SyntaxChanging: AnyObject {

    func changeSyntax(_ sender: NSMenuItem)
    func recolorAll(_ sender: Any?)
}


@MainActor @objc protocol TextSizeChanging: AnyObject {

    func biggerFont(_ sender: Any?)
    func smallerFont(_ sender: Any?)
    func resetFont(_ sender: Any?)
}


@main
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSUserInterfaceValidations {

    // MARK: Enums

    private enum AppWebURL: String {

        case website = "https://coteditor.com"
        case issueTracker = "https://github.com/coteditor/CotEditor/issues"

        var url: URL  { URL(string: self.rawValue)! }
    }


    // MARK: Public Properties

    var needsRelaunch = false


    // MARK: Private Properties

    private var allowTermination = false
    private var isSettingsImporterPresented = false

    // MARK: Quick Draft (PRP 33)
    private let globalHotKey = GlobalHotKey()
    private var hotKeyObservers: [Task<Void, Never>] = []

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var menuUpdateObservers: [Task<Void, Never>] = []

    /// Snapshot of the draft archive for the status-menu history. The menu builds synchronously
    /// but `DraftManager.allDrafts()` is async, so the list is cached and refreshed in the background.
    private var cachedDraftHistory: [DraftManager.DraftFile] = []

    private lazy var settingsWindowController = SettingsWindowController<SettingsPane>()
    /// Out-of-process plugin host (PRP 32). Discovers plugins on launch; spawns lazily.
    private lazy var pluginManager = PluginManager()
    private weak var aboutPanel: NSPanel?
    private weak var exportSettingsPanel: NSPanel?

    @IBOutlet private weak var encodingsMenu: NSMenu?
    @IBOutlet private weak var syntaxesMenu: NSMenu?
    @IBOutlet private weak var lineEndingsMenu: NSMenu?
    @IBOutlet private weak var themesMenu: NSMenu?
    @IBOutlet private weak var normalizationMenu: NSMenu?
    @IBOutlet private weak var snippetMenu: NSMenu?

    /// The Edit menu, located at runtime so we can strip the submenus macOS auto-injects into it.
    private weak var editMenu: NSMenu?


    // MARK: Lifecycle

    override init() {

        // register default setting values
        let defaults = DefaultSettings.defaults
            .compactMapValues(\.self)
            .mapKeys(\.rawValue)
        UserDefaults.standard.register(defaults: defaults)
        NSUserDefaultsController.shared.initialValues = defaults
    }


    // MARK: Application Delegate

    func applicationWillFinishLaunching(_ notification: Notification) {

        // Suppress the Edit-menu items macOS injects automatically — this is a code
        // editor, not a place for dictation or the emoji palette. (AutoFill, Speech, and
        // Spelling & Grammar have no working default key and are stripped in `prepareMainMenu`.)
        UserDefaults.standard.set(true, forKey: "NSDisabledDictationMenuItem")
        UserDefaults.standard.set(true, forKey: "NSDisabledCharacterPaletteMenuItem")

        // CodeDraft is dark-only: force the whole app to Dark so every panel the app
        // presents — Save/Open dialogs, alerts, menus, Settings — is dark regardless of
        // the system's light/dark setting.
        NSApp.appearance = NSAppearance(named: .darkAqua)

        // -> Setting `automaticTerminationSupportEnabled` programmatically doesn't appear to be working.
        //    (2024-11, macOS 15.1, FB15979536)
        ProcessInfo.processInfo.automaticTerminationSupportEnabled = true
        if Document.autosavesInPlace {
            ProcessInfo.processInfo.enableSuddenTermination()
        }

        // migrate syntax definitions to the format in CotEditor 7.0.0 (2026)
        if let lastVersion = UserDefaults.standard[.lastVersion].flatMap(Int.init), lastVersion < 809 {
            do {
                try SyntaxManager.shared.migrateUserSettings()
            } catch {
                Logger.app.error("Failed syntax definition migration: \(error)")
            }
        }

        _ = DocumentController.shared

        self.prepareMainMenu()

        // tint every control with the active theme's accent color (overrides the system accent)
        self.applyThemeAccent()

    }


    func applicationDidFinishLaunching(_ notification: Notification) {

        Metrics.logLaunch()
        self.setupStatusItem()
        self.refreshDraftHistory()
        self.syncLoginItem()
        KeyBindingManager.shared.applyShortcutsToMainMenu()
        RunnerConfig.seedStarterRunnersIfNeeded()
        self.pluginManager.discover()
        self.setupQuickDraft()

        // Flush every open draft to disk the moment the machine is about to suspend — sleep, lid
        // close, hibernation, or a battery-critical sleep — so nothing newer than the last 60s
        // autosave is lost.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushAllDrafts() }
        }

        // When the system logs out / restarts / shuts down, flush drafts AND allow the app to quit
        // for real instead of staying alive in the menu bar (otherwise macOS reports
        // "CodeDraft interrupted logout").
        workspaceCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushAllDrafts()
                self?.allowTermination = true
            }
        }

        // Drop the Dock icon while running window-less as a menu-bar agent, and restore it when a
        // real window appears (PRP 36). React to any window becoming main / closing.
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateActivationPolicy() }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
            // settle on the next hop, once the closing window has actually left `NSApp.windows`.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateActivationPolicy() } }
        }

        NSTouchBar.isAutomaticCustomizeTouchBarMenuItemEnabled = true

        let lastVersion = UserDefaults.standard[.lastVersion].flatMap(Int.init)

        // store the latest version
        // -> Migration processes should be completed up to this point.
        let thisVersion = Bundle.main.bundleVersion
        if lastVersion == nil || Int(thisVersion)! > lastVersion! {
            UserDefaults.standard[.lastVersion] = thisVersion
        }

        // Settle the Dock-icon visibility once the on-launch action has had a chance to open
        // (or not, e.g. "Do Nothing") a window — a window-less launch becomes a quiet menu-bar agent.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.updateActivationPolicy() } }
    }


    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {

        // persist each open document's caret/scroll position before any window closes — the
        // Cmd+Q path below closes windows directly (`window.close()`), bypassing the document's
        // `canClose` review where the per-document persist normally fires; do it here so quitting
        // with files still open also restores them on reopen (PRP 35).
        for case let document as Document in NSDocumentController.shared.documents {
            document.persistLastPositionIfNeeded()
        }

        // Real quit only when explicitly requested ("Quit Completely" → `allowTermination`), on a
        // system logout/shutdown, or when the always-on menu-bar mode is off. Otherwise ⌘Q just
        // closes the windows and CodeDraft stays in the menu bar (PRP 36).
        guard self.allowTermination || self.isSystemTermination || !UserDefaults.standard[.keepInMenuBar] else {
            NSApp.windows.forEach { $0.close() }
            self.updateActivationPolicy()
            return .terminateCancel
        }
        return .terminateNow
    }


    /// Whether the current quit request comes from the system (log out / restart / shut down) rather
    /// than a user Cmd+Q. System quits arrive as an Apple event carrying a quit reason; Cmd+Q sends none.
    ///
    /// Cancelling a system quit is what makes macOS report "CodeDraft interrupted logout", so these
    /// must always be honored even though the app otherwise stays alive in the menu bar.
    private var isSystemTermination: Bool {

        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        // 'why?' — keyAEQuitReason; the Carbon constant isn't exposed to Swift, so use its FourCharCode.
        let keyAEQuitReason = AEKeyword(0x7768_793F)
        let reason = event.attributeDescriptor(forKeyword: keyAEQuitReason)
            ?? event.paramDescriptor(forKeyword: keyAEQuitReason)
        return (reason?.enumCodeValue ?? 0) != 0
    }


    func applicationWillTerminate(_ notification: Notification) {

        // Last chance to persist any unsaved draft before the process exits.
        self.flushAllDrafts()

        // Terminate any running plugin processes so none are orphaned.
        self.pluginManager.reapAll()

        // Tear down the Quick Draft hot-key + hot-corner watcher (PRP 33).
        self.globalHotKey.unregister()
        HotCornerWatcher.shared.stop()
        self.hotKeyObservers.forEach { $0.cancel() }

        if self.needsRelaunch {
            NSApp.relaunch()
        }
    }


    /// Terminates the app for real (the status-bar "Quit Completely" item).
    @objc private func forceQuit() {

        self.allowTermination = true
        NSApp.terminate(nil)
    }


    /// The everyday quit (status-bar primary item): close the windows but keep CodeDraft in the
    /// menu bar when the always-on mode is on; otherwise quit for real (PRP 36).
    @objc private func requestQuit() {

        if UserDefaults.standard[.keepInMenuBar] {
            for case let document as Document in NSDocumentController.shared.documents {
                document.persistLastPositionIfNeeded()
            }
            NSApp.windows.forEach { $0.close() }
            self.updateActivationPolicy()
        } else {
            self.forceQuit()
        }
    }


    /// Re-applies the always-on menu-bar choice — login-item registration + Dock-icon policy.
    /// Call after the `keepInMenuBar` setting changes (PRP 36).
    func applyMenuBarPreference() {

        self.syncLoginItem()
        self.updateActivationPolicy()
    }


    /// Drops the Dock icon when CodeDraft runs window-less as a menu-bar agent, and restores it
    /// when a real window is on screen. Always `.regular` when the always-on mode is off (PRP 36).
    private func updateActivationPolicy() {

        let policy: NSApplication.ActivationPolicy =
            (UserDefaults.standard[.keepInMenuBar] && !self.hasVisibleStandardWindow) ? .accessory : .regular

        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)

        // Coming back from accessory needs an explicit activation to front the new window.
        if policy == .regular {
            NSApp.activate(ignoringOtherApps: true)
        }
    }


    /// Whether any ordinary on-screen window (document, settings, …) is visible. The status item's
    /// transient menu, floating panels, and off-screen windows don't count.
    private var hasVisibleStandardWindow: Bool {

        NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }


    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {

        // be called on the open event when iCloud Drive is disabled (2024-05, macOS 14).
        // -> Otherwise, NSDocumentController.openDocument(_:) is directly called on launch.

        (DocumentController.shared as? DocumentController)?.performOnLaunchAction()

        return false
    }


    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {

        // only on the *re*-open event (not called on the app launch)

        // Because the default reopen behavior varies depending on various conditions,
        // such as NSQuitAlwaysKeepsWindows, the iCloud Drive availability, etc,
        // execute the action directly by self (2024-05, macOS 14).
        if !flag {
            (DocumentController.shared as? DocumentController)?.performOnLaunchAction(isReopen: true)
            return false
        } else {
            // -> bring a document in the Dock to the front if any exists.
            return true
        }
    }


    func application(_ sender: NSApplication, openFiles filenames: [String]) {

        assert(Thread.isMainThread)

        let urls = filenames.map { URL(filePath: $0) }
        let isAutomaticTabbing = (DocumentWindow.userTabbingPreference == .inFullScreen) && (urls.count > 1)

        Task {
            var remainingURLs = urls[...]
            var reply: NSApplication.DelegateReply = .failure

            @MainActor func handleOpeningError(_ error: any Error) {

                if (error as? CocoaError)?.code == .userCancelled {
                    reply = (reply == .failure) ? .cancel : reply
                } else {
                    // ask user for opening file
                    NSApp.presentError(error)
                }
            }

            if isAutomaticTabbing {
                // open the first new window before forcing the rest into tabs
                while let url = remainingURLs.popFirst() {
                    do {
                        let (_, documentWasAlreadyOpen) = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
                        reply = .success

                        if !documentWasAlreadyOpen {
                            DocumentWindow.tabbingPreference = .always
                            break
                        }
                    } catch {
                        handleOpeningError(error)
                    }
                }
            }

            await withThrowingTaskGroup { group in
                for url in remainingURLs {
                    group.addTask { try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true) }
                }

                while let result = await group.nextResult() {
                    switch result {
                        case .success:
                            reply = .success
                        case .failure(let error):
                            handleOpeningError(error)
                    }
                }
            }

            if isAutomaticTabbing {
                DocumentWindow.tabbingPreference = nil
            }

            NSApp.reply(toOpenOrPrint: reply)
        }
    }


    // MARK: Action Messages

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {

        switch item.action {
            case #selector(importSettings):
                return !self.isSettingsImporterPresented
            default: break
        }

        return true
    }


    /// Activates self and perform New menu action (from Dock menu).
    @IBAction func newDocumentActivatingApplication(_ sender: Any?) {

        NSApp.activate()
        NSDocumentController.shared.newDocument(sender)
    }


    /// Activates self and presents the Open panel (used by the status-bar menu).
    @IBAction func openDocumentActivatingApplication(_ sender: Any?) {

        NSApp.activate()
        NSDocumentController.shared.openDocument(sender)
    }


    /// Shows the about panel.
    @IBAction func showAboutPanel(_ sender: Any?) {

        let panel = self.aboutPanel ?? NSPanel(view: AboutView(), title: String(localized: "About \(Bundle.main.bundleName)", table: "About", comment: "%@ is app name"))
        panel.makeKeyAndOrderFront(sender)

        self.aboutPanel = panel
    }


    /// Shows the Settings window.
    @IBAction func showSettingsWindow(_ sender: Any?) {

        NSApp.activate()
        self.settingsWindowController.showWindow(sender)
        self.applyThemeAccentToSettingsWindow()
    }


    /// Applies the active theme's accent color across the whole app by overriding
    /// `controlAccentColor`, then refreshes on-screen controls so the change shows at once.
    func applyThemeAccent() {

        let accent = (try? ThemeManager.shared.setting(name: UserDefaults.standard[.theme]))?.effectiveAccentColor
        NSColor.setThemeAccentColor(accent)

        for window in NSApp.windows {
            window.contentView?.needsDisplay = true
        }
        self.applyThemeAccentToSettingsWindow()
    }


    /// Tints the Settings window toolbar (NSGlassEffectViews) with the active theme accent.
    private func applyThemeAccentToSettingsWindow() {

        guard let contentView = self.settingsWindowController.window?.contentView else { return }

        let themeName = UserDefaults.standard[.theme]
        let accent = (try? ThemeManager.shared.setting(name: themeName))?.effectiveAccentColor

        var views: [NSView] = [contentView]
        while !views.isEmpty {
            let view = views.removeFirst()
            if let glass = view as? NSGlassEffectView {
                glass.tintColor = accent
            }
            views.append(contentsOf: view.subviews)
        }
    }


    /// Opens the Export Settings panel.
    @IBAction func exportSettings(_ sender: Any?) {

        let panel = self.exportSettingsPanel ?? NSPanel(
            view: ExportSettingsView(includedTypes: PortableSettingsDocument.exportableSettings).scenePadding(),
            hidesTitleButtons: true,
            title: String(localized: "Export Settings", table: "SettingsPorting")
        )
        panel.makeKeyAndOrderFront(nil)

        self.exportSettingsPanel = panel
    }


    /// Opens the Import Settings panel.
    @IBAction func importSettings(_ sender: Any?) {

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.cotSettings]
        panel.message = String(localized: "Choose a CotEditor settings archive to import.", table: "SettingsPorting")
        panel.prompt = String(localized: "Action.import.label", defaultValue: "Import")

        self.isSettingsImporterPresented = true

        panel.begin { response in
            self.isSettingsImporterPresented = false

            guard response == .OK, let url = panel.url else { return }

            let document: PortableSettingsDocument
            do {
                document = try PortableSettingsDocument(contentsOf: url)
            } catch {
                NSApp.presentError(error)
                return
            }

            let name = url.deletingPathExtension().lastPathComponent
            let panel = NSPanel(
                view: ImportSettingsView(name: name, document: document).scenePadding(),
                hidesTitleButtons: true,
                title: String(localized: "Import Settings", table: "SettingsPorting")
            )
            panel.makeKeyAndOrderFront(nil)
        }
    }


    /// Shows the Draft Search panel.
    @IBAction func showDraftSearch(_ sender: Any?) {

        if DraftSearchWindowController.shared.window?.isVisible == true {
            DraftSearchWindowController.shared.close()
        } else {
            DraftSearchWindowController.shared.showWindow(sender)
        }
    }


    /// Placeholder for the Draft-menu management items that aren't implemented yet
    /// (Manage / Optimize / Delete All). Keeps the scaffold menu enabled and clickable
    /// until each operation is built on `DraftManager`.
    @IBAction func draftPlaceholderAction(_ sender: NSMenuItem) {

        Logger.app.info("Draft menu placeholder: \(sender.title, privacy: .public) — not implemented yet")
    }


    /// Trashes duplicate drafts (exact + contained), then reports how many were removed.
    @IBAction func removeDuplicateDrafts(_ sender: Any?) {

        Task {
            let removed = await DraftManager.shared.removeDuplicates()

            let alert = NSAlert()
            alert.alertStyle = .informational
            if removed == 0 {
                alert.messageText = String(localized: "DraftDedupe.none.title",
                                           defaultValue: "No duplicate drafts found", table: "DraftSearch")
            } else {
                alert.messageText = String(localized: "DraftDedupe.done.title",
                                           defaultValue: "Removed \(removed) duplicate draft(s)", table: "DraftSearch")
                alert.informativeText = String(localized: "DraftDedupe.done.message",
                                               defaultValue: "The duplicates were moved to the Trash.", table: "DraftSearch")
            }
            alert.runModal()
        }
    }


    /// Writes every open draft to the archive immediately (synchronously). Called when the system
    /// is about to sleep, hibernate, lose power, or shut down, so no draft is lost.
    private func flushAllDrafts() {

        for case let document as Document in NSDocumentController.shared.documents {
            document.flushDraftNow()
        }
    }


    /// Opens a specific Settings pane.
    func openSettings(pane: SettingsPane) {

        self.settingsWindowController.openPane(pane)
    }


    /// Shows Snippet pane in the Settings window.
    @IBAction func showSnippetEditor(_ sender: Any?) {

        self.settingsWindowController.openPane(.snippets)
    }


    /// Shows the Encoding List to customize encodings list.
    @IBAction func showEncodingsListEditor(_ sender: Any?) {

        self.settingsWindowController.openPane(.format)
        FormatSettingsView.Presentation.shared.requestEncodingList()
    }


    /// Opens a specific page in the system Help viewer.
    @IBAction func openHelpAnchor(_ sender: any NSUserInterfaceItemIdentification) {

        guard let identifier = sender.identifier else { return assertionFailure() }

        NSHelpManager.shared.openHelpAnchor(identifier.rawValue, inBook: Bundle.main.helpBookName)
    }


    /// Toggles the premium keyboard-shortcuts cheatsheet panel.
    @IBAction func showKeyboardShortcuts(_ sender: Any?) {

        ShortcutsPanelController.shared.toggle(sender)
    }


    /// Opens the application web site (coteditor.com) in the default web browser.
    @IBAction func openWebSite(_ sender: Any?) {

        NSWorkspace.shared.open(AppWebURL.website.url)
    }


    /// Opens the bug report page in the default web browser.
    @IBAction func reportBug(_ sender: Any?) {

        NSWorkspace.shared.open(AppWebURL.issueTracker.url)
    }


    /// Opens a new bug report window.
    @IBAction func createBugReport(_ sender: Any?) {

        let report = IssueReport()

        // open as document
        do {
            let document = try (NSDocumentController.shared as! DocumentController).openUntitledDocument(content: report.template, title: report.title, display: true)
            document.setSyntax(name: SyntaxName.markdown)
        } catch {
            NSApp.presentError(error)
        }
    }


    // MARK: Private Methods

    // MARK: - Quick Draft (PRP 33)

    /// Registers the global hot key and hot-corner watcher, and observes defaults
    /// so the registration updates live when the user changes the setting.
    private func setupQuickDraft() {

        self.applyHotKeySettings()
        self.applyHotCornerSettings()

        // Re-apply whenever a relevant default changes (each block watches one value).
        self.hotKeyObservers = [
            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.quickDraftHotKeyEnabled] }) {
                    self?.applyHotKeySettings()
                }
            },
            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.quickDraftHotKeyKeyCode] }) {
                    self?.applyHotKeySettings()
                }
            },
            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.quickDraftHotKeyModifiers] }) {
                    self?.applyHotKeySettings()
                }
            },
            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.hotCornerEnabled] }) {
                    self?.applyHotCornerSettings()
                }
            },
            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.hotCornerSide] }) {
                    self?.applyHotCornerSettings()
                }
            },
        ]
    }


    private func applyHotKeySettings() {

        guard UserDefaults.standard[.quickDraftHotKeyEnabled] else {
            self.globalHotKey.unregister()
            return
        }

        let keyCode = UInt32(max(0, UserDefaults.standard[.quickDraftHotKeyKeyCode]))
        let modifierRaw = UInt(bitPattern: UserDefaults.standard[.quickDraftHotKeyModifiers])
        let modifiers = NSEvent.ModifierFlags(rawValue: modifierRaw)

        guard keyCode > 0, !modifiers.isEmpty else {
            self.globalHotKey.unregister()
            return
        }

        self.globalHotKey.register(keyCode: keyCode, modifiers: modifiers) { [weak self] in
            self?.newDocumentActivatingApplication(nil)
        }
    }


    private func applyHotCornerSettings() {

        guard UserDefaults.standard[.hotCornerEnabled] else {
            HotCornerWatcher.shared.stop()
            return
        }

        let corner = ScreenCorner(rawValue: UserDefaults.standard[.hotCornerSide]) ?? .bottomRight
        HotCornerWatcher.shared.start(corner: corner) { [weak self] in
            self?.newDocumentActivatingApplication(nil)
        }
    }


    private func setupStatusItem() {

        let item = NSStatusBar.system.statusItem(withLength: 36)

        // prefer the custom premium logo; fall back to an SF Symbol
        let image: NSImage?
        if let logo = NSImage(named: "StatusBarIcon") {
            // The glyph sits a couple pixels high in the menu bar; pad the top so the
            // centered image drops it down to align with the system status icons.
            let topInset: CGFloat = 2
            let padded = NSImage(size: NSSize(width: logo.size.width, height: logo.size.height + topInset))
            padded.lockFocus()
            logo.draw(in: NSRect(x: 0, y: 0, width: logo.size.width, height: logo.size.height))
            padded.unlockFocus()
            image = padded
        } else {
            image = NSImage(systemSymbolName: "pencil.and.scribble", accessibilityDescription: "CodeDraft")
        }
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = String(localized: "CodeDraft — drop a file to open it, or a folder for project mode",
                                      table: "MainMenu")

        let menu = NSMenu()
        menu.delegate = self
        self.statusMenu = menu
        self.populateStatusMenu(menu)

        if let button = item.button {
            let dropView = StatusBarDropView(frame: button.bounds, menu: menu)
            dropView.autoresizingMask = [.width, .height]
            button.addSubview(dropView)
        }

        self.statusItem = item
    }


    private func populateStatusMenu(_ menu: NSMenu, optionHeld: Bool = false) {

        menu.removeAllItems()

        let newItem = menu.addItem(withTitle: String(localized: "New Draft", defaultValue: "New Draft"),
                                   action: #selector(self.newDocumentActivatingApplication), keyEquivalent: "")
        newItem.target = self
        let openItem = menu.addItem(withTitle: String(localized: "Open…", table: "MainMenu"),
                                    action: #selector(self.openDocumentActivatingApplication), keyEquivalent: "")
        openItem.target = self

        // ── Favorites section ─────────────────────────────────────────────
        menu.addItem(.separator())

        let favHeader = NSMenuItem(title: String(localized: "Favorites", table: "MainMenu"),
                                   action: nil, keyEquivalent: "")
        favHeader.isEnabled = false
        if let starImage = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(paletteColors: [.systemYellow])
            favHeader.image = starImage.withSymbolConfiguration(config)
        }
        menu.addItem(favHeader)

        let currentFavorites = FavoritesManager.shared.favorites
        if currentFavorites.isEmpty {
            let emptyItem = NSMenuItem(title: String(localized: "No Favorites Yet", table: "MainMenu"),
                                       action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            if let starImage = NSImage(systemSymbolName: "star", accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor])
                emptyItem.image = starImage.withSymbolConfiguration(config)
            }
            menu.addItem(emptyItem)
        } else if optionHeld {
            for favorite in currentFavorites {
                let item = NSMenuItem(
                    title: String(localized: "Remove \"\(favorite.displayName)\"", table: "MainMenu"),
                    action: #selector(self.removeFavorite(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = favorite.url
                item.toolTip = favorite.url.path
                if let slashImage = NSImage(systemSymbolName: "star.slash", accessibilityDescription: nil) {
                    let config = NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])
                    item.image = slashImage.withSymbolConfiguration(config)
                }
                menu.addItem(item)
            }
        } else {
            for favorite in currentFavorites {
                let item = NSMenuItem(title: favorite.displayName,
                                      action: #selector(self.openFavorite(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = favorite.url
                item.toolTip = favorite.url.path
                if let docImage = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil) {
                    let config = NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor])
                    item.image = docImage.withSymbolConfiguration(config)
                }
                menu.addItem(item)
            }
        }

        let addItem = NSMenuItem(title: String(localized: "Add Current File", table: "MainMenu"),
                                 action: #selector(self.addCurrentFileToFavorites(_:)),
                                 keyEquivalent: "b")
        addItem.keyEquivalentModifierMask = [.command, .shift]
        addItem.target = self
        if let plusImage = NSImage(systemSymbolName: "star.badge.plus", accessibilityDescription: nil) {
            addItem.image = plusImage
        }
        let hasFrontmostFileURL = (NSDocumentController.shared.currentDocument as? Document)?.fileURL != nil
        addItem.isEnabled = hasFrontmostFileURL
        menu.addItem(addItem)
        // ── End Favorites section ──────────────────────────────────────────

        // ── Plugins section (PRP 32) ───────────────────────────────────────
        let pluginCommands = self.pluginManager.menuCommands()
        if !pluginCommands.isEmpty {
            menu.addItem(.separator())
            let pluginsHeader = NSMenuItem(title: String(localized: "Plugins", defaultValue: "Plugins"),
                                           action: nil, keyEquivalent: "")
            if let puzzle = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil) {
                pluginsHeader.image = puzzle
            }
            let submenu = NSMenu()
            for command in pluginCommands {
                let item = submenu.addItem(withTitle: command.title,
                                           action: #selector(self.runPluginCommand(_:)),
                                           keyEquivalent: "")
                item.target = self
                item.representedObject = command.commandID
                item.toolTip = command.pluginName
            }
            pluginsHeader.submenu = submenu
            menu.addItem(pluginsHeader)
        }
        // ── End Plugins section ─────────────────────────────────────────────

        menu.addItem(.separator())
        let header = NSMenuItem(title: String(localized: "Previous Files", table: "MainMenu"),
                                action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let history = self.recentHistoryEntries()
        if history.isEmpty {
            let empty = NSMenuItem(title: String(localized: "No Previous Files", table: "MainMenu"),
                                   action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for entry in history {
                let item = NSMenuItem(title: entry.title,
                                      action: #selector(self.openRecentDocument), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.url
                item.toolTip = entry.url.path
                let symbol = entry.isDraft ? "doc.text" : "clock.arrow.circlepath"
                if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                    let config = NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor])
                    item.image = image.withSymbolConfiguration(config)
                }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let settingsItem = menu.addItem(withTitle: String(localized: "Settings…", table: "MainMenu"),
                                        action: #selector(self.showSettingsWindow), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(.separator())

        // When the always-on menu-bar mode is on, the primary action just closes the editor and
        // keeps the icon; a secondary item quits for real. Off → a single plain Quit (PRP 36).
        if UserDefaults.standard[.keepInMenuBar] {
            let closeItem = menu.addItem(withTitle: String(localized: "Close CodeDraft", table: "MainMenu"),
                                         action: #selector(self.requestQuit), keyEquivalent: "")
            closeItem.target = self
            closeItem.toolTip = String(localized: "Close the windows but keep CodeDraft in the menu bar.",
                                       table: "MainMenu")
            let quitItem = menu.addItem(withTitle: String(localized: "Quit CodeDraft Completely", table: "MainMenu"),
                                        action: #selector(self.forceQuit), keyEquivalent: "")
            quitItem.target = self
        } else {
            let quitItem = menu.addItem(withTitle: String(localized: "Quit CodeDraft", table: "MainMenu"),
                                        action: #selector(self.forceQuit), keyEquivalent: "")
            quitItem.target = self
        }
    }


    /// A single row of the status-menu history — a draft you created or a file you opened.
    private struct HistoryEntry {

        var url: URL
        var title: String
        var date: Date
        var isDraft: Bool
    }


    /// The unified "Previous Files" history: drafts you created/edited (from the archive snapshot)
    /// merged with files you opened from disk (macOS recents), de-duplicated and newest-first.
    private func recentHistoryEntries(limit: Int = 15) -> [HistoryEntry] {

        var entries: [HistoryEntry] = []
        var seen: Set<URL> = []

        // Drafts you created/edited — the archive *is* the "files created" history.
        for draft in self.cachedDraftHistory where seen.insert(draft.url.standardizedFileURL).inserted {
            entries.append(HistoryEntry(url: draft.url, title: draft.title,
                                        date: draft.modifiedAt, isDraft: true))
        }

        // Files you opened from disk, skipping archive drafts (already covered above).
        for url in NSDocumentController.shared.recentDocumentURLs {
            guard !DraftManager.shared.isDraftURL(url),
                  seen.insert(url.standardizedFileURL).inserted else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            entries.append(HistoryEntry(url: url, title: url.lastPathComponent,
                                        date: date, isDraft: false))
        }

        return Array(entries.sorted { $0.date > $1.date }.prefix(limit))
    }


    /// Reloads the draft-archive snapshot, then rebuilds the status menu so freshly created or
    /// edited drafts appear immediately instead of only on the next time the menu is opened.
    private func refreshDraftHistory() {

        Task { @MainActor in
            self.cachedDraftHistory = await DraftManager.shared.allDrafts()
            if let menu = self.statusMenu {
                self.populateStatusMenu(menu, optionHeld: NSEvent.modifierFlags.contains(.option))
            }
        }
    }


    /// Opens the document carried by the menu item's `representedObject` URL.
    @objc private func openRecentDocument(_ sender: NSMenuItem) {

        guard let url = sender.representedObject as? URL else { return }

        NSApp.activate(ignoringOtherApps: true)
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }


    /// Opens the favorite file carried by the menu item's `representedObject` URL.
    @objc func openFavorite(_ sender: NSMenuItem) {

        guard let url = sender.representedObject as? URL else { return }

        NSApp.activate(ignoringOtherApps: true)
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }


    /// Invokes a plugin-contributed command from the status menu (PRP 32).
    @objc func runPluginCommand(_ sender: NSMenuItem) {

        guard let commandID = sender.representedObject as? String else { return }
        NSApp.activate(ignoringOtherApps: true)
        self.pluginManager.invoke(commandID: commandID)
    }


    /// Adds the current frontmost document's file URL to favorites.
    @objc func addCurrentFileToFavorites(_ sender: Any?) {

        guard let document = NSDocumentController.shared.currentDocument as? Document,
              let fileURL = document.fileURL else { return }

        FavoritesManager.shared.add(url: fileURL)
    }


    /// Removes the favorite whose URL is carried by the menu item's `representedObject`.
    @objc func removeFavorite(_ sender: NSMenuItem) {

        guard let url = sender.representedObject as? URL else { return }

        FavoritesManager.shared.remove(url: url)
    }


    /// Registers (or unregisters) the app as a login item to match the `keepInMenuBar` setting —
    /// staying in the menu bar and relaunching at login are one user choice (PRP 36). Idempotent.
    private func syncLoginItem() {

        do {
            let isEnabled = SMAppService.mainApp.status == .enabled
            if UserDefaults.standard[.keepInMenuBar] {
                if !isEnabled { try SMAppService.mainApp.register() }
            } else if isEnabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Logger.app.error("login item sync failed: \(error.localizedDescription)")
        }
    }


    /// Prepares the main menu.
    /// Strips the text-editing submenus macOS auto-injects into the Edit menu that don't belong in
    /// a code editor — **Speech**, **Spelling and Grammar**, and **AutoFill**. AppKit inserts these
    /// at runtime (they aren't in the storyboard), so they're removed here and re-checked on every
    /// `menuNeedsUpdate(_:)`. Detection uses the stable Obj-C selectors of the child items, with a
    /// title fallback for AutoFill (which exposes no public selector).
    private func removeInjectedEditMenuItems(from menu: NSMenu) {

        let killSelectors: Set<Selector> = [Selector(("startSpeaking:")),    // Speech
                                            Selector(("showGuessPanel:"))]   // Spelling and Grammar

        for item in menu.items.reversed() {
            guard let submenu = item.submenu else { continue }
            let unwanted = submenu.items.contains { $0.action.map(killSelectors.contains) ?? false }
                || item.title == "AutoFill"
            if unwanted {
                menu.removeItem(item)
            }
        }
    }


    private func prepareMainMenu() {

        // Don't crash the launch if the main menu somehow failed to load — degrade gracefully.
        guard NSApp.mainMenu != nil else {
            return Logger.app.error("Main menu is not loaded; skipping menu preparation.")
        }

        guard self.menuUpdateObservers.isEmpty else { return assertionFailure() }

        // add the Keyboard Shortcuts cheatsheet to the Help menu (⇧⌘/)
        if let helpMenu = NSApp.helpMenu ?? NSApp.mainMenu?.items.last?.submenu {
            let item = NSMenuItem(title: String(localized: "Keyboard Shortcuts", table: "MainMenu"),
                                  action: #selector(showKeyboardShortcuts), keyEquivalent: "/")
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = self
            helpMenu.insertItem(item, at: 0)
            helpMenu.insertItem(.separator(), at: 1)
        }

        self.syntaxesMenu?.delegate = self

        // Locate the Edit menu (the submenu owning the standard Paste command) and become its
        // delegate so we can strip the submenus macOS auto-injects on every display.
        if let editMenu = NSApp.mainMenu?.items
            .compactMap(\.submenu)
            .first(where: { $0.items.contains { $0.action == Selector(("paste:")) } })
        {
            self.editMenu = editMenu
            editMenu.delegate = self
            self.removeInjectedEditMenuItems(from: editMenu)
        }

        if let encodingsMenu = self.encodingsMenu {
            self.updateEncodingMenu(encodingsMenu)
        } else {
            Logger.app.error("Encodings menu outlet is not connected.")
        }

        self.lineEndingsMenu?.items = LineEnding.allCases.map { lineEnding in
            let item = NSMenuItem()
            item.title = "\(lineEnding.description) (\(lineEnding.label))"
            item.tag = lineEnding.index
            item.action = #selector(Document.changeLineEnding(_:))
            item.isHidden = !lineEnding.isBasic
            item.keyEquivalentModifierMask = lineEnding.isBasic ? [] : [.option]

            return item
        }

        self.menuUpdateObservers = [
            Task { [weak self] in
                for await names in Observations({ SyntaxManager.shared.settingNames }) {
                    let action = #selector((any SyntaxChanging).changeSyntax)
                    let noneItem = NSMenuItem(title: String(localized: "SyntaxName.none", defaultValue: "None"), action: action, keyEquivalent: "")
                    noneItem.representedObject = SyntaxName.none
                    let items = names.map { name in
                        let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                        item.representedObject = name
                        return item
                    }

                    self?.syntaxesMenu?.items = [
                        noneItem,
                        .separator()
                    ] + items
                }
            },

            Task { [weak self] in
                for await names in Observations({ ThemeManager.shared.settingNames }) {
                    self?.themesMenu?.items = names
                        .map { NSMenuItem(title: $0, action: #selector((any ThemeChanging).changeTheme), keyEquivalent: "") }
                }
            },

            Task { [weak self] in
                for await _ in Observations({ UserDefaults.standard[.theme] }) {
                    self?.applyThemeAccent()
                }
            },

        ]

        if let snippetMenu = self.snippetMenu {
            SnippetManager.shared.menu = snippetMenu
        } else {
            Logger.app.error("Snippet menu outlet is not connected.")
        }

        // build Unicode normalization menu items
        self.normalizationMenu?.items = (UnicodeNormalizationForm.standardForms + [nil] +
                                         UnicodeNormalizationForm.modifiedForms)
        .map { form in
            guard let form else { return .separator() }

            let item = NSMenuItem()
            item.title = form.localizedName
            item.action = #selector(EditorTextView.normalizeUnicode(_:))
            item.representedObject = form
            item.tag = form.tag  // for the shortcut customization
            item.toolTip = form.localizedDescription
            return item
        }
    }
}


extension AppDelegate: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {

        switch menu {
            case self.editMenu:
                self.removeInjectedEditMenuItems(from: menu)
            case self.statusMenu:
                let optionHeld = NSEvent.modifierFlags.contains(.option)
                self.populateStatusMenu(menu, optionHeld: optionHeld)
                self.refreshDraftHistory()
            case self.encodingsMenu:
                self.updateEncodingMenu(menu, checksDocument: true)
            case self.syntaxesMenu:
                menu.items.forEach { $0.isHidden = false }
                if NSApp.target(forAction: #selector((any SyntaxChanging).changeSyntax)) == nil {
                    let hiddenSyntaxes = Set(UserDefaults.standard[.hiddenSyntaxes])
                    for item in menu.items {
                        if let name = item.representedObject as? String {
                            item.isHidden = hiddenSyntaxes.contains(name)
                        }
                    }
                }
            default:
                break
        }
    }


    func menuDidClose(_ menu: NSMenu) {

        if menu === self.statusMenu, let statusMenu = self.statusMenu {
            self.populateStatusMenu(statusMenu, optionHeld: false)
        }
    }


    /// Updates the Text Encoding menu.
    ///
    /// By considering the document, if the document's file encoding isn't already in the list, it is inserted at the top of the list.
    ///
    /// - Parameters:
    ///   - menu: The menu to update.
    ///   - checksDocument: `true` to consider the currently targeted document.
    private func updateEncodingMenu(_ menu: NSMenu, checksDocument: Bool = false) {

        let action = #selector((any EncodingChanging).changeEncoding)
        var fileEncodings = EncodingManager.shared.fileEncodings

        if checksDocument,
           let document = NSApp.target(forAction: action) as? Document,
           !fileEncodings.contains(document.fileEncoding)
        {
            fileEncodings.insert(contentsOf: [document.fileEncoding, nil], at: 0)
        }

        menu.items = fileEncodings.map { fileEncoding in
            switch fileEncoding {
                case .some(let fileEncoding):
                    let item = NSMenuItem()
                    item.title = fileEncoding.localizedName
                    item.action = action
                    item.representedObject = fileEncoding
                    return item
                case .none:
                    return .separator()
            }
        } + [
            .separator(),
            NSMenuItem(title: String(localized: "Customize Encodings List…", table: "MainMenu"),
                       systemImage: "square.and.pencil", action: #selector(showEncodingsListEditor)),
        ]
    }
}


// MARK: - Status Bar Drop View

/// Transparent overlay on the status-bar button that pops the menu on click and
/// opens dropped files (or folders, as a project) on drop.
@MainActor private final class StatusBarDropView: NSView {

    private let dropMenu: NSMenu

    /// Whether the current drag session carries file URLs. Computed once when the drag
    /// enters and reused for every `draggingUpdated`, so the pasteboard is never re-read
    /// on each hover event — repeated reads can re-materialize promised/cloud files and
    /// balloon memory without ever opening a window.
    private var acceptsCurrentDrag = false

    /// URLs whose open is currently in flight, so a repeated/duplicate drop of the
    /// same file can't stack overlapping opens (a suspected runaway path).
    private var openingURLs = Set<URL>()

    init(frame: NSRect, menu: NSMenu) {

        self.dropMenu = menu
        super.init(frame: frame)
        self.registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }


    override func mouseDown(with event: NSEvent) {

        self.dropMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: self.bounds.height + 4), in: self)
    }


    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {

        // Read the pasteboard exactly once per drag session.
        self.acceptsCurrentDrag = self.hasFileURLs(in: sender)
        return self.acceptsCurrentDrag ? .copy : []
    }


    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {

        // Reuse the cached verdict — no pasteboard access on hover.
        self.acceptsCurrentDrag ? .copy : []
    }


    override func draggingExited(_ sender: (any NSDraggingInfo)?) {

        self.acceptsCurrentDrag = false
    }


    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {

        defer { self.acceptsCurrentDrag = false }
        let urls = sender.draggingPasteboard
            .readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        Logger.drop.notice("drop: \(urls.count, privacy: .public) url(s): \(urls.map(\.lastPathComponent).joined(separator: ", "), privacy: .public)")
        guard !urls.isEmpty else { return false }

        // Skip any URL whose open is still in flight — guards against a duplicate/looping drop.
        let fresh = urls.filter { self.openingURLs.insert($0).inserted }
        if fresh.isEmpty {
            Logger.drop.notice("drop ignored — all url(s) already opening")
            return true
        }

        NSApp.activate(ignoringOtherApps: true)
        for url in fresh {
            Logger.drop.notice("open begin: \(url.path, privacy: .public)")
            // a directory URL opens as a DirectoryDocument (project mode); a file opens normally
            Task {
                do {
                    _ = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
                    Logger.drop.notice("open done: \(url.lastPathComponent, privacy: .public)")
                } catch {
                    Logger.drop.error("open FAILED: \(url.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                }
                self.openingURLs.remove(url)
            }
        }
        return true
    }


    private func hasFileURLs(in sender: any NSDraggingInfo) -> Bool {

        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }
}


// MARK: - Private Extensions

private extension NSPanel {

    /// Instantiates a panel with a SwiftUI view.
    ///
    /// - Parameters:
    ///   - view: The SwiftUI view.
    ///   - hidesTitleButtons: If `true`, the close/miniaturize/zoom buttons are hidden.
    ///   - title: The window title mainly for the accessibility.
    convenience init(view: some View, hidesTitleButtons: Bool = false, title: String? = nil) {

        let viewController = NSHostingController(rootView: view)
        viewController.safeAreaRegions = []

        self.init(contentViewController: viewController)

        self.styleMask = [.closable, .titled, .fullSizeContentView]
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.hidesOnDeactivate = false
        self.setContentSize(viewController.view.intrinsicContentSize)
        if title == nil {
            self.toolbar = NSToolbar()
        }

        if hidesTitleButtons {
            self.standardWindowButton(.closeButton)?.isHidden = true
            self.standardWindowButton(.miniaturizeButton)?.isHidden = true
            self.standardWindowButton(.zoomButton)?.isHidden = true
        }

        if let title {
            self.title = title
        }

        self.center()
    }
}


private extension UnicodeNormalizationForm {

    /// Unique identifier for menu item.
    var tag: Int {

        Self.allCases.firstIndex(of: self)!
    }
}
