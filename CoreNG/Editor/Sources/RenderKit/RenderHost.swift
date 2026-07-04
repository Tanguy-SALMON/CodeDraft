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
        // AppShell floats a status "island" over the bottom of the editor (StatusStripView);
        // without this, a wide/long-line document's horizontal scroller is drawn right under
        // it and the two visually collide. This only shifts where the scroller INDICATOR is
        // drawn, not the content's scrollable range/insets.
        sv.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: statusIslandFootprint, right: 0)

        // Install the flipped clip view BEFORE the document view — setting contentView
        // replaces the clip and would orphan an already-assigned documentView (leaving
        // scrollView.documentView == nil, so the editor isn't in the hierarchy and can't
        // become first responder / receive typing).
        let clip = FlippedClipView()
        clip.drawsBackground = false
        // Under compression (huge files) `DocumentView.localY` derives every line's Y from the
        // LIVE clip origin, so the same line does not sit at a fixed document-Y as you scroll.
        // AppKit's copy-on-scroll optimisation assumes fixed coordinates: it blits old pixels
        // shifted by the scroll delta and redraws only the newly-exposed strip — the copied
        // region and the fresh strip would disagree. Turn the copy off and repaint the whole
        // visible rect per scroll; cheap, since only the on-screen lines are ever drawn.
        clip.copiesOnScroll = false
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
            queue: nil   // ← nil, NOT .main: .main *queues* the block for a later runloop pass
                         //   even when posted from the main thread, so every scroll tick would
                         //   present a stale frame first. nil runs it synchronously on the
                         //   posting (main) thread, inside the same transaction as the scroll —
                         //   the repaint lands in the same display commit as the bounds change.
        ) { [weak dv, weak gv] _ in
            // Bounds changes for a scrolling clip always post on the main thread.
            MainActor.assumeIsolated {
                dv?.needsDisplay = true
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

/// Bottom clearance reserved for AppShell's floating status island (a ~34pt-tall overlay,
/// see `AppShell/StatusStripView.swift`'s `intrinsicContentSize`) so a horizontal scroller
/// never draws underneath it. RenderKit can't import AppShell (wrong direction in the
/// dependency graph), hence the duplicated constant — keep both in sync if the island resizes.
private let statusIslandFootprint: CGFloat = 40
