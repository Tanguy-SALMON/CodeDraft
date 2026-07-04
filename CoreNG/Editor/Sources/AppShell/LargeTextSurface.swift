//
//  LargeTextSurface.swift
//  AppShell — huge-file read-only tier (clean-room)
//
//  Wraps RenderKit's LargeTextView in the EditingSurface seam. Read-only:
//  selection + copy work, editing/undo/find are no-ops, and saving hands
//  back the DocumentBuffer untouched.
//

import AppKit
import BufferKit
import HighlightKit
import ProfileKit
import RenderKit

@MainActor final class LargeTextSurface: EditingSurface {

    let kind: SurfaceKind = .hugeText
    var view: NSView { textView }

    var onSelectionChange: ((Int, Int) -> Void)?
    var onTextChange: (() -> Void)?

    private let textView: LargeTextView
    private let buffer: DocumentBuffer

    init(buffer: DocumentBuffer, language: Language?, dark: Bool) {
        self.buffer = buffer
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        self.textView = LargeTextView(buffer: buffer, font: font, dark: dark)

        // Readable defaults until applyTheme lands.
        let fg: NSColor = dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.1, alpha: 1)
        let bg: NSColor = dark ? NSColor(white: 0.08, alpha: 1) : .textBackgroundColor
        textView.applyColors(background: bg,
                             foreground: fg,
                             caret: .systemBlue,
                             selection: NSColor.systemBlue.withAlphaComponent(0.4))
        textView.onSelectionChange = { [weak self] line, column in
            self?.onSelectionChange?(line, column)
        }
    }

    var selection: (line: Int, column: Int) { textView.selection }

    /// The huge tier never holds the document in memory.
    var liveText: String? { nil }

    /// No syntax highlighting in the huge tier — single foreground color.
    func setSyntax(language: Language?, theme: Theme) {}

    func setCaretColor(_ color: NSColor) { textView.setCaretColor(color) }

    /// Read-only: the buffer is the unmodified source of truth.
    func saveSnapshot() async -> SaveSource { .buffer(buffer) }

    func performFind() {}
    func undo() {}
    func redo() {}

    func focus() { textView.focusView() }

    /// Adopt the full active theme (called by EditorWindowController).
    func applyTheme(_ t: Theme) {
        func ns(_ c: ThemeColor) -> NSColor {
            NSColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
        }
        let bg = t.background.map(ns) ?? NSColor(white: 0.08, alpha: 1)
        let fg = ns(t.color(for: .other))
        let caret = ns(t.caretColor)
        let sel = (t.accent.map(ns) ?? ns(t.caretColor)).withAlphaComponent(0.4)
        textView.applyColors(background: bg, foreground: fg, caret: caret, selection: sel)
    }

    func applyFont(_ font: NSFont) { textView.applyFont(font) }
}
