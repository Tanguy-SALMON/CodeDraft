import BufferKit
@preconcurrency import EditKit
import SearchKit

public struct DocumentContext: Sendable {
    public let buffer: DocumentBuffer
    public let editor: Editor
    public let search: SearchEngine
    public let changes: TextChangeStream
    public let lifecycle: DocumentLifecycle
    public let surfaces: WindowSurfaces

    public init(buffer: DocumentBuffer, editor: Editor, search: SearchEngine,
                changes: TextChangeStream = TextChangeStream(),
                lifecycle: DocumentLifecycle = DocumentLifecycle(),
                surfaces: WindowSurfaces) {
        self.buffer = buffer
        self.editor = editor
        self.search = search
        self.changes = changes
        self.lifecycle = lifecycle
        self.surfaces = surfaces
    }
}
