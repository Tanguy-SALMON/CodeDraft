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

    /// Set only for image documents: the untouched original file bytes (FileKit's
    /// `OpenResult.originalData`). When present, `saveSnapshot()` hands these straight back so
    /// ⌘S on a picture writes byte-identical bytes — never the lossy decode/LF-normalize buffer,
    /// which would corrupt the image on disk. `nil` for ordinary text/binary viewport documents.
    private let rawBytesForSave: Data?

    // The huge-file tier is intentionally NOT syntax-highlighted: lexing was laggy and adds no
    // real value on 100 MB+ dumps. Text renders in the theme's default colour on the theme
    // background (readable + instant). Only the background + token base colour come from the theme.
    private var theme: Theme

    var onSelectionChange: ((Int, Int) -> Void)? {
        didSet { lec.onSelectionChange = onSelectionChange }
    }
    var onTextChange: (() -> Void)? {
        didSet { lec.onTextChange = onTextChange }
    }

    init(buffer: DocumentBuffer, policy: Policy, language: Language?, theme: Theme,
         rawBytesForSave: Data? = nil) {
        let rv = DocumentRenderView(buffer: buffer, theme: theme)
        let sess = EditSession(buffer: buffer)
        let ctrl = LiveEditController(editor: sess, render: rv, buffer: buffer)
        rv.editingDelegate = ctrl
        self.render = rv
        self.lec = ctrl
        self.buf = buffer
        self.theme = theme
        self.rawBytesForSave = rawBytesForSave

        // Adopt the user's stored editor font size + comfortable line spacing.
        render.setPresentation(font: EditorFontStore.current(), lineSpacing: ViewportMetrics.lineSpacing)
        // ⌘-scroll zooms the font live (persisted + broadcast so every tier/window follows).
        render.onCommandScroll = { [weak self] deltaY in self?.zoomFont(by: deltaY) }
        // Grow the scrollbar as the huge file indexes in the background (line count refines).
        indexObserver = Task { @MainActor [weak self, buffer] in
            for await _ in await buffer.progress() {
                self?.render.refreshLineCount()
            }
        }
    }

    private var indexObserver: Task<Void, Never>?

    var view: NSView { render }

    /// Exposed so AppShell can wire scroll notifications to the surfaces seam.
    var scrollView: NSScrollView { render.scrollView }

    // MARK: - Font

    /// Apply an editor font (family + size) with the comfortable viewport line spacing.
    /// Called at build, from ⌘±/reset (via `applyEditorFontToAll`), and on ⌘-scroll.
    func applyFont(_ font: NSFont) {
        render.setPresentation(font: font, lineSpacing: ViewportMetrics.lineSpacing)
    }

    private var zoomAccum: CGFloat = 0

    private func zoomFont(by deltaY: CGFloat) {
        guard deltaY != 0 else { return }
        zoomAccum += deltaY
        guard abs(zoomAccum) >= 4 else { return }
        let step: CGFloat = zoomAccum > 0 ? 1 : -1
        zoomAccum = 0
        let current = EditorFontStore.currentSize()
        let newSize = min(48, max(7, current + step))
        guard newSize != current else { return }
        EditorFontStore.setSize(newSize)
        // Broadcast so the rich tier + all windows retint to the same size.
        NotificationCenter.default.post(name: .editorFontChanged, object: nil)
    }

    func setSyntax(language: Language?, theme: Theme) {
        applyTheme(theme)
    }

    /// Adopt the full active theme (background + default text colour) so the huge-file tier
    /// matches the window and the small-file editor. Called at build and on every theme switch.
    func applyTheme(_ theme: Theme) {
        self.theme = theme
        render.applyTheme(theme)
    }

    // Viewport caret is drawn by RenderKit (CaretLayer); theming it is a separate
    // core change, so the accent caret applies to the rich surface for now.
    func setCaretColor(_ color: NSColor) {}

    var selection: (line: Int, column: Int) { (1, 1) }

    /// The viewport streams a huge file straight from its own `DocumentBuffer`; it is never
    /// read whole, so it opts out of the in-memory mirror (P00) by returning `nil`.
    var liveText: String? { nil }

    func saveSnapshot() async -> SaveSource {
        // Image documents: byte-exact passthrough of the untouched original bytes — never write
        // the lossy decode/LF-normalize buffer, which would corrupt the picture on disk.
        if let raw = rawBytesForSave { return .rawBytes(raw) }
        return .buffer(buf)
    }

    func undo() { (render.scrollView.documentView as? DocumentView)?.undo(nil) }
    func redo() { (render.scrollView.documentView as? DocumentView)?.redo(nil) }
    func focus() { render.focusEditor() }

    func wireStatus(_ strip: StatusStripView, window: NSWindow) {
        lec.statusStrip = strip
        lec.window = window
    }
}
