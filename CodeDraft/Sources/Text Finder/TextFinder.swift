//
//  TextFinder.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2015-01-03.
//
//  ---------------------------------------------------------------------------
//
//  © 2015-2026 1024jp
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
import Defaults
import LineEnding
import StringUtils
import TextFind
import ValueRange

@MainActor @objc protocol TextFinderClient: AnyObject {
    
    func performEditorTextFinderAction(_ sender: Any?)
    func matchNext(_ sender: Any?)
    func matchPrevious(_ sender: Any?)
    func incrementalSearch(_ sender: Any?)
}


struct FindResult {
    
    var action: TextFind.Action
    var count: Int
    var currentMatchIndex: Int?
    var matchedRange: NSRange?
}


struct FindAllMatch: Identifiable {
    
    let id = UUID()
    
    var range: NSRange
    var lineNumber: Int
    var inlineLocation: Int
    var attributedLineString: NSAttributedString
}


struct FindMatchesCache {
    
    struct FindOptions: Equatable {
        
        var textVersion: Int
        var findString: String
        var mode: TextFind.Mode
        var inSelection: Bool
        var selectedRanges: [NSRange]
    }
    
    
    var options: FindOptions
    var matches: [NSRange]
}


// MARK: -

@MainActor final class TextFinder {
    
    // MARK: Notification Messages

    struct DidFindMessage: NotificationCenter.MainActorMessage {

        typealias Subject = TextFinder

        var result: FindResult
        var clientIdentifier: ObjectIdentifier
    }


    struct DidFindAllMessage: NotificationCenter.MainActorMessage {

        typealias Subject = TextFinder

        var findString: String = ""
        var matches: [FindAllMatch] = []
        weak var client: NSTextView?
    }


    struct DidReplaceAllMessage: NotificationCenter.MainActorMessage {

        typealias Subject = TextFinder

        var count: Int
        var clientIdentifier: ObjectIdentifier
    }


    /// Posted when find-in-all-documents aggregates a new count (incremental update).
    struct DidAggregateAllDocsCountMessage: NotificationCenter.MainActorMessage {

        typealias Subject = TextFinder

        /// Total matches across all open documents.
        var totalCount: Int
        /// Number of documents that have at least one match.
        var fileCount: Int
        /// The client text view that triggered the aggregation.
        var clientIdentifier: ObjectIdentifier
    }
    
    
    // MARK: Enums
    
    enum Action: Int {
        
        // NSTextFinder.Action
        case showFindInterface = 1
        case nextMatch = 2
        case previousMatch = 3
        case replaceAll = 4
        case replace = 5
        case replaceAndFind = 6
        case setSearchString = 7
        case replaceAllInSelection = 8  // not supported
        case selectAll = 9
        case selectAllInSelection = 10  // not supported
        case hideFindInterface = 11     // not supported
        case showReplaceInterface = 12
        case hideReplaceInterface = 13  // not supported
        
        // TextFinder.Action
        case findAll = 101
        case setReplaceString = 102
        case highlight = 103
        case unhighlight = 104
    }
    
    
    // MARK: Public Properties
    
    let settings: TextFinderSettings = .shared
    
    weak var client: NSTextView!  { didSet { self.observeClientTextChanges() } }
    
    
    // MARK: Private Properties
    
    private(set) var findMatchesCache: FindMatchesCache?
    private var textVersion = 0
    
    private var findTask: Task<Void, any Error>?
    private var highlightObservationTask: Task<Void, Never>?
    private var textChangeObserver: (any NSObjectProtocol)?
    
    
    // MARK: Lifecycle
    
    isolated deinit {
        self.findTask?.cancel()
        self.highlightObservationTask?.cancel()
        self.removeTextChangeObserver()
    }
    
    
    // MARK: Public Methods
    
    /// Schedules an incremental search.
    func incrementalSearch() {

        self.findTask?.cancel()
        self.findTask = Task(priority: .userInitiated) {
            try await Task.sleep(for: .seconds(0.2), tolerance: .seconds(0.05))  // debounce
            if UserDefaults.standard[.findInAllDocuments] {
                try await self.aggregateAllDocumentsCount()
            } else {
                try await self.find(forward: true, isIncremental: true)
            }
        }
    }
    
    
    /// Allows validation of the find action before performing.
    ///
    /// - Parameter action: The sender’s tag.
    /// - Returns: `true` if the operation is valid; otherwise `false`.
    func validateAction(_ action: Action) -> Bool {
        
        switch action {
            case .showFindInterface:
                true

            case .nextMatch,
                 .previousMatch,
                 .setSearchString,
                 .selectAll,
                 .findAll,
                 .setReplaceString:
                self.client.isSelectable
                
            case .replaceAll,
                 .replace,
                 .replaceAndFind:
                self.client.isEditable
                
            case .highlight,
                 .unhighlight:
                true
                
            case .showReplaceInterface:
                true

            case .selectAllInSelection,
                 .replaceAllInSelection,
                 .hideFindInterface,
                 .hideReplaceInterface:
                // not supported in TextFinder
                false
        }
    }
    
    
    /// Performs the specified text finding action.
    ///
    /// - Parameter action: The text finding action.
    func performAction(_ action: Action, representedItem: Any? = nil) {

        guard self.validateAction(action) else { return }

        switch action {
            case .showFindInterface:
                break  // handled by EditorTextView → findBarRequestHandler

            case .nextMatch:
                self.nextMatch()

            case .previousMatch:
                self.previousMatch()

            case .replaceAll:
                self.replaceAll()

            case .replace:
                self.replace()

            case .replaceAndFind:
                self.replaceAndFind()

            case .setSearchString:
                self.setSearchString()

            case .selectAll:
                self.selectAll()

            case .showReplaceInterface:
                break  // handled by EditorTextView → findBarRequestHandler

            case .replaceAllInSelection,
                 .selectAllInSelection,
                 .hideFindInterface,
                 .hideReplaceInterface:
                // not supported by TextFinder
                assertionFailure()

            case .findAll:
                self.findAll()

            case .setReplaceString:
                self.setReplaceString()

            case .highlight:
                self.highlight()

            case .unhighlight:
                self.unhighlight()
        }
    }
    
    
    // MARK: Private Actions
    
    /// Finds the next matched string.
    private func nextMatch() {

        self.findTask?.cancel()
        self.findTask = Task(priority: .userInitiated) {
            if UserDefaults.standard[.findInAllDocuments] {
                try await self.findAcrossAllDocuments(forward: true)
            } else {
                try await self.find(forward: true)
            }
        }
    }


    /// Finds the previous matched string.
    private func previousMatch() {

        self.findTask?.cancel()
        self.findTask = Task(priority: .userInitiated) {
            if UserDefaults.standard[.findInAllDocuments] {
                try await self.findAcrossAllDocuments(forward: false)
            } else {
                try await self.find(forward: false)
            }
        }
    }
    
    
    /// Selects all matched strings.
    private func selectAll() {
        
        self.findTask?.cancel()
        self.findTask = Task(priority: .userInitiated) {
            try await self.selectAllMatches()
        }
    }
    
    
    /// Finds all matched strings and shows results in a table.
    private func findAll() {
        
        Task {
            await self.findAll(showsList: true, actionName: String(localized: "Find All", table: "TextFind"))
        }
    }
    
    
    /// Highlights all matched strings.
    private func highlight() {
        
        Task {
            await self.findAll(showsList: false, actionName: String(localized: "Highlight All", table: "TextFind"))
        }
    }
    
    
    /// Removes all of current highlights in the frontmost textView.
    private func unhighlight() {
        
        self.highlightObservationTask?.cancel()
        self.highlightObservationTask = nil
        
        self.client.unhighlight(nil)
    }
    
    
    /// Replaces matched string in selection with replacementString.
    private func replace() {
        
        if self.replaceSelected() {
            self.client.centerSelectionInVisibleArea(self)
        } else {
            NSSound.beep()
        }
        
        self.settings.noteReplaceHistory()
    }
    
    
    /// Replaces matched string with replacementString and selects the next match.
    private func replaceAndFind() {
        
        self.replaceSelected()
        
        self.findTask?.cancel()
        self.findTask = Task(priority: .userInitiated) {
            try await self.find(forward: true)
        }
        
        self.settings.noteReplaceHistory()
    }
    
    
    /// Replaces all matched strings with given string.
    private func replaceAll() {
        
        Task {
            await self.replaceAll()
        }
    }
    
    
    /// Sets the selected string to find field.
    private func setSearchString() {
        
        self.settings.findString = self.client.selectedString
        self.settings.usesRegularExpression = false  // auto-disable regex
    }
    
    
    /// Sets the selected string to replace field.
    private func setReplaceString() {
        
        self.settings.replacementString = self.client.selectedString
    }
    
    
    // MARK: Private Methods
    
    /// Observes text changes in the current client and invalidates cache.
    private func observeClientTextChanges() {
        
        self.removeTextChangeObserver()
        
        guard let textStorage = self.client?.textStorage else { return }
        
        self.textChangeObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: .main) { [weak self] notification in
            let textStorage = notification.object as! NSTextStorage
            
            guard textStorage.editedMask.contains(.editedCharacters) else { return }
            
            MainActor.assumeIsolated {
                self?.findTask?.cancel()
                self?.invalidateFindMatchesCache()
            }
        }
    }
    
    
    /// Removes text change observer if set.
    private func removeTextChangeObserver() {
        
        guard let textChangeObserver else { return }
        
        NotificationCenter.default.removeObserver(textChangeObserver)
        self.textChangeObserver = nil
    }
    
    
    /// Invalidates cached find matches.
    private func invalidateFindMatchesCache() {
        
        self.findMatchesCache = nil
        self.textVersion &+= 1
    }
    
    
    /// Returns cached matches or creates a new cache from the current find state.
    ///
    /// - Parameters:
    ///   - textFind: The current find state.
    ///   - client: The text view used to create the find state.
    /// - Returns: Matched ranges.
    /// - Throws: `CancellationError`
    private func findMatches(for textFind: TextFind, in client: NSTextView) async throws -> [NSRange] {
        
        let options = self.findOptions(for: textFind)
        
        if let cache = self.findMatchesCache, cache.options == options {
            return cache.matches
        }
        
        let task = Task.detached(priority: .userInitiated) {
            try textFind.matches
        }
        let matches = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        
        try Task.checkCancellation()
        
        guard
            let currentClient = self.client,
            currentClient === client,
            self.currentFindOptions(for: client) == options
        else { throw CancellationError() }
        
        self.findMatchesCache = FindMatchesCache(options: options, matches: matches)
        
        return matches
    }
    
    
    /// Checks the Find action can be performed and alerts if needed.
    ///
    /// - Parameter presentsError: Whether shows error dialog on the find panel.
    /// - Returns: A TextFind object with the current state and the client used for the preparation, or `nil` if not ready.
    private func prepareTextFind(presentsError: Bool = true) -> (textFind: TextFind, client: NSTextView)? {

        guard let client = self.client else { return nil }

        let findString = self.findString(for: client)
        let string = client.string.immutable
        let mode = self.settings.mode
        let selectedRanges = client.selectedRanges.map(\.rangeValue)
        let inSelection = self.effectiveInSelection(for: client)

        let textFind: TextFind
        do {
            textFind = try TextFind(for: string, findString: findString, mode: mode, inSelection: inSelection, selectedRanges: selectedRanges)
        } catch {
            guard presentsError else { return nil }

            NSSound.beep()
            return nil
        }

        return (textFind, client)
    }


    /// The effective "find in selection" state for the given client.
    ///
    /// Honors the user's `findInSelection` preference, but only when there is an actual
    /// (non-empty) selection. With a bare caret it falls back to whole-document search instead
    /// of silently failing: `TextFind` throws `.emptyInSelectionSearch` for an in-selection
    /// search with no selection, which (on the beep-suppressed incremental path) would leave
    /// search, highlighting, and replace doing nothing at all with no feedback.
    private func effectiveInSelection(for client: NSTextView) -> Bool {

        self.settings.inSelection && !client.selectedRanges.map(\.rangeValue).allSatisfy(\.isEmpty)
    }


    /// Returns the current find options for the given text view.
    ///
    /// - Parameter client: The text view to evaluate.
    /// - Returns: The find options representing the current settings and text state.
    private func currentFindOptions(for client: NSTextView) -> FindMatchesCache.FindOptions {

        let inSelection = self.effectiveInSelection(for: client)

        return FindMatchesCache.FindOptions(textVersion: self.textVersion,
                                            findString: self.findString(for: client),
                                            mode: self.settings.mode,
                                            inSelection: inSelection,
                                            selectedRanges: inSelection ? client.selectedRanges.map(\.rangeValue) : [])
    }
    
    
    /// Returns the cache options for the given text find state.
    ///
    /// - Parameter textFind: The find state used to create matches.
    /// - Returns: The find options representing the given find state.
    private func findOptions(for textFind: TextFind) -> FindMatchesCache.FindOptions {
        
        FindMatchesCache.FindOptions(textVersion: self.textVersion,
                                     findString: textFind.findString,
                                     mode: textFind.mode,
                                     inSelection: textFind.inSelection,
                                     selectedRanges: textFind.inSelection ? textFind.selectedRanges : [])
    }
    
    
    /// Returns the find string normalized to the given text view's line endings,
    /// optionally with escape sequences unescaped (literal mode only).
    ///
    /// - Parameter client: The text view whose line endings are used for normalization.
    /// - Returns: The normalized find string.
    private func findString(for client: NSTextView) -> String {

        let lineEnding = (client as? EditorTextView)?.lineEnding ?? .lf
        var string = self.settings.findString

        // Unescape escape sequences in literal mode only (regex handles its own escaping).
        if UserDefaults.standard[.findInterpretsEscapes] && !UserDefaults.standard[.findUsesRegularExpression] {
            string = string.unescapingSearchEscapes
        }

        return string.replacingLineEndings(with: lineEnding)
    }


    /// Returns the replacement string, optionally with escape sequences unescaped
    /// (literal mode only — regex replacement unescaping is handled by TextFind itself).
    private var effectiveReplacementString: String {

        let raw = self.settings.replacementString
        guard UserDefaults.standard[.findInterpretsEscapes] && !UserDefaults.standard[.findUsesRegularExpression] else {
            return raw
        }
        return raw.unescapingSearchEscapes
    }
    
    
    // MARK: All-Documents Helpers

    /// Returns an ordered list of all open `EditorTextView` instances suitable for cross-document
    /// search.  The current client's document is placed first so relative forward/backward
    /// navigation is always relative to the in-focus document.
    ///
    /// - Returns: Text views ordered: [current, next…, …, previous in wrap-around order].
    private func allOpenTextViews() -> [NSTextView] {

        let docs = NSDocumentController.shared.documents.compactMap { $0 as? Document }
        var views: [NSTextView] = []
        for doc in docs {
            // Prefer the focused text view for the current document; fall back to the first.
            if let tv = doc.textView ?? doc.textViews.first {
                views.append(tv)
            }
        }
        return views
    }


    /// Counts all matches across every open document and posts a
    /// `DidAggregateAllDocsCountMessage` so the bar can display "12 in 4 files".
    ///
    /// This is the incremental-search path when "All Open Documents" scope is active.
    /// - Throws: `CancellationError`
    private func aggregateAllDocumentsCount() async throws {

        guard let client = self.client else { return }

        let findString = self.findString(for: client)
        guard !findString.isEmpty else {
            // Empty query: post zeroed-out result so bar clears.
            let message = DidAggregateAllDocsCountMessage(totalCount: 0, fileCount: 0, clientIdentifier: ObjectIdentifier(client))
            NotificationCenter.default.post(message, subject: self)
            return
        }

        let mode = self.settings.mode
        let views = self.allOpenTextViews()

        var totalCount = 0
        var fileCount = 0

        for textView in views {
            try Task.checkCancellation()

            let string = textView.string.immutable
            let lineEnding = (textView as? EditorTextView)?.lineEnding ?? .lf
            var normalizedFindString = self.settings.findString
            if UserDefaults.standard[.findInterpretsEscapes] && !UserDefaults.standard[.findUsesRegularExpression] {
                normalizedFindString = normalizedFindString.unescapingSearchEscapes
            }
            normalizedFindString = normalizedFindString.replacingLineEndings(with: lineEnding)

            guard let textFind = try? TextFind(for: string, findString: normalizedFindString, mode: mode, inSelection: false, selectedRanges: [NSRange()]) else { continue }

            let task = Task.detached(priority: .userInitiated) {
                (try? textFind.matches) ?? []
            }
            let matches = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }

            try Task.checkCancellation()

            if !matches.isEmpty {
                totalCount += matches.count
                fileCount += 1
            }

            // Highlight matches in the current client only (non-disruptive).
            if textView === client {
                let matchColor = (textView as? EditorTextView)?.searchMatchHighlightColor ?? .unemphasizedSelectedTextBackgroundColor
                textView.updateRoundedSearchBackgroundColor(matchColor, ranges: matches)

                self.highlightObservationTask?.cancel()
                self.highlightObservationTask = Task { [weak textView] in
                    for await _ in NotificationCenter.default.notifications(named: NSWindow.didResignKeyNotification).map(\.name) {
                        textView?.unhighlight(nil)
                        break
                    }
                }
            }
        }

        try Task.checkCancellation()

        let message = DidAggregateAllDocsCountMessage(totalCount: totalCount, fileCount: fileCount, clientIdentifier: ObjectIdentifier(client))
        NotificationCenter.default.post(message, subject: self)
    }


    /// Finds the next/previous match across all open documents, jumping to the next document when
    /// the current one is exhausted.
    ///
    /// Focus handling: the target document's window is brought to the front via
    /// `orderFront(_:)` (not `makeKeyAndOrderFront`) so the find bar keeps focus.
    /// Only if the match is in a *different* document is the window ordered forward.
    ///
    /// - Parameter forward: `true` for next match, `false` for previous.
    /// - Throws: `CancellationError`
    private func findAcrossAllDocuments(forward: Bool) async throws {

        guard let currentClient = self.client else { return }

        // Guard against empty query early (each document normalizes its own line endings below).
        guard !self.settings.findString.isEmpty else { return }

        let mode = self.settings.mode
        let allViews = self.allOpenTextViews()

        guard !allViews.isEmpty else { return }

        // Build an ordered traversal starting from the current document.
        let currentIndex = allViews.firstIndex(where: { $0 === currentClient }) ?? 0
        let orderedViews: [NSTextView]
        if forward {
            orderedViews = Array(allViews[currentIndex...]) + Array(allViews[..<currentIndex])
        } else {
            // For backward: start at current, walk backwards wrapping to end.
            orderedViews = Array(allViews[...currentIndex].reversed()) + Array(allViews[(currentIndex + 1)...].reversed())
        }

        for (traversalIndex, textView) in orderedViews.enumerated() {
            try Task.checkCancellation()

            let isCurrentDoc = textView === currentClient
            let string = textView.string.immutable
            let lineEnding = (textView as? EditorTextView)?.lineEnding ?? .lf
            var normalizedFindString = self.settings.findString
            if UserDefaults.standard[.findInterpretsEscapes] && !UserDefaults.standard[.findUsesRegularExpression] {
                normalizedFindString = normalizedFindString.unescapingSearchEscapes
            }
            normalizedFindString = normalizedFindString.replacingLineEndings(with: lineEnding)

            // For the first document (current), use its actual selection as the cursor position
            // so we don't re-select the same match.  For subsequent documents, start from the
            // very beginning (forward) or very end (backward).
            let selectedRanges: [NSRange]
            if isCurrentDoc {
                selectedRanges = textView.selectedRanges.map(\.rangeValue)
            } else {
                let len = string.utf16.count
                selectedRanges = forward ? [NSRange(location: 0, length: 0)] : [NSRange(location: len, length: 0)]
            }

            guard let textFind = try? TextFind(for: string, findString: normalizedFindString, mode: mode, inSelection: false, selectedRanges: selectedRanges.isEmpty ? [NSRange()] : selectedRanges) else { continue }

            let task = Task.detached(priority: .userInitiated) {
                (try? textFind.matches) ?? []
            }
            let matches = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }

            try Task.checkCancellation()

            guard !matches.isEmpty else { continue }

            // Find the next/previous match from the cursor position.
            let result = textFind.find(in: matches, forward: forward, includingSelection: false, wraps: false)

            guard let result else {
                // No match in this doc in the desired direction — continue to the next.
                continue
            }

            // We found a match. Navigate to it.
            let matchRange = result.range
            let isWrapped = traversalIndex > 0  // jumped at least one document
            let isDifferentDocument = !isCurrentDoc

            if isDifferentDocument {
                // Bring the target window forward without stealing first-responder from the
                // find bar — `orderFront` raises the window in z-order but doesn't change
                // key/main window status, preserving the bar's focus.
                textView.window?.orderFront(nil)
            }

            textView.select(range: matchRange)
            if let editor = textView as? EditorTextView {
                editor.pulseFindMatch(in: matchRange)
            } else {
                textView.showFindIndicator(for: matchRange)
            }

            if isWrapped || result.wrapped {
                textView.enclosingScrollView?.superview?.showHUD(symbol: .wrap(flipped: !forward))
                AccessibilityNotification.Announcement(String(localized: "Search wrapped.", table: "TextFind", comment: "Announced when the search restarted from the beginning.")).post()
            }

            // Report to the find bar.  Always report against the *original* client's ID so the
            // bar (which observes by client ID) sees the update.  Also post a separate aggregate
            // count refresh so the "12 in 4 files" label stays accurate.
            let currentMatchIndex: Int?
            let idx = matches.partitioningIndex { $0.lowerBound >= matchRange.lowerBound }
            currentMatchIndex = (idx < matches.endIndex && matches[idx] == matchRange) ? idx + 1 : nil

            let findResult = FindResult(action: .find, count: matches.count, currentMatchIndex: currentMatchIndex, matchedRange: matchRange)
            self.notify(findResult, for: currentClient)
            self.settings.noteFindHistory()

            // Refresh aggregate count asynchronously so bar shows "12 in 4 files".
            Task { [weak self] in
                try? await self?.aggregateAllDocumentsCount()
            }

            return
        }

        // Nothing found across any document.
        currentClient.enclosingScrollView?.superview?.showHUD(symbol: forward ? .reachBottom : .reachTop)
        NSSound.beep()
    }


    /// Performs a single find.
    ///
    /// - Parameters:
    ///   - forward: The flag whether finds forward or backward.
    ///   - isIncremental: Whether is the incremental search.
    /// - Throws: `CancellationError`
    private func find(forward: Bool, isIncremental: Bool = false) async throws {
        
        assert(forward || !isIncremental)
        
        guard let (textFind, client) = self.prepareTextFind(presentsError: !isIncremental) else { return }
        
        let wraps = self.settings.isWrap
        
        let matches = try await self.findMatches(for: textFind, in: client)
        let result = textFind.find(in: matches, forward: forward, includingSelection: isIncremental, wraps: wraps)
        let matchedRange = isIncremental ? nil : result?.range
        
        let currentMatchIndex: Int?
        if let matchedRange {
            let index = matches.partitioningIndex { $0.lowerBound >= matchedRange.lowerBound }
            currentMatchIndex = (index < matches.endIndex && matches[index] == matchedRange) ? index + 1 : nil
        } else {
            currentMatchIndex = nil
        }
        
        // mark all matches with a rounded, theme-accent background block
        if isIncremental {
            let matchColor = (client as? EditorTextView)?.searchMatchHighlightColor ?? .unemphasizedSelectedTextBackgroundColor
            client.updateRoundedSearchBackgroundColor(matchColor, ranges: matches)
            
            // unmark either when the client view resigned the key window or when the Find panel closed
            self.highlightObservationTask?.cancel()
            self.highlightObservationTask = Task { [weak client] in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.didResignKeyNotification).map(\.name) {
                    client?.unhighlight(nil)
                    break
                }
            }
        }
        
        // found feedback
        if let result {
            client.select(range: result.range)
            if let editor = client as? EditorTextView {
                editor.pulseFindMatch(in: result.range)  // themed, muted bounce-pulse
            } else {
                client.showFindIndicator(for: result.range)
            }
            
            if result.wrapped {
                client.enclosingScrollView?.superview?.showHUD(symbol: .wrap(flipped: !forward))
                AccessibilityNotification.Announcement(String(localized: "Search wrapped.", table: "TextFind", comment: "Announced when the search restarted from the beginning.")).post()
            }
        } else if !isIncremental {
            client.enclosingScrollView?.superview?.showHUD(symbol: forward ? .reachBottom : .reachTop)
            NSSound.beep()
        }
        
        let findResult = FindResult(action: .find, count: matches.count, currentMatchIndex: currentMatchIndex, matchedRange: matchedRange)
        self.notify(findResult, for: client)
        if !isIncremental {
            self.settings.noteFindHistory()
        }
    }
    
    
    /// Selects all matched strings asynchronously.
    private func selectAllMatches() async throws {
        
        guard let (textFind, client) = self.prepareTextFind() else { return }
        
        let matchedRanges = try await self.findMatches(for: textFind, in: client)
        client.selectedRanges = matchedRanges as [NSValue]
        
        self.notify(FindResult(action: .find, count: matchedRanges.count), for: client)
        self.settings.noteFindHistory()
    }
    
    
    /// Replaces a matched string in selection with replacementString.
    ///
    /// - Returns: `true` if replacement succeeded; otherwise, `false`.
    @discardableResult private func replaceSelected() -> Bool {

        guard let (textFind, client) = self.prepareTextFind() else { return false }

        let replacementString = self.effectiveReplacementString
        let preservesCase = UserDefaults.standard[.findPreservesCase]

        guard let result = textFind.replace(with: replacementString, preservesCase: preservesCase) else { return false }

        // apply replacement to text view
        let didReplace = client.replace(with: result.value, range: result.range,
                                        selectedRange: NSRange(location: result.range.location,
                                                               length: result.value.length),
                                        actionName: String(localized: "Replace", table: "TextFind"))

        if didReplace {
            self.invalidateFindMatchesCache()
        }

        return didReplace
    }
    
    
    /// Finds all matched strings and applies the result to views.
    ///
    /// - Parameters:
    ///   - showsList: Whether shows the result view when finished.
    ///   - actionName: The name of the action to display in the progress sheet.
    private func findAll(showsList: Bool, actionName: String) async {
        
        guard let (textFind, client) = self.prepareTextFind() else { return }
        
        let wasEditable = client.isEditable
        client.isEditable = false
        defer { client.isEditable = wasEditable }
        
        let progress = FindProgress(scope: textFind.scopeRange)
        let task = Task.detached(priority: .userInitiated) {
            let highlightColors = NSColor.textHighlighterColor.decompose(into: textFind.numberOfCaptureGroups + 1)
            let lineCounter = LineCounter(string: textFind.string)
            
            var highlights: [ValueRange<NSColor>] = []
            var resultMatches: [FindAllMatch] = []  // not used if showsList is false
            
            textFind.findAll { matches, stop in
                guard progress.state != .cancelled else {
                    stop = true
                    return
                }
                
                // highlight
                highlights += matches.enumerated()
                    .filter { !$0.element.isEmpty }
                    .map { ValueRange(value: highlightColors[$0.offset], range: $0.element) }
                
                // build find result for table
                if showsList {
                    let matchedRange = matches[0]
                    
                    // build a highlighted line string for result table
                    let lineFragmentRange = lineCounter.lineContentsRange(for: matchedRange)
                        .clamped(around: matchedRange, maxLength: 1024)  // -> limit to avoid out of memory with very long lines
                    let lineString = (textFind.string as NSString).substring(with: lineFragmentRange)
                    let attrLineString = NSMutableAttributedString(string: lineString)
                    for (color, range) in zip(highlightColors, matches) where !range.isEmpty {
                        guard let inlineRange = range.shifted(by: -lineFragmentRange.location).intersection(attrLineString.range) else { continue }
                        attrLineString.addAttribute(.backgroundColor, value: color, range: inlineRange)
                    }
                    
                    let lineNumber = lineCounter.lineNumber(at: matchedRange.location)
                    let inlineLocation = matchedRange.location - lineFragmentRange.location
                    
                    resultMatches.append(.init(range: matchedRange, lineNumber: lineNumber, inlineLocation: inlineLocation, attributedLineString: attrLineString))
                }
                
                progress.updateCompletedUnit(to: matches[0].upperBound)
                progress.incrementCount()
            }
            
            return (highlights, resultMatches)
        }
        
        // present progress view
        client.window?.beginSheet {
            FindProgressView(actionName, progress: progress, action: .find)
                .scenePadding()
        }
        
        // perform
        let (highlights, matches) = await task.value
        
        guard progress.state != .cancelled else { return }
        
        self.highlightObservationTask?.cancel()
        self.highlightObservationTask = nil
        
        client.updateBackgroundColors(highlights)
        
        if highlights.isEmpty {
            NSSound.beep()
        }
        
        progress.finish()
        
        self.notify(FindResult(action: .find, count: matches.count), for: client)
        
        if showsList {
            let message = DidFindAllMessage(findString: textFind.findString, matches: matches, client: client)
            NotificationCenter.default.post(message, subject: self)
        }
        
        self.settings.noteFindHistory()
    }
    
    
    /// Replaces all matched strings and applies the result to views.
    private func replaceAll() async {

        guard let (textFind, client) = self.prepareTextFind() else { return }

        client.isEditable = false
        defer { client.isEditable = true }

        let replacementString = self.effectiveReplacementString
        let preservesCase = UserDefaults.standard[.findPreservesCase]

        let progress = FindProgress(scope: textFind.scopeRange)
        let task = Task.detached(priority: .userInitiated) {
            textFind.replaceAll(with: replacementString, preservesCase: preservesCase) { range, count, stop in
                guard progress.state != .cancelled else {
                    stop = true
                    return
                }

                progress.updateCompletedUnit(to: range.upperBound)
                progress.incrementCount(by: count)
            }
        }

        // present progress view
        client.window?.beginSheet {
            FindProgressView(String(localized: "Replace All", table: "TextFind"), progress: progress, action: .replace)
                .scenePadding()
        }

        // perform
        let (replacementItems, selectedRanges) = await task.value

        client.isEditable = true

        guard progress.state != .cancelled else { return }

        if !replacementItems.isEmpty {
            // apply found strings to the text view
            client.replace(with: replacementItems.map(\.value), ranges: replacementItems.map(\.range), selectedRanges: selectedRanges,
                           actionName: String(localized: "Replace All", table: "TextFind"))
            self.invalidateFindMatchesCache()
        } else {
            NSSound.beep()
        }

        progress.finish()

        let replaceCount = progress.count
        self.notify(FindResult(action: .replace, count: replaceCount), for: client)

        // Notify the bar so it can show a transient "Replaced N" label without a modal.
        let identifier = ObjectIdentifier(client)
        NotificationCenter.default.post(DidReplaceAllMessage(count: replaceCount, clientIdentifier: identifier), subject: self)

        self.settings.noteReplaceHistory()
    }
    
    
    /// Notifies the find/replacement result to the user.
    ///
    /// - Parameters:
    ///   - result: The find/replacement result.
    ///   - client: The text view where performed the find/replacement.
    private func notify(_ result: FindResult, for client: NSTextView) {
        
        let identifier = ObjectIdentifier(client)
        let message = DidFindMessage(result: result, clientIdentifier: identifier)
        
        NotificationCenter.default.post(message, subject: self)
        AccessibilityNotification.Announcement(result.accessibilityPositionMessage ?? result.message).post()
    }
}
