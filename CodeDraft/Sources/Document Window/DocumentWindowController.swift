//
//  DocumentWindowController.swift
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
import Combine
import SwiftUI
import UniformTypeIdentifiers
import Defaults
import ControlUI
import URLUtils

enum SyntaxMenuTag: Int {
    
    case recentItem = 1
}


final class DocumentWindowController: NSWindowController, NSWindowDelegate {
    
    // MARK: Public Properties
    
    var isWhitePaper = false {
        
        didSet {
            guard isWhitePaper || oldValue else { return }
            
            self.setDocumentEdited(!isWhitePaper)
        }
    }
    
    
    @objc dynamic weak var fileDocument: DataDocument? {
        
        didSet {
            if fileDocument != oldValue {
                self.updateDocument(fileDocument)
            }
        }
    }
    
    
    // MARK: Private Properties
    
    private var directoryDocument: DirectoryDocument?
    private var isDirectoryDocument: Bool
    
    private var windowAutosaveName: NSWindow.FrameAutosaveName
    private var needsManualOnAppear = false
    private var uniqueDirectory: String?
    
    private lazy var editedIndicator: NSView = NSHostingView(rootView: EditedIndicator())
    
    private var opacityObserver: AnyCancellable?
    private var appearanceModeObserver: AnyCancellable?
    private var fileDocumentNameObserver: AnyCancellable?
    private var documentObservers: [NotificationCenter.ObservationToken] = []
    
    private var documentSyntaxObserver: Task<Void, Never>?
    private var markdownPreviewObserver: Task<Void, Never>?
    private var syntaxNamesObserver: Task<Void, Never>?
    private var syntaxDefaultsObserver: AnyCancellable?
    private weak var syntaxPopUpButton: NSPopUpButton?
    private weak var previousDocumentHistoryMenu: NSMenu?
    private weak var forwardDocumentHistoryMenu: NSMenu?

    /// Shared field editor that strips AppKit's injected AutoFill / Services submenus from the
    /// context menus of plain text fields in this window (e.g. the find bar).
    private lazy var prunedFieldEditor: PrunedFieldEditor = {
        let editor = PrunedFieldEditor()
        editor.isFieldEditor = true
        return editor
    }()


    // MARK: Lifecycle
    
    required init(document: DataDocument? = nil, directoryDocument: DirectoryDocument? = nil) {
        
        assert(document != nil || directoryDocument != nil)
        
        self.fileDocument = document
        self.directoryDocument = directoryDocument
        self.isDirectoryDocument = (directoryDocument != nil)
        
        // store own autosave name
        // -> `NSWindowController.windowFrameAutosaveName` doesn't work
        //    if multiple window instances have the same name (2024-10, macOS 15).
        self.windowAutosaveName = self.isDirectoryDocument ? "DirectoryDocument" : "Document"
        
        let viewController = WindowContentViewController(document: document, directoryDocument: directoryDocument)
        let window = DocumentWindow(contentViewController: viewController)
        window.styleMask.update(with: .fullSizeContentView)
        window.animationBehavior = .documentWindow
        window.setFrameAutosaveName(self.windowAutosaveName)
        
        if self.isDirectoryDocument {
            window.tabbingMode = .disallowed
        }
        
        // set window size
        if let frameSize = Self.userFrameSize(for: window) {
            window.setFrame(NSRect(origin: window.frame.origin, size: frameSize), display: false)
        }
        
        // cascade window position
        // -> Don't use `NSApp.mainWindow` since it returns `nil` when the app is inactive. (2025-04)
        if let lastWindow = NSApp.orderedDocuments.lazy
            .compactMap(\.windowControllers.first?.window)
            .first(where: \.isVisible)
        {
            let referenceFrame = lastWindow.cascadingReferenceFrame
            let cascadingPoint = window.cascadeTopLeft(from: referenceFrame.topLeft)
            window.cascadeTopLeft(from: cascadingPoint)
        }
        
        super.init(window: window)

        // title-bar pin button (Window ▸ Keep on Top, but always visible)
        window.installKeepOnTopButton()

        self.updateDocument(document)
        
        window.delegate = self
        
        // setup toolbar
        let toolbar = NSToolbar(identifier: self.isDirectoryDocument ? .directoryDocument : .document)
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.delegate = self
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        
        // observe opacity setting change
        // -> Keep opaque when the window was created as a browsing window (the right side ones in the browsing mode).
        if document?.isInViewingMode != true {
            self.opacityObserver = UserDefaults.standard.publisher(for: .windowAlpha, initial: true)
                .assign(to: \.backgroundAlpha, on: window)
        }
        
        // observe appearance setting change
        self.appearanceModeObserver = UserDefaults.standard.publisher(for: .documentAppearance, initial: true)
            .map { value in
                switch value {
                    case .default: nil
                    case .light: NSAppearance(named: .aqua)
                    case .dark: NSAppearance(named: .darkAqua)
                }
            }
            .assign(to: \.appearance, on: window)
        
        // observe for syntax line-up change
        self.syntaxNamesObserver = Task { [weak self] in
            for await _ in Observations({ SyntaxManager.shared.settingNames }) {
                self?.buildSyntaxPopUpButton()
            }
        }
        self.syntaxDefaultsObserver = Publishers.Merge(UserDefaults.standard.publisher(for: .recentSyntaxNames),
                                                       UserDefaults.standard.publisher(for: .hiddenSyntaxes))
            .sink { [weak self] _ in self?.buildSyntaxPopUpButton() }
        
        // observe documents to update window title
        self.documentObservers = [
            NotificationCenter.default.addObserver(for: NSDocument.DidChangeFileURLMessage.self) { [weak self] _ in self?.invalidateUniqueDirectory() },
            NotificationCenter.default.addObserver(for: NSDocument.DidMakeWindowMessage.self) { [weak self] _ in self?.invalidateUniqueDirectory() },
        ]
    }
    
    
    required init?(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        self.documentSyntaxObserver?.cancel()
        self.syntaxNamesObserver?.cancel()
    }
    
    
    // MARK: Window Controller Methods
    
    override unowned(unsafe) var document: AnyObject? {
        
        didSet {
            if let document = document as? DataDocument {
                self.fileDocument = document
            }
        }
    }
    
    
    override func setDocumentEdited(_ dirtyFlag: Bool) {
        
        self.window?.tab.accessoryView = dirtyFlag ? self.editedIndicator : nil
        
        super.setDocumentEdited(self.isWhitePaper ? false : dirtyFlag)
    }
    
    
    override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        
        if let uniqueDirectory {
            displayName + " \u{2014} " + uniqueDirectory  // EM DASH
        } else {
            displayName
        }
    }
    
    
    override func synchronizeWindowTitleWithDocumentName() {
        
        super.synchronizeWindowTitleWithDocumentName()
        
        if self.isDirectoryDocument {
            // display current document title as window subtitle
            self.window?.subtitle = self.fileDocument?.fileURL?.lastPathComponent
                ?? self.fileDocument?.displayName
                ?? ""
        }
    }
    
    
    // MARK: Window Delegate
    
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        
        guard let frameSize = Self.userFrameSize(for: window) else { return newFrame }
        
        var frame = window.frame
        if frameSize.width != frame.width {
            frame.size.width = frameSize.width
        }
        
        if frameSize.height != frame.height {
            frame.origin.y = frame.minY - (frameSize.height - frame.height)
            frame.size.height = frameSize.height
        }
        
        return (frame.size != newFrame.size) ? frame : newFrame
    }
    
    
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {

        // Hand plain text fields a field editor that prunes AppKit's injected AutoFill / Services
        // submenus. Search and secure fields keep their native editors (special menus / secure entry).
        guard !(client is NSSearchField), !(client is NSSecureTextField) else { return nil }

        return self.prunedFieldEditor
    }


    func windowDidResize(_ notification: Notification) {

        self.saveWindowFrame()
    }
    
    
    func windowDidMove(_ notification: Notification) {

        self.saveWindowFrame()
    }


    func windowDidResignKey(_ notification: Notification) {

        // Editing a file then clicking away should flush it to disk *now*, instead of waiting up
        // to `autosavingDelay` (5 s; set in `DocumentController`). This matches the user expectation
        // that losing focus autosaves. The "— Edited" title marker stays until an explicit ⌘S — that
        // is standard macOS Auto-Save behavior and is intentionally kept.
        // Untitled scratch is covered separately by its own 60 s draft-archive timer, so we only
        // force-save real documents that have pending changes.
        guard
            let document = self.fileDocument as? Document,
            document.hasUnautosavedChanges
        else { return }

        Task {
            try? await document.autosave(withImplicitCancellability: false)
        }
    }


    func windowWillMiniaturize(_ notification: Notification) {
        
        // Workaround issue `viewWillAppear()` and `viewDidAppear()` are not invoked
        // on de-miniaturization when the window was initially miniaturized (2024-10, macOS 15, FB15331763)
        if self.window?.isVisible == false {
            self.needsManualOnAppear = true
        }
    }
    
    
    func windowDidDeminiaturize(_ notification: Notification) {
        
        if self.needsManualOnAppear {
            self.contentViewController?.performOnAppearProcedure()
            self.needsManualOnAppear = false
        }
    }
    
    
    func windowWillEnterFullScreen(_ notification: Notification) {
        
        self.window?.isOpaque = true
    }
    
    
    func windowWillEnterVersionBrowser(_ notification: Notification) {
        
        self.window?.isOpaque = true
    }
    
    
    func windowWillExitFullScreen(_ notification: Notification) {
        
        self.restoreWindowOpacity()
    }
    
    
    func windowWillExitVersionBrowser(_ notification: Notification) {
        
        self.restoreWindowOpacity()
    }
    
    
    // MARK: Private Methods
    
    /// Returns the user-defined frame size for the given window, if set.
    ///
    /// - Parameter window: The window to calculate the user-defined frame size for.
    /// - Returns: The user-defined frame size, or `nil` if no size is set.
    private static func userFrameSize(for window: NSWindow) -> NSSize? {
        
        let minSize = NSSize(width: max(window.minSize.width, 1),
                             height: max(window.minSize.height, 1))
        
        let width = UserDefaults.standard[.windowWidth]
            .flatMap { $0 > 0 ? max($0, minSize.width) : nil }
        let height = UserDefaults.standard[.windowHeight]
            .flatMap { $0 > 0 ? max($0, minSize.height) : nil }
        
        guard width != nil || height != nil else { return nil }
        
        return NSSize(width: width ?? window.frame.width,
                      height: height ?? window.frame.height)
    }
    
    
    /// Updates document by passing it to the content view controller and updating the observation.
    ///
    /// - Parameter document: The new document.
    private func updateDocument(_ document: DataDocument?) {
        
        if let viewController = self.contentViewController as? WindowContentViewController, viewController.document != document {
            viewController.document = document
        }
        
        self.fileDocumentNameObserver = nil
        if self.isDirectoryDocument {
            self.fileDocumentNameObserver = document?.publisher(for: \.fileURL, options: .initial)
                .sink { [weak self] _ in self?.synchronizeWindowTitleWithDocumentName() }
        }
        
        // observe document's syntax change for toolbar
        self.documentSyntaxObserver?.cancel()
        self.markdownPreviewObserver?.cancel()
        if let document = document as? Document {
            self.syntaxPopUpButton?.isEnabled = true
            self.documentSyntaxObserver = Task { [weak self] in
                for await syntaxName in Observations({ document.syntaxName }) {
                    self?.selectSyntaxPopUpItem(with: syntaxName)
                    self?.updateMarkdownToggleItem(syntaxName: syntaxName, showsPreview: document.showsMarkdownPreview)
                }
            }
            self.markdownPreviewObserver = Task { [weak self] in
                for await showsPreview in Observations({ document.showsMarkdownPreview }) {
                    self?.updateMarkdownToggleItem(syntaxName: document.syntaxName, showsPreview: showsPreview)
                }
            }
        } else {
            self.syntaxPopUpButton?.isEnabled = false
            self.updateMarkdownToggleItem(syntaxName: nil, showsPreview: false)
        }
    }


    /// Updates the Markdown reading-mode toolbar item: enabled only for Markdown documents,
    /// its on/off state mirroring whether the document is currently in reading mode.
    private func updateMarkdownToggleItem(syntaxName: String?, showsPreview: Bool) {

        guard let toolbar = self.window?.toolbar else { return }

        let isMarkdown = (syntaxName == SyntaxName.markdown)
        for item in toolbar.items where item.itemIdentifier == .markdownToggle {
            item.isEnabled = isMarkdown
            if let statable = item as? StatableToolbarItem {
                statable.state = showsPreview ? .on : .off
            }
        }
    }
    
    
    /// Saves the current window frame.
    ///
    /// Workaround the issue that window frame is not saved automatically.
    private func saveWindowFrame() {
        
        assert(self.isWindowLoaded)
        
        self.window?.saveFrame(usingName: self.windowAutosaveName)
    }
    
    
    /// Restores the window opacity.
    private func restoreWindowOpacity() {
        
        (self.window as? DocumentWindow)?.applyBackgroundOpacity()
    }
    
    
    /// Updates `uniqueDirectory`.
    private func invalidateUniqueDirectory() {
        
        // apply unique folder name to the window title
        let fileURLs = NSApp.windows
            .compactMap(\.windowController)
            .compactMap { $0.document as? NSDocument }
            .compactMap(\.fileURL)
        
        let uniqueDirectory = (self.document as? NSDocument)?.fileURL?
            .firstUniqueDirectoryURL(in: fileURLs)
            .map { FileManager.default.displayName(atPath: $0.path(percentEncoded: false)) }
        
        guard uniqueDirectory != self.uniqueDirectory else { return }
        
        self.uniqueDirectory = uniqueDirectory
        self.synchronizeWindowTitleWithDocumentName()
    }
    
    
    /// Builds syntax pop-up menu in toolbar.
    private func buildSyntaxPopUpButton() {
        
        guard let menu = self.syntaxPopUpButton?.menu else { return }
        
        let syntaxNames = SyntaxManager.shared.settingNames
        let recentSyntaxNames = UserDefaults.standard[.recentSyntaxNames]
        let action = #selector((any SyntaxChanging).changeSyntax)
        
        menu.removeAllItems()
        
        let noneItem = NSMenuItem(title: String(localized: "SyntaxName.none", defaultValue: "None"), action: action, keyEquivalent: "")
        noneItem.representedObject = SyntaxName.none
        
        menu.addItem(noneItem)
        menu.addItem(.separator())
        
        if !recentSyntaxNames.isEmpty {
            let title = String(localized: "Toolbar.syntax.menu.recentlyUsed.label",
                               defaultValue: "Recently Used", table: "Document", comment: "menu item header")
            menu.addItem(.sectionHeader(title: title))
            
            menu.items += recentSyntaxNames.reversed()
                .map { name in
                    let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                    item.representedObject = name
                    item.tag = SyntaxMenuTag.recentItem.rawValue
                    return item
                }
            menu.addItem(.separator())
        }
        
        menu.items += syntaxNames
            .map { name in
                let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                item.representedObject = name
                return item
            }
        
        if let document = self.fileDocument as? Document {
            self.selectSyntaxPopUpItem(with: document.syntaxName)
        }
    }
    
    
    /// Selects the given syntax in the syntax pop-up button for the toolbar.
    ///
    /// - Parameter syntaxName: The name of the syntax to select.
    private func selectSyntaxPopUpItem(with syntaxName: String) {
        
        guard
            let popUpButton = self.syntaxPopUpButton,
            let menu = popUpButton.menu
        else { return }
        
        let deletedTag = -1
        
        // remove deleted items
        menu.items.removeAll { $0.tag == deletedTag }
        
        // deselect current one
        popUpButton.selectItem(at: -1)
        
        let index = popUpButton.indexOfItem(withRepresentedObject: syntaxName)
        if index >= 0 {
            popUpButton.selectItem(at: index)
            
        } else {
            // insert item by adding Deleted item section
            menu.insertItem(.init(title: syntaxName, action: nil, keyEquivalent: ""), at: 1)
            menu.item(at: 1)?.tag = deletedTag
            popUpButton.selectItem(at: 1)
            
            let title = String(localized: "Toolbar.syntax.menu.deleted.label",
                               defaultValue: "Deleted", table: "Document", comment: "menu item header")
            menu.insertItem(.sectionHeader(title: title), at: 1)
            menu.item(at: 1)?.tag = deletedTag
            
            menu.insertItem(.separator(), at: 1)
            menu.item(at: 1)?.tag = deletedTag
        }
    }
}


private extension NSViewController {
    
    /// Recursively invokes `viewWillAppear()` and `viewDidAppear()`.
    ///
    /// Workaround the issue `viewWillAppear()` and `viewDidAppear()` are not invoked
    /// on de-miniaturization when the window was initially miniaturized (2024-10, macOS 15, FB15331763).
    func performOnAppearProcedure() {
        
        // proceed only when the view is shown
        guard self.viewIfLoaded?.isHiddenOrHasHiddenAncestor == false else { return }
        
        self.viewWillAppear()
        self.viewDidAppear()
        
        for child in self.children {
            child.performOnAppearProcedure()
        }
    }
}


// MARK: - Toolbar

private extension NSToolbar.Identifier {
    
    static let document = Self("Document2")
    static let directoryDocument = Self("DirectoryDocument")
}


private extension NSToolbarItem.Identifier {
    
    private static let prefix = "com.coteditor.CotEditor.ToolbarItem."
    
    
    static let documentHistory = Self(Self.prefix + "documentHistory")
    static let previousDocumentHistory = Self(Self.prefix + "previousDocumentHistory")
    static let forwardDocumentHistory = Self(Self.prefix + "forwardDocumentHistory")
    
    static let syntax = Self(Self.prefix + "syntaxStyle")
    static let inspector = Self(Self.prefix + "inspector")
    
    static let textSize = Self(Self.prefix + "textSize")
    static let smaller = Self(Self.prefix + "smaller")
    static let bigger = Self(Self.prefix + "bigger")

    static let indent = Self(Self.prefix + "indent")
    static let shiftLeft = Self(Self.prefix + "shiftLeft")
    static let shiftRight = Self(Self.prefix + "shiftRight")
    
    static let comment = Self(Self.prefix + "comment")
    
    static let tabStyle = Self(Self.prefix + "tabStyle")
    static let invisibles = Self(Self.prefix + "invisibles")
    static let wrapLines = Self(Self.prefix + "wrapLines")
    static let indentGuides = Self(Self.prefix + "indentGuides")
    
    static let keepOnTop = Self(Self.prefix + "keepOnTop")
    static let editable = Self(Self.prefix + "editable")
    static let markdownToggle = Self(Self.prefix + "markdownToggle")
    static let emojiAndSymbols = Self(Self.prefix + "emojiAndSymbols")
    static let fonts = Self(Self.prefix + "fonts")
    static let find = Self(Self.prefix + "find")
    static let share = Self(Self.prefix + "share")
    static let runner = Self(Self.prefix + "runner")
    static let draftSearch = Self(Self.prefix + "draftSearch")
}


extension DocumentWindowController: NSToolbarDelegate {
    
    private var immovableDirectoryIdentifiers: [NSToolbarItem.Identifier] {
        
        [
            .flexibleSpace,
            .toggleSidebar,
            .sidebarTrackingSeparator,
        ]
    }
    
    
    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        
        Set(self.isDirectoryDocument ? self.immovableDirectoryIdentifiers : []).union([
            .inspectorTrackingSeparator,
            .flexibleSpace,
            .inspector,
        ])
    }
    
    
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        
        let directoryIdentifiers = self.isDirectoryDocument ? self.immovableDirectoryIdentifiers + [.documentHistory] : []
        
        return directoryIdentifiers + [
            .syntax,
            .runner,
            .markdownToggle,
            .draftSearch,
            .inspectorTrackingSeparator,
            .flexibleSpace,
            .inspector,
        ]
    }
    
    
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        
        let directoryIdentifiers = self.isDirectoryDocument ? self.immovableDirectoryIdentifiers + [.documentHistory] : []
        
        var identifiers = directoryIdentifiers + [
            .syntax,
            .inspector,
            .textSize,
            .indent,
            .comment,
            .tabStyle,
            .wrapLines,
            .invisibles,
            .indentGuides,
            .keepOnTop,
            .editable,
            .markdownToggle,
            .emojiAndSymbols,
            .fonts,
            .find,
            .runner,
            .draftSearch,
            .writingToolsItemIdentifier,
            .share,
            .space,
            .flexibleSpace,
        ]
        
        if !NSWritingToolsCoordinator.isWritingToolsAvailable {
            identifiers.removeAll { $0 == .writingToolsItemIdentifier }
        }
        
        return identifiers
    }
    
    
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        
        switch itemIdentifier {
            case .toggleSidebar:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.autovalidates = true
                return item
                
            case .documentHistory:
                let previousMenu = NSMenu()
                previousMenu.delegate = self
                self.previousDocumentHistoryMenu = previousMenu
                
                let previousItem = NSMenuToolbarItem(itemIdentifier: .previousDocumentHistory)
                previousItem.label = String(localized: "Toolbar.documentHistory.previous.label",
                                            defaultValue: "Previous", table: "Document")
                previousItem.toolTip = String(localized: "Toolbar.documentHistory.previous.tooltip",
                                              defaultValue: "Go to the previous document", table: "Document")
                previousItem.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: previousItem.label)
                previousItem.action = #selector(DirectoryDocument.navigatePreviousDocumentHistory)
                previousItem.autovalidates = true
                previousItem.showsIndicator = false
                previousItem.menu = previousMenu
                
                let forwardMenu = NSMenu()
                forwardMenu.delegate = self
                self.forwardDocumentHistoryMenu = forwardMenu
                
                let forwardItem = NSMenuToolbarItem(itemIdentifier: .forwardDocumentHistory)
                forwardItem.label = String(localized: "Toolbar.documentHistory.forward.label",
                                           defaultValue: "Forward", table: "Document")
                forwardItem.toolTip = String(localized: "Toolbar.documentHistory.forward.tooltip",
                                             defaultValue: "Go to the next document", table: "Document")
                forwardItem.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: forwardItem.label)
                forwardItem.action = #selector(DirectoryDocument.navigateForwardDocumentHistory)
                forwardItem.autovalidates = true
                forwardItem.showsIndicator = false
                forwardItem.menu = forwardMenu
                
                let item = NSToolbarItemGroup(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.controlRepresentation = .expanded
                item.selectionMode = .momentary
                item.isNavigational = true
                item.label = String(localized: "Toolbar.documentHistory.label",
                                    defaultValue: "History", table: "Document")
                item.toolTip = String(localized: "Toolbar.documentHistory.tooltip",
                                      defaultValue: "Go back or forward in document history", table: "Document")
                item.subitems = [previousItem, forwardItem]
                item.action = #selector(DirectoryDocument.navigateDocumentHistory(_:))
                return item
                
            case .syntax:
                let popUpButton = NSPopUpButton()
                popUpButton.bezelStyle = .toolbar
                popUpButton.isEnabled = (self.fileDocument is Document)
                self.syntaxPopUpButton = popUpButton
                self.buildSyntaxPopUpButton()
                
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.label = String(localized: "Toolbar.syntax.label",
                                    defaultValue: "Syntax", table: "Document")
                item.toolTip = String(localized: "Toolbar.syntax.tooltip",
                                      defaultValue: "Change syntax", table: "Document")
                item.view = popUpButton
                item.visibilityPriority = .high
                
                let menuItem = NSMenuItem()
                menuItem.submenu = popUpButton.menu
                menuItem.title = item.label
                item.menuFormRepresentation = menuItem
                
                return item
                
            case .inspector:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.inspector.label",
                                    defaultValue: "Assistant", table: "Document")
                item.toolTip = String(localized: "Toolbar.inspector.tooltip",
                                      defaultValue: "Show the AI assistant", table: "Document")
                item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: item.label)
                item.action = #selector(NSSplitViewController.toggleInspector)
                item.visibilityPriority = .high
                return item
                
            case .textSize:
                let smallerItem = NSToolbarItem(itemIdentifier: .smaller)
                smallerItem.label = String(localized: "Toolbar.textSize.smaller.label",
                                           defaultValue: "Smaller", table: "Document")
                smallerItem.toolTip = String(localized: "Toolbar.textSize.smaller.tooltip",
                                             defaultValue: "Decrease text size", table: "Document")
                smallerItem.image = NSImage(systemSymbolName: "textformat.size.smaller", accessibilityDescription: smallerItem.label)!
                smallerItem.action = #selector(EditorTextView.smallerFont)
                
                let biggerItem = NSToolbarItem(itemIdentifier: .bigger)
                biggerItem.label = String(localized: "Toolbar.textSize.bigger.label",
                                          defaultValue: "Bigger", table: "Document")
                biggerItem.toolTip = String(localized: "Toolbar.textSize.small.tooltip",
                                            defaultValue: "Increase text size", table: "Document")
                biggerItem.image = NSImage(systemSymbolName: "textformat.size.larger", accessibilityDescription: biggerItem.label)!
                biggerItem.action = #selector(EditorTextView.biggerFont)
                
                let item = NSToolbarItemGroup(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.controlRepresentation = .expanded
                item.selectionMode = .momentary
                item.label = String(localized: "Toolbar.textSize.label",
                                    defaultValue: "Text Size", table: "Document")
                item.toolTip = String(localized: "Toolbar.textSize.tooltip",
                                      defaultValue: "Change text size", table: "Document")
                item.subitems = [smallerItem, biggerItem]
                return item
                
            case .indent:
                let leftItem = NSToolbarItem(itemIdentifier: .shiftLeft)
                leftItem.label = String(localized: "Toolbar.indent.shiftLeft.label",
                                        defaultValue: "Shift Left", table: "Document")
                leftItem.toolTip = String(localized: "Toolbar.indent.shiftLeft.tooltip",
                                          defaultValue: "Shift lines to the left", table: "Document")
                leftItem.image = NSImage(systemSymbolName: "decrease.indent", accessibilityDescription: leftItem.label)
                leftItem.action = #selector(EditorTextView.shiftLeft)
                
                let rightItem = NSToolbarItem(itemIdentifier: .shiftRight)
                rightItem.label = String(localized: "Toolbar.indent.shiftRight.label",
                                         defaultValue: "Shift Right", table: "Document")
                rightItem.toolTip = String(localized: "Toolbar.indent.shiftRight.tooltip",
                                           defaultValue: "Shift lines to the right", table: "Document")
                rightItem.image = NSImage(systemSymbolName: "increase.indent", accessibilityDescription: rightItem.label)
                rightItem.action = #selector(EditorTextView.shiftRight)
                
                let item = NSToolbarItemGroup(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.controlRepresentation = .expanded
                item.selectionMode = .momentary
                item.label = String(localized: "Toolbar.indent.label",
                                    defaultValue: "Indent", table: "Document")
                item.toolTip = String(localized: "Toolbar.indent.tooltip",
                                      defaultValue: "Indent selection", table: "Document")
                item.subitems = (self.window?.windowTitlebarLayoutDirection == .rightToLeft) ? [rightItem, leftItem] : [leftItem, rightItem]
                return item
                
            case .comment:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.comment.label",
                                    defaultValue: "Comment", table: "Document")
                item.toolTip = String(localized: "Toolbar.comment.tooltip",
                                      defaultValue: "Comment-out or uncomment selection", table: "Document")
                item.image = NSImage(resource: .textCommentout)
                item.action = #selector(EditorTextView.toggleComment)
                return item
                
            case .tabStyle:
                let item = StatableMenuToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.tabStyle.label",
                                    defaultValue: "Tab Style", table: "Document")
                item.toolTip = String(localized: "Toolbar.tabStyle.tooltip.off",
                                      defaultValue: "Use spaces for indentation", table: "Document")
                item.stateImages[.on] = NSImage(resource: .tabForwardSplit)
                item.stateImages[.off] = NSImage(resource: .tabForward)
                item.action = #selector(DocumentViewController.toggleAutoTabExpand)
                item.menu.items = [
                    .sectionHeader(title: String(localized: "Toolbar.tabStyle.menu.tabWidth.label",
                                                 defaultValue: "Tab Width", table: "Document", comment: "menu item header")),
                ] + [2, 4, 8].map { width in
                    let item = NSMenuItem(title: width.formatted(), action: #selector(DocumentViewController.changeTabWidth), keyEquivalent: "")
                    item.tag = width
                    return item
                } + [
                    NSMenuItem(title: String(localized: "Toolbar.tabStyle.menu.custom.label",
                                             defaultValue: "Custom…", table: "Document"),
                               action: #selector(DocumentViewController.customizeTabWidth), keyEquivalent: ""),
                    .separator(),
                    NSMenuItem(title: String(localized: "Toolbar.tabStyle.menu.toggle.label",
                                             defaultValue: "Use Spaces for Indentation", table: "Document"),
                               action: #selector(DocumentViewController.toggleAutoTabExpand), keyEquivalent: ""),
                ]
                
                return item
                
            case .wrapLines:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.wrapLines.label",
                                    defaultValue: "Line Wrapping", table: "Document")
                item.toolTip = String(localized: "Toolbar.wrapLines.tooltip.off",
                                      defaultValue: "Wrap lines", table: "Document")
                item.stateImages[.on] = NSImage(resource: .textWrapSlash)
                item.stateImages[.off] = NSImage(resource: .textWrap)
                item.action = #selector(DocumentViewController.toggleLineWrap)
                item.menuFormRepresentation = NSMenuItem(title: item.label, action: item.action, keyEquivalent: "")
                return item
                
            case .invisibles:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.invisibles.label",
                                    defaultValue: "Invisibles", table: "Document")
                item.toolTip = String(localized: "Toolbar.invisibles.tooltip.off",
                                      defaultValue: "Show invisible characters", table: "Document")
                item.stateImages[.on] = NSImage(resource: .paragraphsignSlash)
                item.stateImages[.off] = NSImage(systemSymbolName: "paragraphsign", accessibilityDescription: item.label)
                item.action = #selector(DocumentViewController.toggleInvisibleChars)
                item.menuFormRepresentation = NSMenuItem(title: item.label, action: item.action, keyEquivalent: "")
                return item
                
            case .indentGuides:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.indentGuides.label",
                                    defaultValue: "Indent Guides", table: "Document")
                item.toolTip = String(localized: "Toolbar.indentGuides.tooltip.off",
                                      defaultValue: "Show indent guide lines", table: "Document")
                item.stateImages[.on] = NSImage(resource: .textIndentguides)
                    .withSymbolConfiguration(.init(paletteColors: [.tertiaryLabelColor, .labelColor]))
                item.stateImages[.off] = NSImage(resource: .textIndentguides)
                item.action = #selector(DocumentViewController.toggleIndentGuides)
                item.menuFormRepresentation = NSMenuItem(title: item.label, action: item.action, keyEquivalent: "")
                return item
                
            case .keepOnTop:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.keepOnTop.label",
                                    defaultValue: "Keep on Top", table: "Document")
                item.toolTip = String(localized: "Toolbar.keepOnTop.tooltip",
                                      defaultValue: "Keep the window always on top", table: "Document")
                item.stateImages[.on] = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: item.label)
                item.stateImages[.off] = NSImage(systemSymbolName: "pin", accessibilityDescription: item.label)
                item.action = #selector(DocumentWindow.toggleKeepOnTop)
                return item
                
            case .editable:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.editable.label",
                                    defaultValue: "Edit", table: "Document")
                item.toolTip = String(localized: "Toolbar.editable.tooltip.off",
                                      defaultValue: "Prevent the document from being edited", table: "Document")
                item.stateImages[.on] = NSImage(systemSymbolName: "pencil", accessibilityDescription: item.label)
                item.stateImages[.off] = NSImage(systemSymbolName: "pencil.slash", accessibilityDescription: item.label)
                item.action = #selector(Document.toggleEditable)
                return item
                
            case .emojiAndSymbols:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.emojiAndSymbols.label",
                                    defaultValue: "Emoji & Symbols", table: "Document")
                item.toolTip = String(localized: "Toolbar.emojiAndSymbols.tooltip",
                                      defaultValue: "Show Emoji & Symbols", table: "Document")
                item.image = NSImage(resource: .emoji)
                item.action = #selector(NSApplication.orderFrontCharacterPalette)
                return item
                
            case .fonts:
                let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.fonts.label",
                                    defaultValue: "Fonts", table: "Document")
                item.toolTip = String(localized: "Toolbar.fonts.tooltip",
                                      defaultValue: "Change Font", table: "Document")
                item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: item.label)
                item.showsIndicator = false
                item.menu.items = [
                    NSMenuItem(),  // dummy item that will be hidden
                    .sectionHeader(title: String(localized: "Toolbar.fonts.menu.fontType.label",
                                                 defaultValue: "Font Type", table: "Document", comment: "menu item header")),
                    NSMenuItem(title: String(localized: "Toolbar.fonts.menu.standard.label",
                                             defaultValue: "Standard", table: "Document"),
                               action: #selector(DocumentViewController.makeFontStandard), keyEquivalent: ""),
                    NSMenuItem(title: String(localized: "Toolbar.fonts.menu.monospaced.label",
                                             defaultValue: "Monospaced", table: "Document"),
                               action: #selector(DocumentViewController.makeFontMonospaced), keyEquivalent: ""),
                    .separator(),
                    NSMenuItem(title: String(localized: "Toolbar.fonts.menu.showFonts.label",
                                             defaultValue: "Show Fonts", table: "Document"),
                               systemImage: "textformat",
                               action: #selector(NSFontManager.orderFrontFontPanel)),
                ]
                return item
                
            case .find:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.find.label",
                                    defaultValue: "Find", table: "Document")
                item.toolTip = String(localized: "Toolbar.find.tooltip",
                                      defaultValue: "Show Find & Replace", table: "Document")
                item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: item.label)
                item.action = #selector(performTextFinderAction)
                item.tag = TextFinder.Action.showFindInterface.rawValue
                return item
                
            case .share:
                let item = NSSharingServicePickerToolbarItem(itemIdentifier: itemIdentifier)
                item.toolTip = String(localized: "Toolbar.share.tooltip",
                                      defaultValue: "Share document file", table: "Document",
                                      comment: "(label for the Share toolbar item is automatically set)")
                item.delegate = self
                return item

            case .runner:
                let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.runner.label",
                                    defaultValue: "Run", table: "Document")
                item.toolTip = String(localized: "Toolbar.runner.tooltip",
                                      defaultValue: "Run current file with configured runner", table: "Document")
                item.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: item.label)
                item.showsIndicator = true
                item.action = #selector(DocumentWindowController.smartRun)
                item.menu = self.buildRunnerMenu()
                return item

            case .draftSearch:
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.draftSearch.label",
                                    defaultValue: "Drafts", table: "Document")
                item.toolTip = String(localized: "Toolbar.draftSearch.tooltip",
                                      defaultValue: "Search your drafts", table: "Document")
                // The "DRAFT" wordmark wrapped in a standard bordered toolbar button,
                // matching the run / inspector items beside it.
                let draftButton = NSImage(named: "DraftButton")
                draftButton?.accessibilityDescription = item.label
                item.image = draftButton
                item.action = #selector(AppDelegate.showDraftSearch)
                item.autovalidates = true
                return item

            case .markdownToggle:
                let item = StatableToolbarItem(itemIdentifier: itemIdentifier)
                item.isBordered = true
                item.label = String(localized: "Toolbar.markdownToggle.label",
                                    defaultValue: "Reading View", table: "Document")
                item.toolTip = String(localized: "Toolbar.markdownToggle.tooltip.off",
                                      defaultValue: "Render the Markdown as a reading view", table: "Document")
                item.stateImages[.off] = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right",
                                                  accessibilityDescription: item.label)
                item.stateImages[.on] = NSImage(systemSymbolName: "book",
                                                 accessibilityDescription: item.label)
                item.action = #selector(Document.toggleMarkdownPreview)
                item.menuFormRepresentation = NSMenuItem(title: item.label, action: item.action, keyEquivalent: "")
                item.autovalidates = true
                return item

            default:
                return NSToolbarItem(itemIdentifier: itemIdentifier)
        }
    }


    // MARK: - Smart Open & Run

    static let runnerMenuIdentifier = NSUserInterfaceItemIdentifier("CodeDraftRunnerMenu")


    /// Builds the runner popup menu, refreshed per-file via its delegate.
    func buildRunnerMenu() -> NSMenu {

        let menu = NSMenu()
        menu.identifier = Self.runnerMenuIdentifier
        menu.delegate = self
        self.populateRunnerMenu(menu)
        return menu
    }


    /// (Re)builds the runner dropdown contents, reflecting the current file.
    func populateRunnerMenu(_ menu: NSMenu) {

        menu.removeAllItems()

        // Dynamic top item describing what the play button will do for the current file.
        if let document = self.fileDocument as? Document, let url = document.fileURL {
            let isOffice = SmartRunner.originalURL(forExtractedURL: url) != nil
            let isScript = !isOffice && ScriptCatalog.command(forExtension: url.pathExtension) != nil

            let item: NSMenuItem
            if isScript {
                item = NSMenuItem(title: String(localized: "Toolbar.runner.menu.runFile",
                                                defaultValue: "Run \(url.lastPathComponent)", table: "Document"),
                                  action: #selector(DocumentWindowController.smartRun), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
            } else {
                let target = SmartRunner.originalURL(forExtractedURL: url) ?? url
                let title = Self.defaultAppName(for: target)
                    .map { String(localized: "Toolbar.runner.menu.openIn", defaultValue: "Open in \($0)", table: "Document") }
                    ?? String(localized: "Toolbar.runner.menu.openExternally", defaultValue: "Open with Default App", table: "Document")
                item = NSMenuItem(title: title, action: #selector(DocumentWindowController.smartRun), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
            }
            menu.addItem(item)
            menu.addItem(.separator())
        }

        // Configured runners.
        let runners = UserDefaults.standard[.runners].compactMap(RunnerConfig.init(dictionary:))
        if !runners.isEmpty {
            for runner in runners {
                let item = NSMenuItem(title: runner.name.isEmpty ? runner.command : runner.name,
                                      action: #selector(DocumentWindowController.runWithRunner(_:)),
                                      keyEquivalent: "")
                item.image = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)
                item.representedObject = runner.command
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // File-agnostic overrides.
        let openItem = NSMenuItem(title: String(localized: "Toolbar.runner.menu.openExternally",
                                                defaultValue: "Open with Default App", table: "Document"),
                                  action: #selector(DocumentWindowController.openWithDefaultApp), keyEquivalent: "")
        openItem.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
        menu.addItem(openItem)

        let revealItem = NSMenuItem(title: String(localized: "Toolbar.runner.menu.reveal",
                                                  defaultValue: "Reveal in Finder", table: "Document"),
                                    action: #selector(DocumentWindowController.smartRevealInFinder), keyEquivalent: "")
        revealItem.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: String(localized: "Toolbar.runner.menu.settings.label",
                                                    defaultValue: "Runner Settings…", table: "Document"),
                                      action: #selector(DocumentWindowController.openRunnerSettings),
                                      keyEquivalent: "")
        menu.addItem(settingsItem)
    }


    /// The play button's primary action: save, then run the file or open it in its
    /// matching app — whichever fits the type — always with feedback.
    @objc func smartRun() {

        self.prepareAndAct { [weak self] url in
            guard let self else { return }

            // Office/extracted document → reopen the original archive in its native app.
            if let original = SmartRunner.originalURL(forExtractedURL: url) {
                self.perform(action: .openExternally(original), url: original, name: original.lastPathComponent)
                return
            }

            let firstLine = Self.firstLine(of: url)
            let isSelf = self.defaultAppIsSelf(for: url)
            // A pasted snippet archived as `<slug>.draft` has no runnable extension, so fall back
            // to its detected syntax language (PRP 29) when resolving the action.
            let syntaxName = (self.fileDocument as? Document)?.syntaxName
            let action = SmartRunner.resolveAction(url: url, firstLine: firstLine, defaultAppIsSelf: isSelf, syntaxName: syntaxName)
            self.perform(action: action, url: url, name: url.lastPathComponent)
        }
    }


    /// Runs a specific configured runner from the dropdown.
    @objc func runWithRunner(_ sender: NSMenuItem) {

        guard let command = sender.representedObject as? String else { return }
        self.prepareAndAct { [weak self] url in
            self?.perform(action: .run(command: command), url: url, name: url.lastPathComponent)
        }
    }


    /// Opens the current file in the system-default app (menu override).
    @objc func openWithDefaultApp() {

        self.prepareAndAct { [weak self] url in
            guard let self else { return }
            let target = SmartRunner.originalURL(forExtractedURL: url) ?? url
            self.perform(action: .openExternally(target), url: target, name: target.lastPathComponent)
        }
    }


    /// Reveals the current file in Finder (runner-menu override).
    @objc func smartRevealInFinder() {

        self.prepareAndAct { url in
            let target = SmartRunner.originalURL(forExtractedURL: url) ?? url
            NSWorkspace.shared.activateFileViewerSelecting([target])
        }
    }


    /// Opens the Runner settings pane.
    @objc func openRunnerSettings() {

        (NSApp.delegate as? AppDelegate)?.openSettings(pane: SettingsPane.runner)
    }


    // MARK: Smart Open & Run — helpers

    /// Resolves the current document, saving it first if needed, then invokes `body`
    /// with the on-disk file URL. Shows a HUD / error sheet instead of failing silently.
    private func prepareAndAct(_ body: @escaping (URL) -> Void) {

        guard let document = self.fileDocument as? Document else {
            self.showHUD(symbol: "exclamationmark.triangle",
                         message: String(localized: "Runner.hud.noFile", defaultValue: "No file to run", table: "Document"),
                         isError: true)
            return
        }

        // Untitled → if it's a scratch draft with real content, run it straight from the draft
        // archive (PRP 29: a pasted snippet is instantly runnable). Otherwise present Save.
        guard document.fileURL != nil else {
            if let draftURL = document.draftRunURL() {
                body(draftURL)
            } else {
                document.save(self)
                self.showHUD(symbol: "square.and.arrow.down",
                             message: String(localized: "Runner.hud.saveFirst", defaultValue: "Save the file, then run again", table: "Document"))
            }
            return
        }

        let proceed = {
            guard let url = document.fileURL else { return }
            body(url)
        }

        if document.isDocumentEdited, let url = document.fileURL, let type = document.fileType {
            document.save(to: url, ofType: type, for: .saveOperation) { error in
                if let error {
                    document.presentErrorAsSheet(error)
                    return
                }
                proceed()
            }
        } else {
            proceed()
        }
    }


    /// Performs a resolved `FileAction` on `url` and shows matching feedback.
    ///
    /// `url` is the file the action resolved against — the document's own file, or, for an
    /// untitled paste-to-draft (PRP 29), its archive file. Using it directly (rather than
    /// re-reading `fileURL`, which is `nil` for untitled scratch) is what lets a pasted
    /// snippet actually run.
    private func perform(action: FileAction, url: URL, name: String) {

        switch action {
            case .run(let command):
                self.showHUD(symbol: "play.fill",
                             message: String(localized: "Runner.hud.running", defaultValue: "Running \(name)", table: "Document"))
                let path = url.path(percentEncoded: false)
                DispatchQueue.global(qos: .userInitiated).async {
                    RunnerLauncher.launch(command: command, filePath: path)
                }

            case .openExternally(let url):
                let message: String
                if let appName = Self.defaultAppName(for: url) {
                    message = String(localized: "Runner.hud.openingIn", defaultValue: "Opening \(name) in \(appName)", table: "Document")
                } else {
                    message = String(localized: "Runner.hud.opening", defaultValue: "Opening \(name)", table: "Document")
                }
                self.showHUD(symbol: "arrow.up.forward.app", message: message)
                NSWorkspace.shared.open(url)

            case .revealInFinder(let url, let reason):
                self.showHUD(symbol: "folder", message: reason)
                NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }


    /// Shows a transient HUD over the editor, if a content view is available.
    private func showHUD(symbol: String, message: String, isError: Bool = false) {

        guard let host = self.window?.contentView else { return }
        RunnerHUD.show(in: host, symbol: symbol, message: message, isError: isError)
    }


    /// Whether LaunchServices' default app for `url` is CodeDraft itself.
    private func defaultAppIsSelf(for url: URL) -> Bool {

        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        return appURL.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }


    /// The display name of the default app for `url` (e.g. "Safari"), or `nil`.
    private static func defaultAppName(for url: URL) -> String? {

        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        return appURL.deletingPathExtension().lastPathComponent
    }


    /// Reads the first line of a file (up to 256 bytes) for shebang sniffing.
    private static func firstLine(of url: URL) -> String? {

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 256)) ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return text.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}


extension DocumentWindowController: NSMenuDelegate {
    
    func menuNeedsUpdate(_ menu: NSMenu) {
        
        switch menu {
            case self.previousDocumentHistoryMenu:
                self.updateDocumentHistoryMenu(menu, forward: false)
            case self.forwardDocumentHistoryMenu:
                self.updateDocumentHistoryMenu(menu, forward: true)
            case let runnerMenu where runnerMenu.identifier == Self.runnerMenuIdentifier:
                self.populateRunnerMenu(runnerMenu)
            default:
                assertionFailure()
        }
    }
    
    
    /// Updates a document history menu.
    ///
    /// - Parameters:
    ///   - menu: The menu to update.
    ///   - forward: Whether the menu represents forward history.
    private func updateDocumentHistoryMenu(_ menu: NSMenu, forward: Bool) {
        
        guard let directoryDocument else { return assertionFailure() }
        
        menu.items = directoryDocument.documentHistory.menuItems(forward: forward)
            .map { item in
                let menuItem = NSMenuItem(title: item.url.lastPathComponent,
                                          action: #selector(DirectoryDocument.jumpDocumentHistory),
                                          keyEquivalent: "")
                menuItem.representedObject = item.index
                menuItem.image = Self.documentHistoryIcon(for: item)
                return menuItem
            }
    }
    
    
    /// Returns the icon for a document history item.
    ///
    /// - Parameter item: The document history item.
    /// - Returns: The icon for the item.
    private static func documentHistoryIcon(for item: DocumentHistory.Item) -> NSImage {
        
        let image = if let type = item.entry.fileType {
            NSWorkspace.shared.icon(for: type)
        } else {
            NSWorkspace.shared.icon(forFile: item.url.path)
        }
        image.size = NSSize(width: 16, height: 16)
        
        return image
    }
}


extension DocumentWindowController: NSSharingServicePickerToolbarItemDelegate {
    
    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        
        guard let document = self.fileDocument else { return [] }
        
        return [document]
    }
}


// MARK: - Views

private struct EditedIndicator: View {
    
    var body: some View {
        
        Circle()
            .fill(.tertiary)
            .frame(width: 4, height: 4)
            .padding(8)
            .help(String(localized: "Document has unsaved changes",
                         table: "Document",
                         comment: "tooltip for the “edited” indicator in the window tab"))
    }
}
