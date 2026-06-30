import AppKit
import BufferKit

@MainActor
final class CaretController {
    var selection: SelectionModel = .zero
    var affinity: CaretAffinity = .downstream
    var goalX: CGFloat? = nil

    weak var view: DocumentView?

    enum CaretAffinity { case upstream, downstream }

    func stepForward(_ buffer: DocumentBuffer) async -> Int {
        await buffer.graphemeStep(fromByteOffset: selection.caret, by: 1)
    }

    func stepBackward(_ buffer: DocumentBuffer) async -> Int {
        await buffer.graphemeStep(fromByteOffset: selection.caret, by: -1)
    }
}
