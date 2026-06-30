import AppKit
import BufferKit
import HighlightKit
import ProfileKit

@MainActor public protocol EditingSurface: AnyObject {
    var kind: SurfaceKind { get }
    var view: NSView { get }
    func setSyntax(language: Language?, dark: Bool)
    func setCaretColor(_ color: NSColor)
    var selection: (line: Int, column: Int) { get }
    var onSelectionChange: ((Int, Int) -> Void)? { get set }
    var onTextChange: (() -> Void)? { get set }
    func saveSnapshot() async -> SaveSource
    func performFind()
    func undo()
    func redo()
    func focus()
}

public enum SurfaceKind: Sendable, Equatable { case rich, viewport }

public enum SaveSource {
    case string(String)
    case buffer(DocumentBuffer)
}
