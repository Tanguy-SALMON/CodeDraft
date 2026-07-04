import AppKit
import BufferKit
import HighlightKit
import ProfileKit

@MainActor public protocol EditingSurface: AnyObject {
    var kind: SurfaceKind { get }
    var view: NSView { get }
    func setSyntax(language: Language?, theme: Theme)
    func setCaretColor(_ color: NSColor)
    var selection: (line: Int, column: Int) { get }
    var onSelectionChange: ((Int, Int) -> Void)? { get set }
    var onTextChange: (() -> Void)? { get set }
    /// The current document text when this surface holds it in memory (the rich NSTextView
    /// tier). `nil` for the streaming viewport surface, which owns its own `DocumentBuffer`
    /// and must never be read whole. Read synchronously on the main actor — this is the
    /// source of truth the Text-Model Bridge mirrors into the HostKit `buffer` seam (P00).
    var liveText: String? { get }
    func saveSnapshot() async -> SaveSource
    func performFind()
    func undo()
    func redo()
    func focus()
}

public enum SurfaceKind: Sendable, Equatable { case rich, viewport, hugeText, image }

public enum SaveSource {
    case string(String)
    case buffer(DocumentBuffer)
    /// Byte-exact passthrough for a non-text tier whose backing `DocumentBuffer` has already
    /// been through FileKit's decode/LF-normalize pipeline (which is lossy for non-UTF8
    /// binary content, e.g. a picture) — carries the untouched original file bytes instead.
    case rawBytes(Data)
}
