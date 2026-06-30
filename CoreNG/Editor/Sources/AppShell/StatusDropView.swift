import AppKit

final class StatusDropView: NSView {
    var onDropURLs: ([URL]) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([.fileURL])
    }

    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        guard hasFileURLs(s) else { return [] }
        (superview as? NSButton)?.highlight(true)
        return .copy
    }

    override func draggingExited(_ s: NSDraggingInfo?) {
        (superview as? NSButton)?.highlight(false)
    }

    override func draggingEnded(_ s: NSDraggingInfo) {
        (superview as? NSButton)?.highlight(false)
    }

    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs(urls)
        return true
    }

    private func hasFileURLs(_ s: NSDraggingInfo) -> Bool {
        s.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil)
    }
}
