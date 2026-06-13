//
//  EditorTextView+ChangeMarkers.swift
//
//  CodeDraft
//  https://coteditor.com
//
//  Created by Tanguy Salmon on 2026-06-13.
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

import AppKit
import Defaults
import LineEnding

extension NSAttributedString.Key {

    /// AI-changed line provenance (value: ``ChangeMarkerLineValue``).
    static let changeMarkerLine = NSAttributedString.Key("changeMarkerLine")
    /// Deletion anchored on a surviving line (value: ``ChangeMarkerDeletionValue``).
    static let changeMarkerDeletion = NSAttributedString.Key("changeMarkerDeletion")
}


/// The kind (and pre-edit text) recorded on a line Claude added or modified.
final class ChangeMarkerLineValue: NSObject {

    let kind: ChangeTracker.Kind
    let oldText: String?

    init(kind: ChangeTracker.Kind, oldText: String?) {
        self.kind = kind
        self.oldText = oldText
    }
}


/// Text Claude removed, anchored on the surviving line below it (or the last line, when trailing).
final class ChangeMarkerDeletionValue: NSObject {

    let removed: String
    let isTrailing: Bool

    init(removed: String, isTrailing: Bool) {
        self.removed = removed
        self.isTrailing = isTrailing
    }
}


extension EditorTextView {

    // MARK: Change-Marker Provenance

    /// The diff that drives the change markers (gutter bars, in-editor band, original peek, revert).
    ///
    /// Always sourced from **temporary attributes** — *provenance*, not a content diff. Claude's edits
    /// are baked at the end of a turn (`bakeChangeMarkers`); the user's edits are recorded line-by-line
    /// as they type (`recordManualEdit`) **only** when *"Also highlight my own edits"* is on. TextKit
    /// keeps both anchored to their exact lines across later edits, so markers never drift — unlike a
    /// recomputed content diff, which can't tell two identical blank lines apart and slides the hunk.
    func changeMarkerResult() -> ChangeTracker.Result {

        self.bakedChangeMarkerResult()
    }


    /// Marks the lines the user just edited as change markers, anchored to the exact characters touched.
    ///
    /// Driven by `NSTextStorage.didProcessEditingNotification`. No-op unless the user opted into
    /// highlighting their own edits, and skipped during Claude's reconcile (which bakes its own diff).
    /// The first touched line reads as *modified*; whole new lines below it read as *added* — and an
    /// already-*added* line stays added when edited further.
    func recordManualEdit(editedRange: NSRange, changeInLength delta: Int) {

        guard
            UserDefaults.standard[.highlightsManualEdits],
            !self.isReconcilingAIEdit,
            let layoutManager
        else { return }

        let string = self.string as NSString
        guard string.length > 0 else { return }

        let lastIndex = string.length - 1
        let lowerIndex = min(max(editedRange.location, 0), lastIndex)
        let upperIndex = (editedRange.length > 0) ? min(editedRange.upperBound - 1, lastIndex) : lowerIndex
        let firstLine = self.lineNumber(at: lowerIndex)
        let lastLine = self.lineNumber(at: upperIndex)

        for line in firstLine...lastLine {
            guard let range = ChangeTracker.characterRange(ofLine: line, in: string, includingTerminator: true),
                  range.length > 0
            else { continue }

            let existing = layoutManager.temporaryAttribute(.changeMarkerLine, atCharacterIndex: range.location,
                                                            effectiveRange: nil) as? ChangeMarkerLineValue
            let kind: ChangeTracker.Kind = (existing?.kind == .added || line != firstLine) ? .added : .modified
            layoutManager.addTemporaryAttribute(.changeMarkerLine,
                                                value: ChangeMarkerLineValue(kind: kind, oldText: nil),
                                                forCharacterRange: range)
        }

        self.invalidateChangeMarkerDisplay()
    }


    /// Records Claude's edits — the diff from `preTurn` to the now-current buffer — as temporary
    /// attributes, so only its lines are marked, independent of any later manual typing.
    ///
    /// Temporary attributes never touch the text storage, undo, or autosave, and AppKit re-anchors
    /// them across edits, so the markers follow their lines as the document keeps changing.
    func bakeChangeMarkers(preTurn: String) {

        guard let layoutManager else { return }

        let string = self.string as NSString
        let full = NSRange(location: 0, length: string.length)
        layoutManager.removeTemporaryAttribute(.changeMarkerLine, forCharacterRange: full)
        layoutManager.removeTemporaryAttribute(.changeMarkerDeletion, forCharacterRange: full)

        // diff on a throwaway tracker so the live one's (last-save) baseline is left untouched
        let tracker = ChangeTracker()
        tracker.setBaseline(preTurn)
        let result = tracker.result(current: self.string, lineEnding: self.lineEnding.string)

        // attribute each changed line *including* its terminator, so even a blank added line (whose
        // content range is empty) carries a marker, and adjacent changed lines stay separate runs.
        for (line, change) in result.lineKinds {
            guard let range = ChangeTracker.characterRange(ofLine: line, in: string, includingTerminator: true) else { continue }
            layoutManager.addTemporaryAttribute(.changeMarkerLine,
                                                value: ChangeMarkerLineValue(kind: change.kind, oldText: change.oldText),
                                                forCharacterRange: range)
        }
        for (line, removed) in result.deletions {
            guard let range = ChangeTracker.characterRange(ofLine: line, in: string, includingTerminator: true) else { continue }
            layoutManager.addTemporaryAttribute(.changeMarkerDeletion,
                                                value: ChangeMarkerDeletionValue(removed: removed, isTrailing: false),
                                                forCharacterRange: range)
        }
        if let trailing = result.trailingDeletion {
            let lastLine = self.lineNumber(at: string.length)
            if let range = ChangeTracker.characterRange(ofLine: lastLine, in: string, includingTerminator: true) {
                layoutManager.addTemporaryAttribute(.changeMarkerDeletion,
                                                    value: ChangeMarkerDeletionValue(removed: trailing, isTrailing: true),
                                                    forCharacterRange: range)
            }
        }

        self.invalidateChangeMarkerDisplay()
    }


    /// Drops all baked AI change markers (on save / load / revert, and when re-baselining).
    func clearChangeMarkers() {

        guard let layoutManager, let textStorage else { return }

        let full = NSRange(location: 0, length: textStorage.length)
        layoutManager.removeTemporaryAttribute(.changeMarkerLine, forCharacterRange: full)
        layoutManager.removeTemporaryAttribute(.changeMarkerDeletion, forCharacterRange: full)

        self.invalidateChangeMarkerDisplay()
    }


    // MARK: Private Methods

    /// Rebuilds a `ChangeTracker.Result` from the baked temporary attributes.
    private func bakedChangeMarkerResult() -> ChangeTracker.Result {

        guard let layoutManager, let textStorage, textStorage.length > 0 else { return ChangeTracker.Result() }

        let limit = NSRange(location: 0, length: textStorage.length)
        var result = ChangeTracker.Result()

        var index = 0
        while index < limit.length {
            var effective = NSRange()
            let value = layoutManager.temporaryAttribute(.changeMarkerLine, atCharacterIndex: index,
                                                         longestEffectiveRange: &effective, in: limit)
            if let value = value as? ChangeMarkerLineValue {
                let line = self.lineNumber(at: effective.location)
                result.lineKinds[line] = ChangeTracker.LineChange(kind: value.kind, oldText: value.oldText)
            }
            index = max(effective.upperBound, index + 1)
        }

        index = 0
        while index < limit.length {
            var effective = NSRange()
            let value = layoutManager.temporaryAttribute(.changeMarkerDeletion, atCharacterIndex: index,
                                                         longestEffectiveRange: &effective, in: limit)
            if let value = value as? ChangeMarkerDeletionValue {
                if value.isTrailing {
                    result.trailingDeletion = value.removed
                } else {
                    result.deletions[self.lineNumber(at: effective.location)] = value.removed
                }
            }
            index = max(effective.upperBound, index + 1)
        }

        return result
    }


    /// Repaints both the in-editor highlights and the gutter markers.
    private func invalidateChangeMarkerDisplay() {

        self.needsUpdateLineHighlight = true
        self.setNeedsDisplay(self.visibleRect, avoidAdditionalLayout: true)
        (self.enclosingScrollView?.verticalRulerView)?.needsDisplay = true
    }
}
