import AppKit
import BufferKit
import HighlightKit
import ProfileKit

@MainActor
final class RichTextSurface: EditingSurface {
    let kind: SurfaceKind = .rich
    private let editor: CodeEditorView

    var onSelectionChange: ((Int, Int) -> Void)?
    var onTextChange: (() -> Void)?

    init(text: String, language: Language?, theme: Theme) {
        editor = CodeEditorView()
        editor.string = text
        editor.setSyntax(language: language, theme: theme)
        editor.onSelectionChanged = { [weak self] line, col, _ in
            self?.onSelectionChange?(line, col)
        }
        editor.onTextChanged = { [weak self] in self?.onTextChange?() }
    }

    var view: NSView { editor }

    func setSyntax(language: Language?, theme: Theme) { editor.setSyntax(language: language, theme: theme) }
    func setCaretColor(_ color: NSColor) { editor.setCaretColor(color) }

    var selection: (line: Int, column: Int) { (1, 1) }

    func saveSnapshot() async -> SaveSource { .string(editor.string) }

    func performFind() {
        let probe = NSMenuItem()
        probe.tag = NSTextFinder.Action.showFindInterface.rawValue
        editor.textView.performTextFinderAction(probe)
    }

    func undo() { editor.textView.undoManager?.undo() }
    func redo() { editor.textView.undoManager?.redo() }
    func focus() { editor.focusEditor() }

    var textView: NSTextView { editor.textView }
    var string: String { editor.string }

    /// The currently selected text (nil when the selection is empty) — used to seed ⌘F.
    var selectedText: String? {
        let r = editor.textView.selectedRange()
        guard r.length > 0 else { return nil }
        return (editor.textView.string as NSString).substring(with: r)
    }

    /// Exposes the underlying editor view so AppShell can wire real (not guessed) line-height
    /// metrics into the surfaces seam (`WindowSurfaces.currentLineMetrics`) for the grid overlay.
    var codeEditorView: CodeEditorView { editor }

    /// Rich tier keeps the whole document in the NSTextView — hand it to the bridge verbatim.
    var liveText: String? { editor.string }

    /// Precise per-edit byte metrics from the text storage (P00): `(startByte, removedBytes,
    /// insertedBytes)`. AppShell accumulates these into exact `TextChange`s.
    var onEdit: ((Int, Int, Int) -> Void)? {
        get { editor.onEdit }
        set { editor.onEdit = newValue }
    }

    /// Write-back (P00b): reflect a programmatic buffer edit into the NSTextView as one undo.
    func applyProgrammaticText(_ text: String) { editor.applyProgrammaticFullText(text) }

    /// Files dropped onto the editor → route to "open" (set by the window controller).
    var onOpenFileURLs: (([URL]) -> Void)? {
        get { editor.onDropFiles }
        set { editor.onDropFiles = newValue }
    }
}
