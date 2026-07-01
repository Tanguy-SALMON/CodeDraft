import AppKit
import BufferKit
import HighlightKit

@MainActor
public final class DocumentRenderView: NSView {
    public let scrollView: NSScrollView
    let documentView: DocumentView
    private let gutterView: GutterView
    private var gutterWidthConstraint: NSLayoutConstraint?

    public weak var editingDelegate: DocumentViewDelegate? {
        get { documentView.editingDelegate }
        set { documentView.editingDelegate = newValue }
    }

    public var selection: SelectionModel {
        get { documentView.selection }
        set { documentView.selection = newValue }
    }

    public init(buffer: DocumentBuffer, theme: Theme = .defaultLight) {
        let metrics = ViewportMetrics()
        let dv = DocumentView(buffer: buffer, metrics: metrics, theme: theme)
        let gv = GutterView()
        gv.documentView = dv
        gv.metrics = metrics
        gv.primaryCaretLine = { dv.caretLineCol.line }

        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.drawsBackground = false

        // Install the flipped clip view BEFORE the document view — setting contentView
        // replaces the clip and would orphan an already-assigned documentView (leaving
        // scrollView.documentView == nil, so the editor isn't in the hierarchy and can't
        // become first responder / receive typing).
        let clip = FlippedClipView()
        clip.drawsBackground = false
        sv.contentView = clip
        sv.documentView = dv

        self.scrollView = sv
        self.documentView = dv
        self.gutterView = gv
        super.init(frame: .zero)

        // scrollView fills the container; gutter overlays the leading edge.
        addSubview(sv)
        addSubview(gv)

        sv.translatesAutoresizingMaskIntoConstraints = false
        gv.translatesAutoresizingMaskIntoConstraints = false

        let gwc = gv.widthAnchor.constraint(equalToConstant: gv.requiredWidth)
        self.gutterWidthConstraint = gwc

        NSLayoutConstraint.activate([
            sv.leadingAnchor.constraint(equalTo: leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: trailingAnchor),
            sv.topAnchor.constraint(equalTo: topAnchor),
            sv.bottomAnchor.constraint(equalTo: bottomAnchor),
            gv.leadingAnchor.constraint(equalTo: leadingAnchor),
            gv.topAnchor.constraint(equalTo: topAnchor),
            gv.bottomAnchor.constraint(equalTo: bottomAnchor),
            gwc,
        ])

        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clip,
            queue: .main
        ) { [weak dv, weak gv] _ in
            Task { @MainActor in
                dv?.ensureVisibleLinesLoaded()
                gv?.needsDisplay = true
            }
        }
        // Sync gutter width and document leading inset.
        syncGutterLayout()
        Task { await dv.updateFrameSize() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func syncGutterLayout() {
        let gw = gutterView.requiredWidth
        gutterWidthConstraint?.constant = gw
        documentView.leadingInset = gw + 8   // 8pt text padding after gutter rail
        gutterView.needsDisplay = true
    }

    override public func layout() {
        super.layout()
        syncGutterLayout()
    }

    public func applyHighlightSink() -> any HighlightSink { documentView }

    // Apply a new theme to the document view (re-colors without re-lexing).
    public func applyTheme(_ theme: Theme) {
        documentView.applyTheme(theme)
    }

    /// Live font-size / line-spacing change for the huge-file tier. Keeps the gutter's line
    /// metrics in lockstep with the document view so line numbers stay aligned.
    public func setPresentation(font: NSFont, lineSpacing: CGFloat) {
        documentView.setPresentation(font: font, lineSpacing: lineSpacing)
        gutterView.metrics = documentView.metrics
        syncGutterLayout()
        gutterView.needsDisplay = true
    }

    /// Forward ⌘-scroll (font zoom) from the document view to the owning surface.
    public var onCommandScroll: ((CGFloat) -> Void)? {
        get { documentView.onCommandScroll }
        set { documentView.onCommandScroll = newValue }
    }

    /// Recompute the document height from the (possibly still-growing) line count, so the
    /// scrollbar tracks background indexing of a huge file.
    public func refreshLineCount() {
        Task { @MainActor [weak self] in await self?.documentView.updateFrameSize() }
    }

    public var presentationConfig: PresentationConfig {
        get { documentView.config }
        set { documentView.config = newValue }
    }

    // Makes the inner DocumentView the key view so typing is received.
    public func focusEditor() {
        window?.makeFirstResponder(documentView)
    }

    // Notify gutter to repaint (e.g. after caret moves or line count changes).
    public func invalidateGutter() {
        syncGutterLayout()
    }
}

final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}
