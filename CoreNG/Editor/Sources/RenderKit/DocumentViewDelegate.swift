import AppKit
import BufferKit

@MainActor
public protocol DocumentViewDelegate: AnyObject {
    func documentView(_ v: DocumentView, insertText: String, replacing: Range<Int>)
    func documentViewDeleteBackward(_ v: DocumentView)
    func documentViewDeleteForward(_ v: DocumentView)
    func documentView(_ v: DocumentView, selectionDidChange sel: SelectionModel)
    func documentView(_ v: DocumentView, didMutate byteRange: Range<Int>)
    func documentViewRequestUndo(_ v: DocumentView)
    func documentViewRequestRedo(_ v: DocumentView)
}
