import AppKit
import HighlightKit
import SwiftUI

/// A read-only, syntax-highlighted preview of the selected draft, rendered with the same
/// `HighlightKit` lexers and active theme the editor uses — so the preview reads identically
/// to opening the file.
///
/// A single `Coordinator` owns one `NSTextView` + `NSTextStorage` that are reused as the
/// selection changes; nothing is recreated per arrow-press. The highlighter is only re-run
/// when the content, language, or theme actually changes, and the newest matched term is
/// briefly flashed so the hit stands out in a long file.
struct DraftPreviewView: NSViewRepresentable {

    let content: String
    let language: Language?
    let theme: Theme
    /// The term to flash when a new draft loads (usually the winning match token, else the query).
    let matchTerm: String?

    /// Above this byte count the preview skips tokenising to keep arrow-spamming instant.
    private static let highlightByteLimit = 512 * 1024

    // MARK: NSViewRepresentable

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay

        let textView = context.coordinator.textView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindPanel = false
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isIncrementalSearchingEnabled = false
        textView.textContainerInset = NSSize(width: 14, height: 12)

        // Wrap at the view width (no horizontal scroll): the container width must track the
        // text view (0), and the height is unbounded so it scrolls vertically.
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.size = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(content: content, language: language,
                                   theme: theme, matchTerm: matchTerm,
                                   byteLimit: Self.highlightByteLimit)
    }

    // MARK: - Coordinator

    @MainActor final class Coordinator: NSObject {

        let textView: NSTextView

        private var currentContent: String?
        private var currentLanguageID: LanguageID??
        private var currentTheme: Theme?
        private var flashTask: Task<Void, Never>?

        override init() {
            self.textView = NSTextView(frame: .zero)
            super.init()
        }

        func update(content: String, language: Language?, theme: Theme,
                    matchTerm: String?, byteLimit: Int) {

            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            textView.font = font

            let contentChanged = currentContent != content
            let languageChanged = currentLanguageID != .some(language?.id)
            let themeChanged = currentTheme != theme

            if contentChanged {
                let base = Self.nsColor(theme.color(for: .other))
                textView.textStorage?.setAttributedString(NSAttributedString(
                    string: content, attributes: [.font: font, .foregroundColor: base]))
                currentContent = content
                textView.scrollToBeginningOfDocument(nil)
            }

            if contentChanged || languageChanged || themeChanged {
                applyHighlight(content: content, language: language, theme: theme, byteLimit: byteLimit)
                currentLanguageID = .some(language?.id)
                currentTheme = theme
            }

            // Flash the fresh match only when the previewed draft actually changed.
            if contentChanged {
                flash(term: matchTerm, theme: theme)
            }
        }

        // MARK: Highlighting

        private func applyHighlight(content: String, language: Language?, theme: Theme, byteLimit: Int) {
            guard let storage = textView.textStorage else { return }
            let fullRange = NSRange(location: 0, length: storage.length)

            // Reset to the theme's default text colour first (covers gaps between spans).
            storage.beginEditing()
            storage.addAttribute(.foregroundColor,
                                 value: Self.nsColor(theme.color(for: .other)), range: fullRange)

            defer { storage.endEditing() }

            guard let language else { return }               // Plain Text — base colour only.
            let bytes = Array(content.utf8)
            guard bytes.count <= byteLimit else { return }    // Too big — skip for responsiveness.

            let spans = makeHighlighter(for: language).tokenize(bytes)
            for span in spans {
                let tc = theme.color(for: span.token)
                let color = Self.nsColor(tc)
                guard let ns = Self.utf8RangeToUTF16(span.range, in: content, storageLen: storage.length)
                else { continue }
                storage.addAttribute(.foregroundColor, value: color, range: ns)
            }
        }

        // MARK: Match flash

        private func flash(term: String?, theme: Theme) {
            flashTask?.cancel()
            guard let term, !term.isEmpty, let storage = textView.textStorage else { return }
            let str = textView.string
            guard let range = str.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
            else { return }
            let ns = NSRange(range, in: str)
            guard ns.upperBound <= storage.length else { return }

            let accent = Self.nsColor(theme.accent ?? theme.color(for: .keyword))
                .withAlphaComponent(0.30)
            storage.addAttribute(.backgroundColor, value: accent, range: ns)
            textView.scrollRangeToVisible(ns)

            flashTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1100))
                guard !Task.isCancelled, let self else { return }
                // Only clear if the content hasn't been replaced since (range still valid).
                if let storage = self.textView.textStorage, ns.upperBound <= storage.length {
                    storage.removeAttribute(.backgroundColor, range: ns)
                }
            }
        }

        // MARK: Helpers

        private static func nsColor(_ tc: ThemeColor) -> NSColor {
            NSColor(calibratedRed: tc.r, green: tc.g, blue: tc.b, alpha: tc.a)
        }

        /// Maps a UTF-8 byte range (HighlightKit's coordinate space) to a UTF-16 `NSRange`.
        private static func utf8RangeToUTF16(_ byteRange: Range<Int>, in str: String,
                                             storageLen: Int) -> NSRange? {
            let utf8 = str.utf8
            let count = utf8.count
            guard byteRange.lowerBound <= count, byteRange.upperBound <= count else { return nil }

            let startIdx = utf8.index(utf8.startIndex, offsetBy: byteRange.lowerBound)
            let endIdx = utf8.index(utf8.startIndex, offsetBy: byteRange.upperBound)
            guard let startChar = startIdx.samePosition(in: str),
                  let endChar = endIdx.samePosition(in: str) else { return nil }

            let utf16 = str.utf16
            let startU16 = startChar.samePosition(in: utf16)
                .map { utf16.distance(from: utf16.startIndex, to: $0) } ?? 0
            let endU16 = endChar.samePosition(in: utf16)
                .map { utf16.distance(from: utf16.startIndex, to: $0) } ?? startU16

            let ns = NSRange(location: startU16, length: endU16 - startU16)
            guard ns.location >= 0, ns.upperBound <= storageLen else { return nil }
            return ns
        }
    }
}
