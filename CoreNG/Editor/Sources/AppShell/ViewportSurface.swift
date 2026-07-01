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

    // Syntax coloring for the huge-file tier. The whole file is never lexed — only the
    // bytes currently on screen are, on the `onVisibleRangeChanged` seam RenderKit exposes
    // for exactly this. Cheap: a viewport is a few hundred lines / tens of KB at most.
    private var language: Language?
    private var theme: Theme
    private var highlightTask: Task<Void, Never>?
    private var lastVisibleRange: Range<Int>?
    /// Skip lexing pathologically large visible ranges (e.g. one enormous minified line).
    private static let maxHighlightBytes = 2_000_000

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
        self.language = language
        self.theme = theme
        wireVisibleHighlighting()
    }

    var view: NSView { render }

    /// Exposed so AppShell can wire scroll notifications to the surfaces seam.
    var scrollView: NSScrollView { render.scrollView }

    func setSyntax(language: Language?, dark: Bool) {
        self.language = language
        self.theme = dark ? .defaultDark : .defaultLight
        render.applyTheme(self.theme)                 // recolor existing visible spans instantly
        if let range = lastVisibleRange {             // re-lex the visible region under the new language
            scheduleHighlight(range)
        }
    }

    // MARK: - Visible-region syntax highlighting

    /// Recolor only the on-screen bytes whenever the laid-out visible range changes.
    private func wireVisibleHighlighting() {
        guard let dv = render.scrollView.documentView as? DocumentView else { return }
        dv.onVisibleRangeChanged = { [weak self] range in
            self?.lastVisibleRange = range
            self?.scheduleHighlight(range)
        }
    }

    /// Lex `docByteRange` (document byte coordinates) off-main and apply the resulting spans.
    /// A short debounce coalesces bursts of scroll callbacks into a single lex.
    private func scheduleHighlight(_ docByteRange: Range<Int>) {
        guard let language, !docByteRange.isEmpty,
              docByteRange.count <= Self.maxHighlightBytes,
              let dv = render.scrollView.documentView as? DocumentView else { return }

        highlightTask?.cancel()
        let buffer = buf
        let lang = language
        let lo = docByteRange.lowerBound

        highlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled, let self else { return }
            guard let text = try? await buffer.readString(byteRange: docByteRange) else { return }
            guard !Task.isCancelled else { return }

            // Tokenise the visible slice on a background task, then shift spans from the
            // slice's local (0-based) coordinates back into document coordinates.
            let spans: [HighlightSpan] = await Task.detached(priority: .userInitiated) {
                let bytes = Array(text.utf8)
                return makeHighlighter(for: lang).tokenize(bytes).map {
                    HighlightSpan(range: ($0.range.lowerBound + lo)..<($0.range.upperBound + lo),
                                  token: $0.token)
                }
            }.value

            guard !Task.isCancelled else { return }
            dv.apply(spans: spans, theme: self.theme)
        }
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
