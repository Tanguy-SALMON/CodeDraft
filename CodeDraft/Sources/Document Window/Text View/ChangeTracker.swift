//
//  ChangeTracker.swift
//
//  CodeDraft
//  https://coteditor.com
//
//  Created by Tanguy Salmon on 2026-06-12.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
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

import Foundation

/// Computes git-style, per-line change markers between a saved *baseline* snapshot and the live
/// editor buffer. Drives the line-number gutter (added / modified / deleted) and the click-to-revert
/// popover. No git required — the baseline is simply the document's last-saved content, so this
/// works on untitled drafts too (once first saved).
///
/// The tracker is lazy and cached: it recomputes only when the baseline changes (save / load /
/// pre-AI-turn) or when the buffer is mutated (`invalidate()` is called from the gutter's edit
/// observer, which is posted for every text-storage edit — typed, pasted, or programmatic).
@MainActor final class ChangeTracker {

    enum Kind: Equatable {

        case added      // a line present now but not in the baseline
        case modified   // a line whose text differs from the baseline
    }


    /// A change anchored to a 1-based current-buffer line.
    struct LineChange: Equatable {

        var kind: Kind
        var oldText: String?   // for `.modified`, the saved line text; `nil` for `.added`
    }


    /// The fully-resolved diff for one (baseline, buffer) pair.
    struct Result: Equatable {

        /// 1-based current line → added / modified marker.
        var lineKinds: [Int: LineChange] = [:]
        /// 1-based current line → text removed *immediately above* it (a deletion wedge).
        var deletions: [Int: String] = [:]
        /// Text removed *after* the last current line (a deletion at the very end of the document).
        var trailingDeletion: String?

        var isEmpty: Bool {
            self.lineKinds.isEmpty && self.deletions.isEmpty && self.trailingDeletion == nil
        }
    }


    // MARK: Private Properties

    private(set) var baseline = ""
    private var hasBaseline = false
    private var cache: Result?


    // MARK: Public Methods

    /// Sets the content the live buffer is diffed against and clears the cache.
    func setBaseline(_ string: String) {

        self.baseline = string
        self.hasBaseline = true
        self.cache = nil
    }


    /// Invalidates the cached diff so the next query recomputes against the current buffer.
    func invalidate() {

        self.cache = nil
    }


    /// The resolved diff for the given buffer (computed lazily, then cached).
    func result(current: String, lineEnding: String) -> Result {

        if let cache { return cache }

        let result = self.hasBaseline
            ? Self.compute(baseline: self.baseline, current: current, lineEnding: lineEnding)
            : Result()
        self.cache = result

        return result
    }


    // MARK: Private Methods

    /// Diffs the baseline against the current buffer line-by-line and classifies each hunk.
    ///
    /// A `.remove` paired with an `.insert` at the same position becomes a **modified** line; a lone
    /// `.insert` is **added**; a lone `.remove` is a **deletion** anchored at the surviving line that
    /// follows it (or `trailingDeletion` when it falls past the end).
    private static func compute(baseline: String, current: String, lineEnding: String) -> Result {

        guard baseline != current else { return Result() }

        // Split on the document's actual line ending so line counts never drift (CRLF safe).
        let separator = lineEnding.isEmpty ? "\n" : lineEnding
        let baseLines = baseline.components(separatedBy: separator)
        let currentLines = current.components(separatedBy: separator)

        let difference = currentLines.difference(from: baseLines)
        guard !difference.isEmpty else { return Result() }

        var removalsByBaseOffset: [Int: String] = [:]
        var insertedCurrentOffsets: Set<Int> = []
        for change in difference {
            switch change {
                case .remove(let offset, let element, _): removalsByBaseOffset[offset] = element
                case .insert(let offset, _, _): insertedCurrentOffsets.insert(offset)
            }
        }

        var result = Result()
        var baseIndex = 0
        var currentIndex = 0
        let baseCount = baseLines.count
        let currentCount = currentLines.count

        while baseIndex < baseCount || currentIndex < currentCount {
            let removed = (baseIndex < baseCount) ? removalsByBaseOffset[baseIndex] : nil
            let inserted = (currentIndex < currentCount) ? insertedCurrentOffsets.contains(currentIndex) : false

            if let removed, inserted {
                // A coincident removal + insertion is a real *modification* only when the two lines
                // are actually related. The minimal `CollectionDifference` often pairs an unrelated
                // deleted line with a freshly-added one purely because they land at the same running
                // index (e.g. a trailing baseline line consumed by an appended block). Labeling those
                // "modified" mislabels an added line, hides the genuine deletion, and makes Show
                // Original reveal nonsense — so split them into a clean deletion + addition instead.
                if Self.linesAreRelated(removed, currentLines[currentIndex]) {
                    result.lineKinds[currentIndex + 1] = LineChange(kind: .modified, oldText: removed)
                } else {
                    let key = currentIndex + 1
                    result.deletions[key] = result.deletions[key].map { $0 + separator + removed } ?? removed
                    result.lineKinds[key] = LineChange(kind: .added, oldText: nil)
                }
                baseIndex += 1
                currentIndex += 1

            } else if let removed {
                // a pure deletion: anchor it above the surviving current line, or trail it past the end
                if currentIndex < currentCount {
                    let key = currentIndex + 1
                    result.deletions[key] = result.deletions[key].map { $0 + separator + removed } ?? removed
                } else {
                    result.trailingDeletion = result.trailingDeletion.map { $0 + separator + removed } ?? removed
                }
                baseIndex += 1

            } else if inserted {
                result.lineKinds[currentIndex + 1] = LineChange(kind: .added, oldText: nil)
                currentIndex += 1

            } else {
                // an unchanged line
                baseIndex += 1
                currentIndex += 1
            }
        }

        return result
    }


    /// Whether a removed baseline line and an inserted current line are similar enough to read as a
    /// single *modification* (rather than an unrelated deletion + addition the minimal diff merely
    /// paired by index). Uses a cheap shared prefix/suffix ratio: genuine edits — which keep their
    /// indentation, keywords, or surrounding tokens (`x = 1` → `x = 2`) — stay "modified", while
    /// wholly different lines split into a clean delete + add.
    private static func linesAreRelated(_ removed: String, _ inserted: String) -> Bool {

        if removed == inserted { return true }
        if removed.isEmpty || inserted.isEmpty { return removed.isEmpty && inserted.isEmpty }

        let a = Array(removed)
        let b = Array(inserted)
        let minLen = min(a.count, b.count)

        var prefix = 0
        while prefix < minLen, a[prefix] == b[prefix] { prefix += 1 }

        var suffix = 0
        while suffix < minLen - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        return Double(prefix + suffix) / Double(max(a.count, b.count)) >= 0.5
    }


    // MARK: Line Geometry

    /// The character range of the 1-based `line` in `string`, optionally including its trailing line
    /// break. Returns a zero-length range at the end of the string for the line just past the content
    /// (used to anchor a re-inserted trailing deletion).
    ///
    /// Uses `NSString` line boundaries so it matches the gutter's own line numbering exactly.
    static func characterRange(ofLine line: Int, in string: NSString, includingTerminator: Bool) -> NSRange? {

        guard line >= 1 else { return nil }

        let length = string.length
        var index = 0
        var current = 1

        while true {
            let lineRange = string.lineRange(for: NSRange(location: index, length: 0))

            if current == line {
                guard includingTerminator else {
                    var contentsEnd = 0
                    string.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: lineRange)
                    return NSRange(location: lineRange.location, length: contentsEnd - lineRange.location)
                }
                return lineRange
            }

            // advance to the next line; stop at the end of the string
            guard lineRange.upperBound > index, lineRange.upperBound < length else { break }
            index = lineRange.upperBound
            current += 1
        }

        // the line sits just past the final break (an empty virtual last line)
        return (line == current + 1 || (length == 0 && line == 1)) ? NSRange(location: length, length: 0) : nil
    }


    /// The range to delete to remove the 1-based `line` entirely, including exactly one adjacent line
    /// break. For the last line (which has no trailing break) the *preceding* break is consumed so no
    /// dangling empty line is left behind.
    static func rangeToDeleteLine(_ line: Int, in string: NSString) -> NSRange? {

        guard let full = self.characterRange(ofLine: line, in: string, includingTerminator: true) else { return nil }

        if full.upperBound == string.length, line > 1,
           let previous = self.characterRange(ofLine: line - 1, in: string, includingTerminator: true)
        {
            var previousContentsEnd = 0
            string.getLineStart(nil, end: nil, contentsEnd: &previousContentsEnd, for: previous)
            return NSRange(location: previousContentsEnd, length: string.length - previousContentsEnd)
        }

        return full
    }
}
