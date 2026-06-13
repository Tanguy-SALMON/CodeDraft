//
//  ChatInputTextView.swift
//
//  CotEditor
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

import SwiftUI
import AppKit


// MARK: - ChatInputTextView

/// A SwiftUI-compatible multi-line text input that wraps an `NSTextView` so the parent can
/// intercept caret-position-aware keyboard events — something a plain SwiftUI `TextField`
/// cannot expose.
///
/// **Height contract:** the representable measures its text content after every change and writes
/// a clamped value back through the `height` binding. The parent is responsible for setting
/// `.frame(height: height)` on this view; the representable itself never constrains its own frame.
///
/// **Keyboard contract:** Return submits; Shift/Option+Return inserts a real newline.
/// Arrow-at-edge and Escape callbacks let the parent integrate history navigation or panel
/// dismissal without coupling the text view to any app-level state.
struct ChatInputTextView: NSViewRepresentable {

    // MARK: Bindings & Configuration

    /// The current text content, kept in sync bidirectionally.
    @Binding var text: String

    /// The representable's clamped content height. The parent drives `.frame(height:)` with this.
    @Binding var height: CGFloat

    /// Reflects the text view's first-responder state, so SwiftUI chrome (the focus ring) can react —
    /// `@FocusState` can't observe an AppKit first responder inside an `NSViewRepresentable`.
    @Binding var isFocused: Bool

    /// Ghost text shown when `text` is empty. Does not participate in editing.
    var placeholder: String = ""

    /// Font applied to all typed text and the insertion point.
    var font: NSFont

    /// Primary text colour and insertion-point colour.
    var textColor: NSColor

    /// Minimum reported height (single-line baseline).
    var minHeight: CGFloat

    /// Maximum reported height before the scroll view activates its scroller.
    var maxHeight: CGFloat

    /// Called when the user presses plain Return or ⌘+Return. The caller should consume
    /// the current `text` value and clear the binding.
    var onSubmit: () -> Void

    /// Called when the user presses ↑ while the caret is on the first display line.
    /// Return `true` to consume the event (e.g. recall previous history entry); `false` to
    /// let the text view perform its default upward caret movement.
    var onArrowUpAtTop: () -> Bool

    /// Called when the user presses ↓ while the caret is on the last display line.
    /// Same consume semantics as `onArrowUpAtTop`.
    var onArrowDownAtBottom: () -> Bool

    /// Called when the user presses Escape. Return `true` to consume (e.g. dismiss a panel).
    var onEscape: () -> Bool


    // MARK: NSViewRepresentable

    func makeCoordinator() -> Coordinator {

        Coordinator(parent: self)
    }


    func makeNSView(context: Context) -> NSScrollView {

        // --- Text view ---
        let textView = ChatNSTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator

        // Appearance
        textView.font = font
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.drawsBackground = false
        textView.isRichText = false

        // Smart-text substitutions are unwelcome in a developer tool.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false

        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.setAccessibilityLabel(placeholder.isEmpty ? "Message input" : placeholder)

        // Vertical insets give the text a little breathing room.
        textView.textContainerInset = NSSize(width: 0, height: 2)

        // Width-tracking container so lines wrap to the scroll view's width.
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

        textView.autoresizingMask = [.width]

        // --- Scroll view ---
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false     // shown dynamically once content > maxHeight
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        // Become first responder once the window is ready.
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }

        return scrollView
    }


    func updateNSView(_ scrollView: NSScrollView, context: Context) {

        guard let textView = scrollView.documentView as? ChatNSTextView else { return }

        // Keep the coordinator's parent up-to-date so all callbacks pick up fresh closures.
        context.coordinator.parent = self

        // Sync text only when the binding diverges from what's already displayed; writing
        // unconditionally would reset the selection and trigger a spurious textDidChange.
        if textView.string != text {
            textView.string = text
            // Park the caret at the end after an external change (submit cleared it, or a recalled
            // history entry replaced it) so the next keystroke continues naturally.
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            // repaint so the placeholder reappears the instant the text is cleared externally
            textView.needsDisplay = true
        }

        // Styling may change if the parent view reconstructs with new values.
        if textView.font != font {
            textView.font = font
        }
        if textView.textColor != textColor {
            textView.textColor = textColor
            textView.insertionPointColor = textColor
        }

        // Re-measure unconditionally (it self-gates): catches min/max changes from the expand toggle,
        // which alter the clamp without touching the text.
        context.coordinator.updateHeight(for: textView)

        // Show the vertical scroller only when content height exceeds the cap.
        let needsScroller = context.coordinator.lastMeasuredHeight >= maxHeight
        if scrollView.hasVerticalScroller != needsScroller {
            scrollView.hasVerticalScroller = needsScroller
        }
    }


    // MARK: - Coordinator

    /// Bridges NSTextViewDelegate callbacks into SwiftUI bindings and routes keyboard
    /// commands back to the parent's closure API.
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {

        /// The current snapshot of the representable's configuration, refreshed on every
        /// `updateNSView` call so callbacks always capture the latest closures.
        var parent: ChatInputTextView

        /// The last height value written to the binding, used to gate redundant updates.
        var lastMeasuredHeight: CGFloat = 0


        init(parent: ChatInputTextView) {
            self.parent = parent
        }


        // MARK: NSTextViewDelegate

        func textDidChange(_ notification: Notification) {

            guard let textView = notification.object as? NSTextView else { return }

            // Sync the binding without going through updateNSView's equality guard.
            let newText = textView.string
            if parent.text != newText {
                parent.text = newText
            }

            updateHeight(for: textView)
        }


        // MARK: Height Measurement

        /// Measures the used text height, clamps it, and writes it to the `height` binding
        /// if the value changed. The dispatch hop prevents "modifying state during view update"
        /// warnings when this is triggered from inside a SwiftUI layout pass.
        func updateHeight(for textView: NSTextView) {

            guard
                let layoutManager = textView.layoutManager,
                let textContainer = textView.textContainer
            else { return }

            // Force layout so `usedRect` is current.
            layoutManager.ensureLayout(for: textContainer)

            let usedHeight = layoutManager.usedRect(for: textContainer).height
            let insets = textView.textContainerInset.height * 2
            let rawHeight = usedHeight + insets
            let clamped = max(parent.minHeight, min(parent.maxHeight, rawHeight))

            guard clamped != lastMeasuredHeight else { return }
            lastMeasuredHeight = clamped

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Guard again on the main queue in case another update already landed.
                if self.parent.height != clamped {
                    self.parent.height = clamped
                }
            }
        }
    }
}


// MARK: - ChatNSTextView

/// Custom NSTextView subclass that intercepts keyboard commands before AppKit's default
/// handling, then delegates to the coordinator for business logic.
private final class ChatNSTextView: NSTextView {

    /// Back-reference to the coordinator; set immediately after construction in `makeNSView`.
    /// Weak to avoid a retain cycle (coordinator already holds a strong parent reference).
    weak var coordinator: ChatInputTextView.Coordinator?


    // MARK: Focus Reporting

    /// Reports first-responder gain/loss back through the binding (async, to stay clear of the
    /// responder-chain mutation in progress), so the SwiftUI focus ring can animate.

    override func becomeFirstResponder() -> Bool {

        let became = super.becomeFirstResponder()
        if became { self.reportFocus(true) }
        return became
    }


    override func resignFirstResponder() -> Bool {

        let resigned = super.resignFirstResponder()
        if resigned { self.reportFocus(false) }
        return resigned
    }


    private func reportFocus(_ focused: Bool) {

        DispatchQueue.main.async { [weak self] in
            guard let coordinator = self?.coordinator else { return }
            if coordinator.parent.isFocused != focused {
                coordinator.parent.isFocused = focused
            }
        }
    }


    // MARK: Placeholder Drawing

    override func draw(_ dirtyRect: NSRect) {

        super.draw(dirtyRect)

        // Draw the placeholder only when there is no content and the view is not being edited
        // in a way that would produce a cursor-only string.
        guard string.isEmpty, let coordinator else { return }
        let placeholder = coordinator.parent.placeholder
        guard !placeholder.isEmpty else { return }

        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        let origin = NSPoint(x: inset.width + padding, y: inset.height)

        // derive the placeholder tone from the theme's text color so it reads correctly on any theme
        let attrs: [NSAttributedString.Key: Any] = [
            .font: coordinator.parent.font,
            .foregroundColor: coordinator.parent.textColor.withAlphaComponent(0.35),
        ]
        (placeholder as NSString).draw(at: origin, withAttributes: attrs)
    }


    // MARK: Key Handling

    /// Intercepts Return, arrow-at-edge, and Escape before AppKit sees them.
    /// All other keys fall through to `super.keyDown` unchanged.
    override func keyDown(with event: NSEvent) {

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturn = event.keyCode == 36 || event.keyCode == 76  // Return or keypad Enter

        if isReturn {
            if flags.isEmpty || flags == .command {
                // Plain Return or ⌘+Return → submit, do not insert a newline.
                coordinator?.parent.onSubmit()
                return
            }
            if flags == .shift || flags == .option {
                // ⇧Return / ⌥Return → real newline, let AppKit handle it.
                super.keyDown(with: event)
                return
            }
        }

        super.keyDown(with: event)
    }


    /// `doCommand(by:)` is the clean place to intercept named commands (arrow keys, escape)
    /// because AppKit routes them here for both key events and accessibility actions.
    override func doCommand(by commandSelector: Selector) {

        switch commandSelector {

            case #selector(NSTextView.moveUp):
                if isCaretOnFirstLine(), coordinator?.parent.onArrowUpAtTop() == true {
                    return  // parent consumed it; caret stays put
                }
                super.doCommand(by: commandSelector)

            case #selector(NSTextView.moveDown):
                if isCaretOnLastLine(), coordinator?.parent.onArrowDownAtBottom() == true {
                    return
                }
                super.doCommand(by: commandSelector)

            case #selector(NSResponder.cancelOperation(_:)):
                if coordinator?.parent.onEscape() == true {
                    return
                }
                super.doCommand(by: commandSelector)

            default:
                super.doCommand(by: commandSelector)
        }
    }


    // MARK: First/Last-Line Detection

    /// Returns `true` when the insertion point (or the start of a selection) lies within the
    /// first line of the text. A single-line document always satisfies this.
    private func isCaretOnFirstLine() -> Bool {

        let nsString = string as NSString
        let caretIndex = selectedRange().location

        // Empty string or caret at position 0 is trivially first-line.
        if nsString.length == 0 || caretIndex == 0 { return true }

        // The first-line range runs from 0 to the end of the first paragraph/line.
        let firstLineRange = nsString.lineRange(for: NSRange(location: 0, length: 0))

        // If the string has no newline, the whole string is one line.
        let hasSingleLine = NSMaxRange(firstLineRange) >= nsString.length
        if hasSingleLine { return true }

        // The caret is on the first line when it falls before the newline character at the
        // end of firstLineRange (NSMaxRange includes the newline itself, so subtract 1).
        return caretIndex <= NSMaxRange(firstLineRange) - 1
    }


    /// Returns `true` when the insertion point lies on or after the start of the last line.
    private func isCaretOnLastLine() -> Bool {

        let nsString = string as NSString
        let length = nsString.length
        let caretIndex = selectedRange().location

        if length == 0 { return true }

        // Find the line range anchored at the last character position.
        let lastLineRange = nsString.lineRange(for: NSRange(location: max(0, length - 1), length: 0))

        return caretIndex >= lastLineRange.location
    }
}
