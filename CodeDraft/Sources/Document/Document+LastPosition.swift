//
//  Document+LastPosition.swift
//  CodeDraft
//
//  Reopen at the line you left (PRP 35): persist the last caret/selection and scroll
//  offset per file as an extended file attribute, and restore them on open.
//
//  The position xattr is written directly to the file on disk — independent of the
//  NSDocument save machinery — so a navigate-then-close (no edit) still persists.
//

import AppKit
import OSLog
import Defaults
import DocumentFile
import URLUtils

extension Document {

    /// The on-disk position payload, stored as JSON in the `com.codedraft.LastPosition` xattr.
    ///
    /// `location`/`length` are UTF-16 offsets (matching `NSRange`); `scrollFraction` is the scroll
    /// position as a fraction (0…1) of the scrollable height, so it stays sensible across small
    /// edits; `modDate` guards the restore — it must match the file's current modification date.
    struct LastPosition: Codable, Equatable, Sendable {

        var location: Int
        var length: Int
        var scrollFraction: Double
        var modDate: Double
    }


    // MARK: Write

    /// Captures the focused text view's current caret/selection + scroll offset and writes it to
    /// the file's `com.codedraft.LastPosition` xattr.
    ///
    /// No-ops unless the feature is enabled, the document has a real on-disk `fileURL` (untitled
    /// scratch and drafts are skipped — they restore via the draft archive), and the position
    /// actually changed since the last write this session (to avoid churning the xattr on every
    /// autosave). Best-effort: any failure is logged and swallowed.
    func persistLastPositionIfNeeded() {

        guard UserDefaults.standard[.restoreLastPosition] else { return }

        // Only real, on-disk files — skip untitled scratch and drafts (no stable URL).
        guard let fileURL = self.fileURL,
              !DraftManager.shared.isDraftURL(fileURL)
        else { return }

        // Fall back to the first text view: at app-quit time no split is "focused", so
        // `textView` (the focused split) can be nil even though the views are still alive.
        guard let textView = self.textView ?? self.textViews.first,
              let scrollView = textView.enclosingScrollView
        else { return }

        let selectedRange = textView.selectedRange()

        // Compute the scroll position as a fraction of the scrollable height. A document shorter
        // than the viewport (no scrollable range) pins to 0.
        let clipView = scrollView.contentView
        let documentHeight = scrollView.documentView?.frame.height ?? clipView.bounds.height
        let scrollableHeight = max(0, documentHeight - clipView.bounds.height)
        let scrollFraction = scrollableHeight > 0
            ? min(1, max(0, clipView.bounds.origin.y / scrollableHeight))
            : 0

        // Use the document's known modification date so the restore guard compares like-for-like
        // with what `read(from:)` recorded; fall back to the live file date if unknown.
        let modDate = (self.fileModificationDate ?? (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate))?
            .timeIntervalSince1970 ?? 0

        let position = LastPosition(location: selectedRange.location,
                                    length: selectedRange.length,
                                    scrollFraction: scrollFraction,
                                    modDate: modDate)

        // Skip a no-op rewrite: the same selection + (near-identical) scroll as the last write.
        if let last = self.lastWrittenPosition,
           last.location == position.location,
           last.length == position.length,
           abs(last.scrollFraction - position.scrollFraction) < 0.0001
        { return }

        guard let data = try? JSONEncoder().encode(position) else { return }

        do {
            try fileURL.setExtendedAttribute(data: data, for: ExtendedFileAttributeName.lastPosition)
            self.lastWrittenPosition = position
        } catch {
            Logger.app.debug("Failed to write last-position xattr: \(error, privacy: .public)")
        }
    }


    // MARK: Restore

    /// Restores the caret/selection + scroll offset previously written by
    /// ``persistLastPositionIfNeeded()``, if the file is unchanged since that write.
    ///
    /// Call after the text is in the view and laid out (e.g. from `applyContentToWindow()`).
    /// Falls back silently to today's top-of-file behavior on any missing/stale/invalid state,
    /// and never sets an out-of-range selection.
    func restoreLastPositionIfNeeded() {

        guard UserDefaults.standard[.restoreLastPosition] else { return }

        guard let fileURL = self.fileURL,
              !DraftManager.shared.isDraftURL(fileURL)
        else { return }

        guard let data = try? fileURL.extendedAttribute(for: ExtendedFileAttributeName.lastPosition),
              let position = try? JSONDecoder().decode(LastPosition.self, from: data)
        else { return }

        // Only restore if the file is unchanged since we wrote the position. Tolerate sub-second
        // float drift in the modification date.
        let currentModDate = (self.fileModificationDate ?? (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate))?
            .timeIntervalSince1970
        guard let currentModDate, abs(currentModDate - position.modDate) < 1 else { return }

        guard let textView = self.textView else { return }

        // Clamp the selection to the current string length; never set an out-of-range range.
        let stringLength = (textView.string as NSString).length
        let location = min(max(0, position.location), stringLength)
        let length = min(max(0, position.length), stringLength - location)
        let range = NSRange(location: location, length: length)

        textView.selectedRanges = [NSValue(range: range)]
        // Keep the document's mirrored selection (and any split sync) in step.
        self.updateSelectedRanges([range])

        // Remember what we just restored so the close-time write doesn't immediately rewrite it.
        self.lastWrittenPosition = position

        // Restore the scroll on the next runloop hop, after forcing layout, so the document view
        // height is final (it may be 0 / not laid out immediately after load).
        let scrollFraction = position.scrollFraction
        Task { @MainActor [weak textView] in
            guard let textView else { return }
            if let layoutManager = textView.layoutManager, let textContainer = textView.textContainer {
                layoutManager.ensureLayout(for: textContainer)
            }

            guard let scrollView = textView.enclosingScrollView,
                  let documentView = scrollView.documentView
            else { return }

            let clipView = scrollView.contentView
            let scrollableHeight = max(0, documentView.frame.height - clipView.bounds.height)

            if scrollableHeight > 0 {
                // Restore the saved scroll fraction. This is authoritative — it preserves a
                // deliberate scroll-away-from-caret and isn't clobbered by `scrollRangeToVisible`.
                let y = scrollFraction * scrollableHeight
                clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: y))
                scrollView.reflectScrolledClipView(clipView)
            } else {
                // No usable scrollable height yet — fall back to anchoring on the restored caret.
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }
    }
}
