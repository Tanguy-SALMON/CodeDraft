//
//  EditorTextView+SelectOccurrence.swift
//
//  CodeDraft
//
//  Created by CodeDraft on 2026-06-09.
//
//  ---------------------------------------------------------------------------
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
import Defaults
import StringUtils


// MARK: - Session State

extension EditorTextView {

    /// State carried across repeated ⌘D presses within one selection session.
    struct OccurrenceSession {

        /// The literal string being matched.
        var term: String

        /// When `true` the search was seeded from a word boundary expansion and should use
        /// whole-word matching for every subsequent press.
        var isWholeWord: Bool
    }


    /// Active ⌘D session, or `nil` when no session is running.
    ///
    /// Stored via `objc_getAssociatedObject` so it lives with the view instance without
    /// altering the stored-property layout of the class (which is defined in a separate file).
    var occurrenceSession: OccurrenceSession? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.occurrenceSession) as? OccurrenceSession }
        set { objc_setAssociatedObject(self, &AssociatedKeys.occurrenceSession, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }


    /// Guard flag: `true` while an occurrence action is mutating `selectedRanges` so that the
    /// `setSelectedRanges` hook does not prematurely clear the session.
    var isSelectingOccurrence: Bool {
        get { (objc_getAssociatedObject(self, &AssociatedKeys.isSelectingOccurrence) as? Bool) ?? false }
        set { objc_setAssociatedObject(self, &AssociatedKeys.isSelectingOccurrence, newValue as NSNumber, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }


    private enum AssociatedKeys {
        static var occurrenceSession = 0
        static var isSelectingOccurrence = 1
    }
}


// MARK: - Actions

extension EditorTextView {

    /// Selects the next occurrence of the current word or selection (⌘D).
    ///
    /// - On an empty caret: expands to the word under the caret and starts a new session.
    /// - On a non-empty selection (or continuing a session): uses the existing term literally.
    /// - Wraps to the top of the document when the end is reached.
    /// - Beeps when every occurrence is already selected.
    @IBAction func selectNextOccurrence(_ sender: Any?) {

        let string = self.string as NSString
        guard string.length > 0 else { return NSSound.beep() }

        let currentRanges = self.selectedRanges.map(\.rangeValue)

        // ── Determine search term ──────────────────────────────────────────────
        let session: OccurrenceSession

        if let existing = self.occurrenceSession {
            // Continuing an in-progress session — term is already fixed.
            session = existing

        } else if self.selectedRange.isEmpty {
            // Empty caret: expand to word.
            let wordRange = self.wordRange(at: self.selectedRange.location)
            guard !wordRange.isEmpty else { return NSSound.beep() }

            let term = string.substring(with: wordRange)
            guard !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return NSSound.beep() }

            session = OccurrenceSession(term: term, isWholeWord: true)

            // Select the word under the caret (seed), replacing the empty caret.
            self.isSelectingOccurrence = true
            defer { self.isSelectingOccurrence = false }

            self.occurrenceSession = session
            self.selectedRanges = [NSValue(range: wordRange)]
            self.scrollRangeToVisible(wordRange)
            return

        } else {
            // Non-empty selection: use it literally, no whole-word constraint.
            let term = string.substring(with: self.selectedRange)
            guard !term.isEmpty else { return NSSound.beep() }

            session = OccurrenceSession(term: term, isWholeWord: false)
            self.occurrenceSession = session
        }

        // ── Build search options ───────────────────────────────────────────────
        var options: NSString.CompareOptions = .literal
        if UserDefaults.standard[.findIgnoresCase] {
            options.insert(.caseInsensitive)
        }

        // ── Find the highest current selection upper bound ─────────────────────
        let searchStart = currentRanges.map(\.upperBound).max() ?? 0

        // ── Search forward from searchStart ────────────────────────────────────
        let forwardRange = NSRange(searchStart..<string.length)
        var nextRange = self.findNextOccurrence(of: session.term,
                                                in: string,
                                                searchRange: forwardRange,
                                                options: options,
                                                isWholeWord: session.isWholeWord,
                                                skipping: currentRanges)

        // ── Wrap: search from the top up to the lowest selection lower bound ───
        if nextRange.isNotFound {
            let wrapBound = currentRanges.map(\.lowerBound).min() ?? 0
            let wrapRange = NSRange(0..<wrapBound)
            nextRange = self.findNextOccurrence(of: session.term,
                                                in: string,
                                                searchRange: wrapRange,
                                                options: options,
                                                isWholeWord: session.isWholeWord,
                                                skipping: currentRanges)
        }

        guard !nextRange.isNotFound else {
            // All occurrences are already selected.
            NSSound.beep()
            return
        }

        // ── Add the new range ──────────────────────────────────────────────────
        self.isSelectingOccurrence = true
        defer { self.isSelectingOccurrence = false }

        self.selectedRanges.append(NSValue(range: nextRange))
        self.scrollRangeToVisible(nextRange)
        self.showFindIndicator(for: nextRange)
    }


    /// Selects all occurrences of the current word or selection at once (⌘⇧L).
    @IBAction func selectAllOccurrences(_ sender: Any?) {

        let string = self.string as NSString
        guard string.length > 0 else { return NSSound.beep() }

        // Determine term exactly as selectNextOccurrence would.
        let term: String
        let isWholeWord: Bool

        if let existing = self.occurrenceSession {
            term = existing.term
            isWholeWord = existing.isWholeWord
        } else if self.selectedRange.isEmpty {
            let wordRange = self.wordRange(at: self.selectedRange.location)
            guard !wordRange.isEmpty else { return NSSound.beep() }
            term = string.substring(with: wordRange)
            guard !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return NSSound.beep() }
            isWholeWord = true
        } else {
            term = string.substring(with: self.selectedRange)
            guard !term.isEmpty else { return NSSound.beep() }
            isWholeWord = false
        }

        var options: NSString.CompareOptions = .literal
        if UserDefaults.standard[.findIgnoresCase] {
            options.insert(.caseInsensitive)
        }

        let allRanges = self.allOccurrences(of: term,
                                            in: string,
                                            options: options,
                                            isWholeWord: isWholeWord)
        guard !allRanges.isEmpty else { return NSSound.beep() }

        self.isSelectingOccurrence = true
        defer { self.isSelectingOccurrence = false }

        self.selectedRanges = allRanges.map { NSValue(range: $0) }
        self.scrollRangeToVisible(self.selectedRange)

        // Persist the session so subsequent ⌘D can keep adding occurrences.
        self.occurrenceSession = OccurrenceSession(term: term, isWholeWord: isWholeWord)
    }


    // MARK: Validation

    /// Returns whether the given occurrence-selection action should be enabled.
    func validateOccurrenceAction(_ action: Selector) -> Bool {

        guard action == #selector(selectNextOccurrence) || action == #selector(selectAllOccurrences) else {
            return false
        }
        return self.isEditable || !self.string.isEmpty
    }


    // MARK: Session Reset

    /// Resets the occurrence session.  Called whenever the selection changes by means other than
    /// `selectNextOccurrence(_:)` / `selectAllOccurrences(_:)`.
    func resetOccurrenceSession() {

        self.occurrenceSession = nil
    }


    // MARK: Private Helpers

    /// Returns the first range of `term` inside `searchRange` that is not already in `skip`.
    ///
    /// When `isWholeWord` is `true`, candidate matches that are not at word boundaries are
    /// skipped.  The search advances one character at a time to avoid infinite loops on
    /// zero-length edge cases.
    private func findNextOccurrence(
        of term: String,
        in string: NSString,
        searchRange: NSRange,
        options: NSString.CompareOptions,
        isWholeWord: Bool,
        skipping skip: [NSRange]
    ) -> NSRange {

        guard !term.isEmpty, searchRange.length > 0 else { return .notFound }

        var remaining = searchRange

        while remaining.length > 0 {
            let candidate = string.range(of: term, options: options, range: remaining)

            guard !candidate.isNotFound else { return .notFound }

            // Verify whole-word boundary when required.
            let wordBoundaryOK: Bool
            if isWholeWord {
                wordBoundaryOK = self.isWordBoundary(at: candidate, in: string)
            } else {
                wordBoundaryOK = true
            }

            // Accept if not already selected and boundary check passes.
            if wordBoundaryOK, !skip.contains(where: { $0.intersects(candidate) }) {
                return candidate
            }

            // Advance past this candidate to continue searching.
            let nextLocation = candidate.upperBound
            if nextLocation > remaining.upperBound { break }
            remaining = NSRange(nextLocation..<remaining.upperBound)
        }

        return .notFound
    }


    /// Returns every non-overlapping occurrence of `term` in the full document string.
    private func allOccurrences(
        of term: String,
        in string: NSString,
        options: NSString.CompareOptions,
        isWholeWord: Bool
    ) -> [NSRange] {

        guard !term.isEmpty else { return [] }

        var results: [NSRange] = []
        var location = 0
        let length = string.length

        while location < length {
            let searchRange = NSRange(location..<length)
            let candidate = string.range(of: term, options: options, range: searchRange)

            guard !candidate.isNotFound else { break }

            let wordBoundaryOK = isWholeWord ? self.isWordBoundary(at: candidate, in: string) : true
            if wordBoundaryOK {
                results.append(candidate)
            }

            location = candidate.upperBound
            if location <= candidate.location { location = candidate.location + 1 }  // guard against zero-length match
        }

        return results
    }


    /// Returns `true` when `range` sits at word boundaries in `string`.
    ///
    /// A boundary is satisfied when the character immediately before the start (if any) and the
    /// character immediately after the end (if any) are non-word characters.
    private func isWordBoundary(at range: NSRange, in string: NSString) -> Bool {

        let wordChars = CharacterSet.alphanumerics.union(.init(charactersIn: "_"))

        if range.location > 0 {
            let before = string.character(at: range.location - 1)
            guard let scalar = Unicode.Scalar(before) else { return false }
            if wordChars.contains(scalar) { return false }
        }

        if range.upperBound < string.length {
            let after = string.character(at: range.upperBound)
            guard let scalar = Unicode.Scalar(after) else { return false }
            if wordChars.contains(scalar) { return false }
        }

        return true
    }
}
