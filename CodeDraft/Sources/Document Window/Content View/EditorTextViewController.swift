//
//  EditorTextViewController.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-06-18.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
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
import ControlUI
import CharacterInfo
import Defaults
import Invisible
import LineEnding
import StringUtils
import SyntaxFormat
import SyntaxParsers
import TextClipping
import TextEditing
import TextFind
import ValueRange

final class EditorTextViewController: NSViewController, NSServicesMenuRequestor, NSTextViewDelegate {

    // MARK: Public Properties

    @ViewLoading private(set) var textView: EditorTextView


    // MARK: Private Properties

    private let document: Document

    @ViewLoading private var lineNumberView: LineNumberView
    @ViewLoading private var minimapView: MinimapView

    private let findBarModel = FindBarModel()
    private var findBarHostingView: NSHostingView<AnyView>?
    private var findResultObserver: NotificationCenter.ObservationToken?
    private var replaceAllObserver: NotificationCenter.ObservationToken?
    private var allDocsCountObserver: NotificationCenter.ObservationToken?

    private var documentObservers: [Task<Void, Never>] = []
    private var observers: Set<AnyCancellable> = []


    // MARK: Lifecycle

    init(document: Document) {

        self.document = document

        super.init(nibName: nil, bundle: nil)

        // set identifier for state restoration
        self.identifier = NSUserInterfaceItemIdentifier("EditorTextViewController")
    }


    required init?(coder: NSCoder) {

        fatalError("init(coder:) has not been implemented")
    }


    isolated deinit {
        self.documentObservers.forEach { $0.cancel() }
        self.findResultObserver = nil
        self.replaceAllObserver = nil
        self.allDocsCountObserver = nil

        // detach layoutManager safely
        guard
            let textStorage = self.textView.textStorage,
            let layoutManager = self.textView.layoutManager
        else { return assertionFailure() }

        textStorage.removeLayoutManager(layoutManager)
    }


    override func loadView() {

        let textView = EditorTextView(
            textStorage: self.document.textStorage,
            lineEndingScanner: self.document.lineEndingScanner
        )
        textView.delegate = self
        textView.accessibilityHelpProvider = { [weak self] in self?.editorAccessibilityHelp }

        let scrollView = BidiScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        scrollView.identifier = NSUserInterfaceItemIdentifier("EditorScrollView")

        let lineNumberView = LineNumberView(textView: textView)
        let minimapView = MinimapView(textView: textView)

        let stackView = NSStackView(views: [lineNumberView, scrollView, minimapView])
        stackView.spacing = 0
        stackView.distribution = .fill

        self.view = stackView
        self.lineNumberView = lineNumberView
        self.minimapView = minimapView
        self.textView = textView
    }


    override func viewDidLoad() {

        super.viewDidLoad()

        let defaults = UserDefaults.standard
        self.observers = [
            // apply user settings to the text view
            defaults.publisher(for: .lineHeight, initial: true)
                .assign(to: \.lineHeight, on: self.textView),
            defaults.publisher(for: .tabWidth, initial: true)
                .assign(to: \.tabWidth, on: self.textView),

            defaults.publisher(for: .autoExpandTab, initial: true)
                .assign(to: \.isAutomaticTabExpansionEnabled, on: self.textView),
            defaults.publisher(for: .autoIndent, initial: true)
                .assign(to: \.isAutomaticIndentEnabled, on: self.textView),
            defaults.publisher(for: .trimsWhitespaceOnlyLines, initial: true)
                .assign(to: \.trimsWhitespaceOnlyLines, on: self.textView),
            defaults.publisher(for: .indentWithTabKey, initial: true)
                .assign(to: \.indentsWithTabKey, on: self.textView),
            defaults.publisher(for: .autoTrimsTrailingWhitespace, initial: true)
                .assign(to: \.isAutomaticWhitespaceTrimmingEnabled, on: self.textView),

            Publishers.MergeMany(Invisible.allCases.map(\.visibilityDefaultKey).uniqued.map { defaults.publisher(for: $0) })
                .merge(with: Just(true))  // initial setting
                .map { _ in defaults.shownInvisible }
                .assign(to: \.shownInvisibles, on: self.textView),
            defaults.publisher(for: .showIndentGuides, initial: true)
                .assign(to: \.showsIndentGuides, on: self.textView),
            defaults.publisher(for: .enablesHangingIndent, initial: true)
                .assign(to: \.isHangingIndentEnabled, on: self.textView),
            defaults.publisher(for: .hangingIndentWidth, initial: true)
                .assign(to: \.hangingIndentWidth, on: self.textView),

            defaults.publisher(for: .insertsCommentDelimitersAfterIndent, initial: true)
                .assign(to: \.commentsOutAfterIndent, on: self.textView),
            defaults.publisher(for: .appendsCommentSpacer, initial: true)
                .assign(to: \.appendsCommentSpacer, on: self.textView),

            defaults.publisher(for: .pageGuideColumn, initial: true)
                .assign(to: \.pageGuideColumn, on: self.textView),
            defaults.publisher(for: .showsEditorGrid, initial: true)
                .assign(to: \.showsEditorGrid, on: self.textView),

            defaults.publisher(for: .showsMinimap, initial: true)
                .assign(to: \.isEnabled, on: self.minimapView),
            defaults.publisher(for: .minimapWidth, initial: true)
                .map { CGFloat($0) }
                .assign(to: \.minimapWidth, on: self.minimapView),
            defaults.publisher(for: .minimapRendersText, initial: true)
                .assign(to: \.rendersText, on: self.minimapView),
            defaults.publisher(for: .minimapShowsTitles, initial: true)
                .assign(to: \.showsTitles, on: self.minimapView),

            defaults.publisher(for: .overscrollRate, initial: true)
                .assign(to: \.overscrollRate, on: self.textView),
            defaults.publisher(for: .highlightCurrentLine, initial: true)
                .assign(to: \.highlightsCurrentLines, on: self.textView),
            defaults.publisher(for: .peeksChangedLines, initial: true)
                .assign(to: \.peeksChangedLines, on: self.textView),
            defaults.publisher(for: .highlightBraces, initial: true)
                .assign(to: \.highlightsBraces, on: self.textView),
            defaults.publisher(for: .highlightSelectionInstance, initial: true)
                .assign(to: \.highlightsSelectionInstance, on: self.textView),
            defaults.publisher(for: .selectionInstanceHighlightDelay, initial: true)
                .assign(to: \.selectionInstanceHighlightDelay, on: self.textView),

            // observe text orientation for line number view
            self.textView.publisher(for: \.layoutOrientation, options: .initial)
                .sink { [weak self] orientation in
                    (self?.view as? NSStackView)?.orientation = switch orientation {
                        case .horizontal: .horizontal
                        case .vertical: .vertical
                        @unknown default: fatalError()
                    }
                    self?.lineNumberView.orientation = orientation
                },

            // let accessory views' position follow the writing direction
            self.textView.publisher(for: \.baseWritingDirection, options: .initial)
                .removeDuplicates()
                .map { ($0 == .rightToLeft) ? NSUserInterfaceLayoutDirection.rightToLeft : .leftToRight }
                .sink { [weak self] direction in
                    self?.view.userInterfaceLayoutDirection = direction
                    (self?.textView.enclosingScrollView as? BidiScrollView)?.contentDirection = direction
                    self?.lineNumberView.layoutDirection = direction
                },
        ]

        // refresh the gutter change markers when the saved baseline changes or the setting toggles
        self.observers.insert(
            NotificationCenter.default.publisher(for: Document.didUpdateChangeBaselineNotification, object: self.document)
                .sink { [weak self] _ in self?.resetChangeMarkerBaseline() }
        )
        self.observers.insert(
            defaults.publisher(for: .showsChangeMarkers, initial: false)
                .sink { [weak self] _ in
                    self?.lineNumberView.needsDisplay = true
                    guard let textView = self?.textView else { return }
                    textView.setNeedsDisplay(textView.visibleRect, avoidAdditionalLayout: true)
                }
        )
        self.observers.insert(
            defaults.publisher(for: .highlightsManualEdits, initial: false)
                .sink { [weak self] _ in
                    self?.lineNumberView.needsDisplay = true
                    guard let textView = self?.textView else { return }
                    textView.setNeedsDisplay(textView.visibleRect, avoidAdditionalLayout: true)
                }
        )
        // record manual edits as change markers by provenance (only when the user opted in) — runs
        // synchronously with the edit so the AI-reconcile guard flag is still valid
        self.observers.insert(
            NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification, object: self.textView.textStorage)
                .sink { [weak self] notification in
                    guard let storage = notification.object as? NSTextStorage,
                          storage.editedMask.contains(.editedCharacters)
                    else { return }
                    self?.textView.recordManualEdit(editedRange: storage.editedRange, changeInLength: storage.changeInLength)
                }
        )

        // wire inline find bar
        self.textView.findBarRequestHandler = { [weak self] showReplace in
            self?.showFindBar(focusReplace: showReplace)
        }

        // apply initial document settings immediately
        self.textView.applySyntax(self.document.syntaxController.syntax)
        self.textView.lineEnding = self.document.lineEnding
        self.textView.applyMode(ModeManager.shared.setting(for: self.document.mode))

        // observe document setting changes
        self.documentObservers = [
            Task { [textView, document] in
                for await _ in Observations({ document.syntaxName }) {
                    textView.applySyntax(document.syntaxController.syntax)
                }
            },
            Task { [textView, document] in
                for await lineEnding in Observations({ document.lineEnding }) {
                    textView.lineEnding = lineEnding
                }
            },
            Task { [textView, document] in
                for await modeName in Observations({ document.mode }) {
                    let mode = ModeManager.shared.setting(for: modeName)
                    textView.applyMode(mode)
                }
            },
            // feed parsed outline titles to the minimap's Xcode-style label overlay
            Task { [minimapView, document] in
                for await items in Observations({ document.syntaxController.outlineItems }) {
                    minimapView.outlineItems = items
                }
            },
        ]

        // seed the change-marker baseline from the content that is already loaded
        self.resetChangeMarkerBaseline()
    }


    /// Re-baselines the gutter's git-style change markers to the current buffer.
    ///
    /// Called after the document reads / reverts / is explicitly saved, and once at setup. Edits made
    /// after this point light up in the gutter until the next baseline reset.
    private func resetChangeMarkerBaseline() {

        self.textView.changeTracker.setBaseline(self.textView.string)
        // saving/loading/reverting is a clean slate — drop any baked AI change markers too
        self.textView.clearChangeMarkers()
        self.lineNumberView.needsDisplay = true
        self.textView.setNeedsDisplay(self.textView.visibleRect, avoidAdditionalLayout: true)
    }


    override func encodeRestorableState(with coder: NSCoder, backgroundQueue queue: OperationQueue) {

        super.encodeRestorableState(with: coder, backgroundQueue: queue)

    }


    // MARK: Find Bar

    func showFindBar(focusReplace: Bool) {

        guard let scrollView = self.textView.enclosingScrollView else { return }

        if self.findBarHostingView == nil {
            let model = self.findBarModel
            let textView = self.textView
            let barView = FindBarView(model: model, onAction: { action in
                textView.textFinder.performAction(action)
            }, onIncrementalSearch: {
                textView.textFinder.incrementalSearch()
            }, onClose: { [weak self] in
                self?.findBarHostingView?.isHidden = true
                self?.textView.window?.makeFirstResponder(self?.textView)
                // Clear incremental-search highlights when the bar closes.
                self?.textView.textFinder.performAction(.unhighlight)
                self?.textView.updateRoundedSearchBackgroundColor(.clear, ranges: [])
            })
            let hosting = NSHostingView(rootView: AnyView(barView))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(hosting)
            // The window uses a full-size content view, so `self.view` extends *under* the
            // transparent title bar. Anchor the bar's top to the window's content layout guide,
            // which excludes the title bar, so it never overlaps the traffic lights / title.
            let topAnchor = (self.view.window?.contentLayoutGuide as? NSLayoutGuide)?.topAnchor
                ?? self.view.safeAreaLayoutGuide.topAnchor
            // Anchor the bar's trailing to the text area (scrollView), not the whole view —
            // self.view is the [lineNumber | scrollView | minimap] stack, so anchoring to the
            // view's trailing would place the bar over the minimap on the right edge.
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                hosting.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -20),
                hosting.leadingAnchor.constraint(greaterThanOrEqualTo: self.view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            ])
            self.findBarHostingView = hosting

            // Subscribe to find results to update the bar's match count.
            let textViewID = ObjectIdentifier(textView)
            self.findResultObserver = NotificationCenter.default.addObserver(for: TextFinder.DidFindMessage.self) { [weak self] message in
                guard message.clientIdentifier == textViewID else { return }
                let result = message.result
                guard result.action == .find else { return }
                self?.findBarModel.matchCount = result.count
                self?.findBarModel.currentMatchIndex = result.currentMatchIndex
            }

            // Subscribe to replace-all completions to show the transient "Replaced N" toast.
            self.replaceAllObserver = NotificationCenter.default.addObserver(for: TextFinder.DidReplaceAllMessage.self) { [weak self] message in
                guard message.clientIdentifier == textViewID else { return }
                self?.findBarModel.replaceAllCount = message.count
            }

            // Subscribe to all-documents aggregated match counts.
            self.allDocsCountObserver = NotificationCenter.default.addObserver(for: TextFinder.DidAggregateAllDocsCountMessage.self) { [weak self] message in
                guard message.clientIdentifier == textViewID else { return }
                self?.findBarModel.allDocsMatchCount = message.totalCount
                self?.findBarModel.allDocsFileCount = message.fileCount
            }
        }

        // Seed the find bar from the current selection.
        let selectedRange = textView.selectedRange()
        if selectedRange.length > 0 {
            let selectedText = (textView.string as NSString).substring(with: selectedRange)
            if selectedText.contains("\n") {
                // multi-line selection → scope the search to the selection (find only)
                if !focusReplace {
                    UserDefaults.standard[.findInSelection] = true
                }
            } else {
                // single-line selection → use it as the search query
                TextFinderSettings.shared.findString = selectedText
                TextFinderSettings.shared.usesRegularExpression = false
            }
        }

        self.findBarModel.showReplace = focusReplace
        self.findBarModel.focusedField = focusReplace ? .replace : .find
        self.findBarModel.isVisible = true
        self.findBarHostingView?.isHidden = false

        // Refresh the match count for the seeded query.
        if !TextFinderSettings.shared.findString.isEmpty {
            textView.textFinder.incrementalSearch()
        }
    }


    // MARK: View Controller

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {

        // accept continuity camera
        //   - Take Photo: .jpeg, .tiff
        //   - Scan Documents: .pdf, .tiff
        //   - Sketch: .png
        if let returnType, NSImage.imageTypes.contains(returnType.rawValue), self.textView.isEditable {
            return (returnType != .png) ? self : nil
        }

        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }


    // MARK: Services Menu Requestor

    nonisolated func readSelection(from pboard: NSPasteboard) -> Bool {

        // scan from continuity camera
        if pboard.canReadItem(withDataConformingToTypes: NSImage.imageTypes),
           let image = NSImage(pasteboard: pboard)
        {
            Task { @MainActor in
                self.popoverLiveText(image: image)
            }

            return true
        }

        return false
    }


    // MARK: Text View Delegate

    func undoManager(for view: NSTextView) -> UndoManager? {

        self.document.undoManager
    }


    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {

        if textView.undoManager?.isUndoing == true { return true }  // = undo

        guard let textView = textView as? EditorTextView else { return true }

        // Paste-to-Draft (PRP 29): a snippet-sized insertion into an empty untitled scratch
        // becomes a named, syntax-highlighted, runnable draft. The change hasn't applied yet,
        // so act on the next runloop hop once the text has settled. The size gate excludes
        // ordinary typing (single keystrokes / a lone newline), so this stays effectively free.
        if let replacementString,
           self.document.fileURL == nil,
           replacementString.count >= 40 || (replacementString.contains("\n") && replacementString.count > 2),
           textView.string.isEmpty || textView.string.allSatisfy(\.isWhitespace) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let capture = self.document.captureSnippetIfNeeded() else { return }
                self.confirmSnippetCapture(capture)
            }
        }

        if textView.isApprovedTextChange { return true }

        // standardize line endings to the document line ending
        if let replacementString,  // = only attributes changed
           replacementString.lineEndingRanges().contains(where: { $0.value != textView.lineEnding })
        {
            return !textView.replace(with: replacementString.replacingLineEndings(with: textView.lineEnding),
                                     range: affectedCharRange, selectedRange: nil)
        }

        return true
    }


    /// Confirms a Paste-to-Draft capture (PRP 29) with a brief, muted frosted toast — the only
    /// visible trace of the otherwise-silent capture, so the user knows the snippet became a
    /// named, runnable draft. Reuses the Runner's HUD for a consistent, theme-tinted micro-interaction.
    private func confirmSnippetCapture(_ capture: Document.SnippetCapture) {

        guard let host = self.view.window?.contentView else { return }

        let message: String = if let language = capture.languageName {
            String(localized: "Snippet.captured.language",
                   defaultValue: "\(language) draft saved",
                   table: "Document",
                   comment: "frosted toast after a pasted snippet is auto-saved as a draft; %@ is the detected language")
        } else {
            String(localized: "Snippet.captured",
                   defaultValue: "Draft saved",
                   table: "Document",
                   comment: "frosted toast after a pasted snippet is auto-saved as a draft")
        }

        RunnerHUD.show(in: host, symbol: "doc.text.badge.plus", message: message)
    }


    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {

        // add "Inspect Character" menu item if single character is selected
        if self.textView.selectsSingleCharacter == true {
            menu.insertItem(.init(title: String(localized: "Inspect Character", table: "MainMenu"),
                                  systemImage: "character.bubble",
                                  action: #selector(showSelectionInfo)),
                            at: 1)
        }

        return menu
    }


    func textViewDidChangeSelection(_ notification: Notification) {

        guard
            let textView = notification.object as? NSTextView,
            !textView.hasMarkedText()
        else { return }

        self.document.updateSelectedRanges(textView.selectedRanges.map(\.rangeValue))
    }


    // MARK: Action Messages

    /// Shows the Go To sheet.
    @IBAction func gotoLocation(_ sender: Any?) {

        let textView = self.textView
        let string = textView.string
        let lineNumber = string.lineNumber(at: textView.selectedRange.location)
        let lineCount = (string as NSString).substring(with: textView.selectedRange).numberOfLines
        let lineRange = FuzzyRange(location: lineNumber, length: lineCount)

        self.view.window?.beginSheet {
            GoToLineView(lineRange: lineRange) { lineRange in
                guard let range = textView.string.rangeForLine(in: lineRange) else { return false }

                textView.select(range: range)

                return true
            }
            .scenePadding()
        }
    }


    /// Shows the character information by popover.
    @IBAction func showSelectionInfo(_ sender: Any?) {

        guard
            self.textView.selectsSingleCharacter,
            let character = self.textView.selectedString.first
        else { return assertionFailure() }

        let view = NSHostingView(rootView: CharacterInspectorView(character).padding(14))
        view.frame.size = view.intrinsicContentSize
        let popoverController = DetachablePopoverViewController()
        popoverController.view = view

        let textView = self.textView
        let positioningRect = textView.boundingRect(for: textView.selectedRange)?.insetBy(dx: -4, dy: -4) ?? .zero

        textView.scrollRangeToVisible(textView.selectedRange)
        textView.showFindIndicator(for: textView.selectedRange)
        self.present(popoverController, asPopoverRelativeTo: positioningRect, of: textView, preferredEdge: .minY, behavior: .semitransient)
    }


    // MARK: Public Methods

    /// The visibility of the line number view.
    var showsLineNumber: Bool {

        get { self.lineNumberView.isHidden == false }
        set { self.lineNumberView.isHidden = !newValue }
    }


    // MARK: Private Methods

    /// The accessibility help text for the editor text view.
    private var editorAccessibilityHelp: String? {

        let counter = self.document.counter
        let components = CountType.allCases
            .filter { counter.statusBarRequirements.contains($0.counterTypes) }
            .compactMap { type in
                counter.result.formattedValue(type: type, forAccessibility: true)
                    .map { "\(type.label): \($0)" }
            }

        return components.isEmpty ? nil : components.joined(separator: ", ")
    }


    /// Shows a popover indicating the given image and live text detection.
    ///
    /// - Parameter image: The image to scan text.
    private func popoverLiveText(image: NSImage) {

        let textView = self.textView
        let rootView = LiveTextInsertionView(image: image) { [weak textView] string in
            guard let textView else { return }
            textView.replace(with: string, range: textView.selectedRange, selectedRange: nil)
        }
        let viewController = NSHostingController(rootView: rootView)
        viewController.sizingOptions = .preferredContentSize

        let positioningRect = textView.boundingRect(for: textView.selectedRange)?.insetBy(dx: -1, dy: -1) ?? .zero

        textView.scrollRangeToVisible(textView.selectedRange)
        self.present(viewController, asPopoverRelativeTo: positioningRect, of: textView, preferredEdge: .maxY, behavior: .transient)
    }


}


extension EditorTextViewController: NSUserInterfaceValidations {

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {

        switch item.action {
            case #selector(showSelectionInfo):
                return self.textView.selectsSingleCharacter == true

            case nil:
                return false

            default:
                return true
        }
    }
}


extension EditorTextViewController: EditorTextView.Delegate {

    /// Opens dropped files as documents, or inserts text for clippings / matching file-drop snippets.
    ///
    /// - Parameter urls: The file URLs of dropped files.
    /// - Returns: Whether the file drop was handled.
    func editorTextView(_ textView: EditorTextView, readDroppedURLs urls: [URL]) -> Bool {

        guard !urls.isEmpty else { return false }

        let fileDropItems = UserDefaults.standard[.fileDropArray].map(FileDropItem.init(dictionary:))

        var urlsToOpen: [URL] = []
        let replacementString = urls.reduce(into: "") { string, url in
            // text clippings exist to be inserted, not opened
            if url.pathExtension == TextClipping.pathExtension, let textClipping = try? TextClipping(contentsOf: url) {
                string += textClipping.string
                return
            }

            // a matching file-drop snippet is an intentional insert (e.g. Markdown image) → keep it
            if let fileDropItem = fileDropItems.first(where: { $0.supports(extension: url.pathExtension, scope: self.document.syntaxName) }) {
                string += fileDropItem.dropText(forFileURL: url, documentURL: self.document.fileURL)
                return
            }

            // a non-file URL (http, etc.) can't be opened as a document → insert it as text
            guard url.isFileURL else {
                if !string.isEmpty {
                    string += textView.lineEnding.string
                }
                string += url.absoluteString
                return
            }

            // otherwise: open the dropped file as a document instead of pasting its path
            urlsToOpen.append(url)
        }

        // open the plain dropped files
        for url in urlsToOpen {
            Task { @MainActor in
                do {
                    try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
                } catch {
                    NSApp.presentError(error)
                }
            }
        }

        // insert any snippet / clipping / URL text that was built
        if !replacementString.isEmpty {
            let standardizedReplacementString = replacementString.replacingLineEndings(with: textView.lineEnding)
            if textView.shouldChangeText(in: textView.rangeForUserTextChange, replacementString: standardizedReplacementString) {
                textView.replaceCharacters(in: textView.rangeForUserTextChange, with: standardizedReplacementString)
                textView.didChangeText()
            }
        }

        return true
    }
}


extension EditorTextViewController: NSFontChanging {

    // MARK: Font Changing Methods

    /// Restricts items in the font panel toolbar.
    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {

        [.collection, .face, .size]
    }
}


// MARK: Extensions

private extension EditorTextView {

    /// Applies the given syntax settings.
    ///
    /// - Parameter syntax: The syntax to apply.
    func applySyntax(_ syntax: Syntax) {

        self.commentDelimiters = syntax.commentDelimiters
        self.indentTokens = syntax.indentation.blockDelimiters.compactMap {
            IndentToken(begin: $0.begin, end: $0.end, ignoreCase: $0.ignoreCase)
        }
        self.quoteDelimiters = syntax.stringDelimiters + syntax.characterDelimiters
    }


    /// Updates the settings for the given mode.
    ///
    /// - Parameter mode: The mode options to apply.
    func applyMode(_ mode: ModeOptions) {

        self.defaultFontType = mode.fontType
        self.setFont(type: mode.fontType)

        self.smartInsertDeleteEnabled = mode.smartInsertDelete
        self.isAutomaticDashSubstitutionEnabled = mode.automaticDashSubstitution
        self.isAutomaticQuoteSubstitutionEnabled = mode.automaticQuoteSubstitution
        self.isAutomaticTextReplacementEnabled = mode.automaticTextReplacement
        self.isAutomaticPeriodSubstitutionEnabled = mode.automaticPeriodSubstitution
        self.isAutomaticSymbolBalancingEnabled = mode.automaticSymbolBalancing
    }
}


// MARK: -

private extension MultiCursorEditing {

    var selectsSingleCharacter: Bool {

        !self.hasMultipleInsertions && self.selectedString.compareCount(with: 1) == .equal
    }
}
