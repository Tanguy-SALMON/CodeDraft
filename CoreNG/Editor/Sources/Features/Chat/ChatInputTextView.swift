#if canImport(AppKit)
import SwiftUI
import AppKit

// MARK: - ChatKeyIntent

/// The keyboard intents a chat input can raise, decoded purely from a key event's signature.
/// Extracted so the keymap is unit-testable without an `NSTextView` or a running app. (#30)
public enum ChatKeyIntent: Equatable, Sendable {
    /// Plain Return or ⌘↩ — send the message (do NOT insert a newline).
    case submit
    /// ⇧⏎ / ⌥⏎ — insert a real newline (fall through to AppKit).
    case newline
    /// ↑ at the first display line — recall the previous history entry.
    case historyPrevious
    /// ↓ at the last display line — recall the next history entry.
    case historyNext
    /// Esc — stop a streaming turn, clear the draft, or resign focus.
    case cancel
    /// No special handling — let the text view process the key normally.
    case passthrough
}

/// The pure keymap: given a Return-key signature it decides submit vs. newline. Arrow/escape
/// intents are resolved by the text view (they need caret position), but the Return rule —
/// the heart of #30's ergonomics — lives here so it can be tested in isolation.
public enum ChatKeymap {

    /// Return keycodes: 36 = Return, 76 = keypad Enter.
    public static func isReturnKey(_ keyCode: UInt16) -> Bool { keyCode == 36 || keyCode == 76 }

    /// Maps a Return-key press (with its modifier flags) to an intent.
    /// - `flags`: the device-independent modifier flags at the moment of the key press.
    public static func returnIntent(flags: NSEvent.ModifierFlags) -> ChatKeyIntent {
        let m = flags.intersection(.deviceIndependentFlagsMask)
        if m.isEmpty || m == .command { return .submit }       // ⏎ or ⌘↩ → send
        if m.contains(.shift) || m.contains(.option) { return .newline }  // ⇧⏎ / ⌥⏎ → newline
        return .passthrough
    }
}


// MARK: - ChatInputTextView

/// A SwiftUI-compatible multi-line text input that wraps an `NSTextView` so the parent can
/// intercept caret-position-aware keyboard events — something a plain SwiftUI `TextField` cannot.
///
/// **Keyboard contract:** Return submits; Shift/Option+Return inserts a real newline; ↑/↓ at the
/// first/last line raise history-recall callbacks; Escape raises a cancel callback. Auto-grows
/// between `minHeight` and `maxHeight`, writing the measured height back through `height`.
struct ChatInputTextView: NSViewRepresentable {

    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var isFocused: Bool

    var placeholder: String = ""
    var font: NSFont
    var textColor: NSColor
    var minHeight: CGFloat
    var maxHeight: CGFloat

    /// Plain Return or ⌘↩ — the caller should consume `text` and clear the binding.
    var onSubmit: () -> Void
    /// ↑ at the first display line. Return `true` to consume (recall previous prompt).
    var onArrowUpAtTop: () -> Bool
    /// ↓ at the last display line. Return `true` to consume (recall next prompt).
    var onArrowDownAtBottom: () -> Bool
    /// Escape. Return `true` to consume (stop/clear).
    var onEscape: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ChatNSTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator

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
        textView.setAccessibilityRole(.textArea)

        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ChatNSTextView else { return }
        context.coordinator.parent = self

        if textView.string != text {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            textView.needsDisplay = true
        }
        if textView.font != font { textView.font = font }
        if textView.textColor != textColor {
            textView.textColor = textColor
            textView.insertionPointColor = textColor
        }

        context.coordinator.updateHeight(for: textView)

        let needsScroller = context.coordinator.lastMeasuredHeight >= maxHeight
        if scrollView.hasVerticalScroller != needsScroller {
            scrollView.hasVerticalScroller = needsScroller
        }
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {

        var parent: ChatInputTextView
        var lastMeasuredHeight: CGFloat = 0

        init(parent: ChatInputTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let newText = textView.string
            if parent.text != newText { parent.text = newText }
            updateHeight(for: textView)
        }

        func updateHeight(for textView: NSTextView) {
            guard
                let layoutManager = textView.layoutManager,
                let textContainer = textView.textContainer
            else { return }

            layoutManager.ensureLayout(for: textContainer)
            let usedHeight = layoutManager.usedRect(for: textContainer).height
            let insets = textView.textContainerInset.height * 2
            let rawHeight = usedHeight + insets
            let clamped = max(parent.minHeight, min(parent.maxHeight, rawHeight))

            guard clamped != lastMeasuredHeight else { return }
            lastMeasuredHeight = clamped

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.parent.height != clamped { self.parent.height = clamped }
            }
        }
    }
}


// MARK: - ChatNSTextView

/// Custom NSTextView that intercepts Return / arrow-at-edge / Escape before AppKit's default
/// handling, routing through `ChatKeymap` and the coordinator's callbacks.
private final class ChatNSTextView: NSTextView {

    weak var coordinator: ChatInputTextView.Coordinator?

    // MARK: Focus reporting

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { reportFocus(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { reportFocus(false) }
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

    // MARK: Placeholder drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let coordinator else { return }
        let placeholder = coordinator.parent.placeholder
        guard !placeholder.isEmpty else { return }

        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        let origin = NSPoint(x: inset.width + padding, y: inset.height)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: coordinator.parent.font,
            .foregroundColor: coordinator.parent.textColor.withAlphaComponent(0.35),
        ]
        (placeholder as NSString).draw(at: origin, withAttributes: attrs)
    }

    // MARK: Key handling

    override func keyDown(with event: NSEvent) {
        if ChatKeymap.isReturnKey(event.keyCode) {
            switch ChatKeymap.returnIntent(flags: event.modifierFlags) {
            case .submit:
                coordinator?.parent.onSubmit()
                return
            case .newline:
                super.keyDown(with: event)  // let AppKit insert the newline
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func doCommand(by commandSelector: Selector) {
        switch commandSelector {
        case #selector(NSTextView.moveUp):
            if isCaretOnFirstLine(), coordinator?.parent.onArrowUpAtTop() == true { return }
            super.doCommand(by: commandSelector)

        case #selector(NSTextView.moveDown):
            if isCaretOnLastLine(), coordinator?.parent.onArrowDownAtBottom() == true { return }
            super.doCommand(by: commandSelector)

        case #selector(NSResponder.cancelOperation(_:)):
            if coordinator?.parent.onEscape() == true { return }
            super.doCommand(by: commandSelector)

        default:
            super.doCommand(by: commandSelector)
        }
    }

    // MARK: First/last-line detection

    private func isCaretOnFirstLine() -> Bool {
        let nsString = string as NSString
        let caretIndex = selectedRange().location
        if nsString.length == 0 || caretIndex == 0 { return true }
        let firstLineRange = nsString.lineRange(for: NSRange(location: 0, length: 0))
        if NSMaxRange(firstLineRange) >= nsString.length { return true }
        return caretIndex <= NSMaxRange(firstLineRange) - 1
    }

    private func isCaretOnLastLine() -> Bool {
        let nsString = string as NSString
        let length = nsString.length
        let caretIndex = selectedRange().location
        if length == 0 { return true }
        let lastLineRange = nsString.lineRange(for: NSRange(location: max(0, length - 1), length: 0))
        return caretIndex >= lastLineRange.location
    }
}
#endif
