//
//  URLDetector.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2020-02-15.
//
//  ---------------------------------------------------------------------------
//
//  © 2020-2026 1024jp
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

import AppKit.NSTextStorage
import OSLog
import StringUtils
import ValueRange

private extension Logger {
    // Same subsystem as Document.swift so both appear under the "document" category in Console.
    static let urlDetector = Logger(subsystem: "com.coteditor.CotEditor", category: "document")
}

/// UTF-16 length above which the **full-document** URL scan is skipped.
/// Matches `largeDocumentThreshold` in Document.swift (4 000 000 chars ≈ 8 MB UTF-16).
/// Edited-range scans (already line-bounded) are always allowed through.
private let urlDetectorMaxScanLength = 4_000_000

@MainActor final class URLDetector {

    // MARK: Private Properties

    private let textStorage: NSTextStorage
    private var editedRanges: EditedRangeSet
    private let delay: Duration = .seconds(0.5)
    /// UTF-16 length above which a full-document scan is suppressed (passed in so callers can
    /// override; defaults to the module constant matching `largeDocumentThreshold`).
    private let maxScanLength: Int

    private var textEditingObserver: (any NSObjectProtocol)?
    private var task: Task<Void, any Error>?

    // Observer that waits for the first NSWindow.didBecomeKeyNotification before scheduling the
    // initial full-document URL scan. Observed with `object: nil` so it fires for any window —
    // URLDetector holds only a textStorage reference and cannot resolve the owning window directly.
    // The observer removes itself on first fire, making it one-shot.
    private var windowObserver: (any NSObjectProtocol)?


    // MARK: Lifecycle

    init(textStorage: NSTextStorage, maxScanLength: Int = urlDetectorMaxScanLength) {

        self.textStorage = textStorage
        self.maxScanLength = maxScanLength

        self.editedRanges = EditedRangeSet(range: textStorage.range)
        self.textEditingObserver = self.observeTextStorage(textStorage)

        // Defer the initial full-document scan until after the window is first shown on screen.
        // This avoids blocking the first render frame on large files.
        // The one-shot observer listens on any window becoming key (object: nil) because this
        // class only holds a textStorage reference. On first fire it removes itself and schedules
        // the scan with a 1.5-second delay to give the UI time to fully render.
        self.windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // One-shot: remove the observer immediately.
            MainActor.assumeIsolated {
                if let obs = self.windowObserver {
                    NotificationCenter.default.removeObserver(obs)
                    self.windowObserver = nil
                }
                // Schedule the initial full-document scan after a 1.5-second delay.
                // Cancel any previously scheduled edit-triggered task so we don't duplicate work;
                // the editedRanges set already includes the full document range from init, so the
                // initial scan covers all edits that occurred during the delay.
                self.task?.cancel()
                self.task = Task { [weak self] in
                    try await Task.sleep(for: .seconds(1.5))
                    try await self?.detectInvalidRanges()
                }
            }
        }
    }


    // MARK: Public Methods

    /// Stops the detection and removes highlights.
    func cancel() {

        self.textEditingObserver.map(NotificationCenter.default.removeObserver)
        self.textEditingObserver = nil

        // Remove the window-became-key observer if it has not yet fired.
        self.windowObserver.map(NotificationCenter.default.removeObserver)
        self.windowObserver = nil

        self.task?.cancel()
        self.task = nil

        self.textStorage.removeAttribute(.link, range: self.textStorage.range)
        self.editedRanges.clear()
    }
    
    
    // MARK: Private Methods
    
    /// Observes the changes of the given textStorage to detect URLs around the edited area.
    ///
    /// - Parameter textStorage: The text storage to observe.
    /// - Returns: The notification observer.
    private func observeTextStorage(_ textStorage: NSTextStorage) -> any NSObjectProtocol {
        
        NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: .main) { [weak self] notification in
            let textStorage = notification.object as! NSTextStorage
            
            guard textStorage.editedMask.contains(.editedCharacters) else { return }
            
            MainActor.assumeIsolated { [range = textStorage.editedRange, length = textStorage.changeInLength] in
                self?.invalidate(in: range, changeInLength: length)
            }
        }
    }
    
    
    /// Updates edited ranges by assuming the textStorage was edited.
    ///
    /// - Parameters:
    ///   - editedRange: The edited range.
    ///   - delta: The change in length.
    private func invalidate(in editedRange: NSRange, changeInLength delta: Int) {
        
        self.editedRanges.append(editedRange: editedRange, changeInLength: delta)
        
        self.task?.cancel()
        self.task = Task {
            try await Task.sleep(for: self.delay, tolerance: self.delay * 0.5)
            try await self.detectInvalidRanges()
        }
    }
    
    
    /// Updates URLs around the edited ranges.
    private func detectInvalidRanges() async throws {

        guard let invalidRange = self.editedRanges.range else { return }

        let string = self.textStorage.string as NSString
        let lowerBound = max(invalidRange.lowerBound - 1, 0)
        let upperBound = min(invalidRange.upperBound + 1, string.length)
        let parseRange = string.lineRange(for: NSRange(lowerBound..<upperBound))

        // Layer B: large-file guard — skip whole-document scans on oversized files.
        // Edited-range scans are line-bounded and are always a small fraction of the full document;
        // we only block when parseRange covers the entire text storage (initial scan seeded from
        // init, or any edit that dirtied the full range).
        // The threshold matches largeDocumentThreshold in Document.swift (UTF-16 length, not bytes).
        let docLength = self.textStorage.length
        if docLength > self.maxScanLength, parseRange.length >= docLength {
            Logger.urlDetector.notice("URL detection skipped: document \(docLength, privacy: .public) chars exceeds maxScanLength \(self.maxScanLength, privacy: .public)")
            self.editedRanges.clear()
            return
        }

        try await self.textStorage.linkURLs(in: parseRange)

        self.editedRanges.clear()
    }
}


extension NSTextStorage {
    
    /// Links detected URLs in the content.
    ///
    /// - Parameter range: The range where links are detected, or nil to detect all.
    /// - Throws: `CancellationError`
    @MainActor final func linkURLs(in range: NSRange? = nil) async throws {
        
        guard self.length > 0 else { return }
        
        let string = self.string.immutable
        let range = range ?? self.range
        
        let task: Task<[ValueRange<URL>], any Error> = .detached {
            try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
                .cancellableMatches(in: string, range: range)
                .compactMap { match in match.url.map { ValueRange(value: $0, range: match.range) } }
        }
        let links: [ValueRange<URL>] = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        
        try Task.checkCancellation()
        
        guard self.string.length == string.length else {
            // The text was edited while the detection task was running, so the ranges no longer
            // line up with the current storage. Bail quietly — a fresh detection pass is already
            // scheduled for the new content. (Trapping here crashes debug builds on fast typing.)
            return
        }
        
        guard !links.isEmpty || self.hasAttribute(.link, in: range) else { return }
        
        self.beginEditing()
        self.removeAttribute(.link, range: range)
        for link in links {
            self.addAttribute(.link, value: link.value, range: link.range)
        }
        self.endEditing()
    }
}
