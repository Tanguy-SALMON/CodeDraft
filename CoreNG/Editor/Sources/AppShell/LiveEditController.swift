import AppKit
import RenderKit
import EditKit
import BufferKit

@MainActor
final class LiveEditController: DocumentViewDelegate {
    private let editor: EditSession
    private weak var renderView: DocumentRenderView?
    private let buffer: DocumentBuffer
    weak var statusStrip: StatusStripView?
    weak var window: NSWindow?
    var onSelectionChange: ((Int, Int) -> Void)?
    var onTextChange: (() -> Void)?

    // Serial chain: every edit/selection op runs after the previous completes, so
    // rapid keystrokes apply in order. Without this each keystroke spawned an
    // independent Task and fast typing interleaved → corrupted text.
    private var chain: Task<Void, Never> = Task {}

    init(editor: EditSession, render: DocumentRenderView, buffer: DocumentBuffer) {
        self.editor = editor
        self.renderView = render
        self.buffer = buffer
        editor.onApplied = { [weak self] cmd in self?.applyRefresh(cmd) }
    }

    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let prev = chain
        chain = Task { @MainActor in
            await prev.value
            await op()
        }
    }

    private func applyRefresh(_ cmd: CompoundCommand) {
        guard let dv = renderView?.scrollView.documentView as? DocumentView else { return }
        let lo = cmd.parts.map { $0.range.lowerBound }.min() ?? 0
        dv.handleMutation(byteRange: lo ..< max(lo + 1, lo))
        let rawHead = cmd.selectionsAfter.first?.head ?? 0
        Task { @MainActor [weak self] in
            guard let self, let dv = self.renderView?.scrollView.documentView as? DocumentView else { return }
            self.window?.isDocumentEdited = true
            self.onTextChange?()
            let len = await self.buffer.byteLength
            let head = max(0, min(rawHead, len))
            dv.setCaret(toByteOffset: head)
            self.renderView?.invalidateGutter()
            let lc = await self.buffer.lineColumn(atByteOffset: head)
            self.statusStrip?.updateCaret(line: lc.line + 1, col: lc.column + 1, selLen: 0)
            self.onSelectionChange?(lc.line + 1, lc.column + 1)
        }
    }

    private func updateStatusCaret(sel: SelectionModel) {
        let caret = sel.caret
        let selLen = sel.range.count
        Task { @MainActor [weak self] in
            guard let self else { return }
            let lc = await self.buffer.lineColumn(atByteOffset: caret)
            self.statusStrip?.updateCaret(line: lc.line + 1, col: lc.column + 1, selLen: selLen)
            self.onSelectionChange?(lc.line + 1, lc.column + 1)
        }
    }

    // Typing: ignore the stale per-keystroke `replacing` range and let EditSession
    // insert at its own (advancing) selection. Selection replacements arrive first
    // through selectionDidChange, which sets EditSession's selection in-order.
    func documentView(_ v: DocumentView, insertText text: String, replacing range: Range<Int>) {
        enqueue { [weak self] in try? await self?.editor.insertText(text) }
    }

    func documentViewDeleteBackward(_ v: DocumentView) {
        enqueue { [weak self] in try? await self?.editor.deleteBackward() }
    }

    func documentViewDeleteForward(_ v: DocumentView) {
        enqueue { [weak self] in try? await self?.editor.deleteForward() }
    }

    func documentView(_ v: DocumentView, selectionDidChange sel: SelectionModel) {
        // User-driven caret/selection change (clicks, arrows) — setCaret() does NOT
        // call this, so there is no feedback loop from our own edits.
        enqueue { [weak self] in
            self?.editor.setSelections(
                SelectionSet([Selection(anchor: sel.anchor, head: sel.head)]),
                userInitiated: true)
        }
        updateStatusCaret(sel: sel)
        renderView?.invalidateGutter()
    }

    func documentView(_ v: DocumentView, didMutate byteRange: Range<Int>) {}

    func documentViewRequestUndo(_ v: DocumentView) {
        enqueue { [weak self] in try? await self?.editor.undoLast() }
    }

    func documentViewRequestRedo(_ v: DocumentView) {
        enqueue { [weak self] in try? await self?.editor.redoLast() }
    }
}
