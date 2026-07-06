import Foundation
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
    /// The untouched original file bytes (FileKit's `OpenResult.originalData`) when this
    /// document was opened from a file. FileKit's `buffer` has been through a decode/LF-normalize
    /// pipeline that is lossy for non-UTF8 binary content (a picture's raw bytes are mangled), so
    /// features needing the true bytes — the P29 Hex⇄Picture preview decoder — read these instead
    /// of `buffer`. `nil` for untitled scratch documents.
    public let originalData: Data?

    public init(buffer: DocumentBuffer, editor: Editor, search: SearchEngine,
                changes: TextChangeStream = TextChangeStream(),
                lifecycle: DocumentLifecycle = DocumentLifecycle(),
                surfaces: WindowSurfaces,
                originalData: Data? = nil) {
        self.buffer = buffer
        self.editor = editor
        self.search = search
        self.changes = changes
        self.lifecycle = lifecycle
        self.surfaces = surfaces
        self.originalData = originalData
    }
}
