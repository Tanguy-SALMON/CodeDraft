import AppKit
import BufferKit
import EditKit
import HighlightKit
import ProfileKit
import RenderKit

@MainActor
final class ViewportSurface: EditingSurface {
    let kind: SurfaceKind = .viewport
    private let render: DocumentRenderView
    private let lec: LiveEditController
    private let buf: DocumentBuffer

    var onSelectionChange: ((Int, Int) -> Void)? {
        didSet { lec.onSelectionChange = onSelectionChange }
    }
    var onTextChange: (() -> Void)? {
        didSet { lec.onTextChange = onTextChange }
    }

    init(buffer: DocumentBuffer, policy: Policy, language: Language?, dark: Bool) {
        let theme: Theme = dark ? .defaultDark : .defaultLight
        let rv = DocumentRenderView(buffer: buffer, theme: theme)
        let sess = EditSession(buffer: buffer)
        let ctrl = LiveEditController(editor: sess, render: rv, buffer: buffer)
        rv.editingDelegate = ctrl
        self.render = rv
        self.lec = ctrl
        self.buf = buffer
    }

    var view: NSView { render }

    /// Exposed so AppShell can wire scroll notifications to the surfaces seam.
    var scrollView: NSScrollView { render.scrollView }

    func setSyntax(language: Language?, dark: Bool) {
        render.applyTheme(dark ? .defaultDark : .defaultLight)
    }

    // Viewport caret is drawn by RenderKit (CaretLayer); theming it is a separate
    // core change, so the accent caret applies to the rich surface for now.
    func setCaretColor(_ color: NSColor) {}

    var selection: (line: Int, column: Int) { (1, 1) }

    /// The viewport streams a huge file straight from its own `DocumentBuffer`; it is never
    /// read whole, so it opts out of the in-memory mirror (P00) by returning `nil`.
    var liveText: String? { nil }

    func saveSnapshot() async -> SaveSource { .buffer(buf) }

    func performFind() {}
    func undo() { (render.scrollView.documentView as? DocumentView)?.undo(nil) }
    func redo() { (render.scrollView.documentView as? DocumentView)?.redo(nil) }
    func focus() { render.focusEditor() }

    func wireStatus(_ strip: StatusStripView, window: NSWindow) {
        lec.statusStrip = strip
        lec.window = window
    }
}
