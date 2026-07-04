//
//  ImageSurface.swift
//  AppShell — picture-viewing tier (PRP: native picture viewing)
//
//  Renders a picture file (PNG/JPEG/GIF/WEBP/BMP/TIFF/HEIC) instead of routing it into the
//  generic hex-view tier. Read-only, like LargeTextSurface: no text editing, no syntax
//  highlighting, and saving hands the original byte buffer back untouched so the file on
//  disk is never re-encoded or corrupted.
//

import AppKit
import HighlightKit
import ProfileKit

@MainActor final class ImageSurface: EditingSurface {

    let kind: SurfaceKind = .image
    var view: NSView { scrollView }

    var onSelectionChange: ((Int, Int) -> Void)?
    var onTextChange: (() -> Void)?

    /// The untouched original file bytes (FileKit's `OpenResult.originalData`) — NOT the
    /// `DocumentBuffer`, which has been through a decode/LF-normalize pipeline that is lossy
    /// for binary content. Kept so `saveSnapshot()` can hand back a byte-exact passthrough.
    private let originalBytes: Data
    private let scrollView: NSScrollView
    private let imageView: NSImageView

    init(originalBytes: Data, image: NSImage?, background: NSColor) {
        self.originalBytes = originalBytes

        let iv = NSImageView()
        iv.image = image
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.frame = NSRect(origin: .zero, size: image?.size ?? NSSize(width: 400, height: 300))
        self.imageView = iv

        // documentView == the image view itself: NSScrollView already handles scrolling when
        // the image is larger than the viewport, and top-left placement when it's smaller —
        // no intermediate centering container needed for a read-only, non-interactive viewer.
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.documentView = iv
        sv.drawsBackground = true
        sv.backgroundColor = background
        // Keep the scroller indicators from being drawn under the floating status island —
        // see `RenderKit/RenderHost.swift`'s identical `scrollerInsets` treatment for the text
        // viewport tier.
        sv.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 40, right: 0)
        self.scrollView = sv
    }

    var selection: (line: Int, column: Int) { (0, 0) }

    /// An image tier never holds text — nothing to mirror into the text-model bridge.
    var liveText: String? { nil }

    /// No syntax highlighting for a picture; only the surrounding chrome takes the theme.
    func setSyntax(language: Language?, theme: Theme) {
        applyTheme(theme)
    }

    func setCaretColor(_ color: NSColor) {}

    /// Read-only: hands the original bytes straight back, never re-encodes the picture.
    func saveSnapshot() async -> SaveSource { .rawBytes(originalBytes) }

    func performFind() {}
    func undo() {}
    func redo() {}

    func focus() { scrollView.window?.makeFirstResponder(imageView) }

    func applyTheme(_ t: Theme) {
        scrollView.backgroundColor = Self.backgroundColor(for: t)
    }

    /// Shared with the `ImageSurface(...)` construction site in `EditorWindowController`,
    /// which needs the same fallback before this instance exists yet.
    static func backgroundColor(for theme: Theme) -> NSColor {
        theme.background.map { NSColor(red: $0.r, green: $0.g, blue: $0.b, alpha: $0.a) }
            ?? NSColor(white: 0.08, alpha: 1)
    }
}
