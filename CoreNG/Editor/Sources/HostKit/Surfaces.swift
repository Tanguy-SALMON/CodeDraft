import Foundation
#if canImport(AppKit)
import AppKit
import SwiftUI

public enum SurfaceRegion: Sendable, Hashable {
    case inspector
    case inlineBanner
    case overlay(anchor: String)
    case floatingPanel
}

public struct MountToken: Sendable, Equatable, Hashable {
    public let id: UUID
    public init() { id = UUID() }
}

@MainActor
public final class WindowSurfaces {
    private var mounts: [MountToken: NSView] = [:]
    private var hostingViews: [MountToken: NSView] = [:]

    public init() {}

    // Scroll seam: AppShell fills in, features consume.
    // onScrollChange fires on every scroll with (scrollFraction 0…1, visibleFraction 0…1)
    // where visibleFraction = visible height / document height — this sizes the minimap thumb.
    public var onScrollChange: ((CGFloat, CGFloat) -> Void)?
    public var scrollToFraction: ((CGFloat) -> Void)? // call to scroll editor to fraction 0…1
    // Pull seam: read the current (scrollFraction, visibleFraction) on demand — used to size the
    // minimap thumb correctly at mount time, before the user has scrolled once.
    public var editorViewportMetrics: (() -> (scroll: CGFloat, visible: CGFloat))?
    // Legacy parity: `MinimapView.updateVisibility()` hides the editor's own scrollbar while the
    // minimap is shown (it becomes the scroll indicator) and restores it when the minimap hides.
    public var setScrollerVisible: ((Bool) -> Void)?

    // Font seam: AppShell fills in, features consume
    public var currentFontSize: (() -> CGFloat)?  // returns editor's live font size (pt)
    // Real line-metrics seam: AppShell fills in with the ACTUAL rendered line height (not a
    // guess from point size — see `CodeEditorView.effectiveLineHeight`) plus the real vertical
    // text-container inset. Consumers (e.g. the editor grid overlay) should prefer this over
    // deriving line height from `currentFontSize`. `nil` on tiers that have no NSTextView
    // (e.g. the huge-file viewport) — callers should fall back to the point-size approximation.
    public var currentLineMetrics: (() -> (lineHeight: CGFloat, topInset: CGFloat))?

    // Overlay seam: AppShell fills in (window contentView); features add plain overlay
    // subviews directly (no visual-effect wrapping) for background decorations like the grid.
    public var overlayContainerView: (() -> NSView?)?

    // Editor trailing accessory: AppShell fills in with an empty, zero-width NSView docked to the
    // right of the editor scroll view (inside the same layout row). The minimap mounts here so it
    // sits *beside* the text and narrows it, rather than floating over the rightmost columns.
    public var editorTrailingContainer: (() -> NSView?)?

    // Editor-pane overlay: AppShell returns the editor pane's container view (covers the hex/text
    // area, not the toolbar or sidebar). Full-pane overlays like the P29 image preview mount here,
    // pinned to its bounds, and toggle visibility to reveal/hide the hex underneath.
    public var editorPaneOverlay: (() -> NSView?)?

    // Contextual image toggle (P29): a feature calls this to ask AppShell to show/hide a toolbar
    // switcher for the current image document. (available, showingImage) — available=false removes
    // it. The switcher runs the `hexImage.toggle` command; showingImage picks the glyph/tooltip.
    public var setImageToggle: ((_ available: Bool, _ showingImage: Bool) -> Void)?

    // Contextual read-mode toggle (P33): the Markdown feature calls this to show/hide a toolbar
    // switcher for the current Markdown document. (available, reading) — available=false removes
    // it. The switcher runs the `markdown.readMode.toggle` command; `reading` picks glyph/tooltip.
    public var setReadModeToggle: ((_ available: Bool, _ reading: Bool) -> Void)?

    // Find-bar match highlighting (P11): the Find feature calls this with every match's byte
    // range (ascending) + the current-match index, and AppShell paints them on the rich editor
    // (NSTextView temporary attributes). `clearSearchHighlights` removes them.
    public var setSearchHighlights: ((_ byteRanges: [Range<Int>], _ current: Int?) -> Void)?
    public var clearSearchHighlights: (() -> Void)?
    // Select + scroll the rich editor to a match byte-range and flash a find indicator.
    public var scrollToByteRange: ((_ byteRange: Range<Int>) -> Void)?
    // Current selected text in the rich editor (nil/empty if no selection) — lets ⌘F seed the
    // find field from the selection, VS Code-style.
    public var editorSelectedText: (() -> String?)?
    // Byte range of the current selection — used for the find bar's in-selection scope.
    public var editorSelectedByteRange: (() -> Range<Int>?)?
    // Byte range of the current selection, or a zero-length range at the caret when there is no
    // selection (nil only when there's no rich-text surface at all, e.g. the huge-file viewport
    // tier). Used by line-oriented commands (e.g. toggle-comment) that should act on the current
    // line even with a bare caret, not only an active selection.
    public var editorSelectionOrCaretByteRange: (() -> Range<Int>?)?
    // Find matches on the minimap (P11): the Find feature publishes every match's byte range +
    // the current-match index; the Minimap feature (when wired) converts them to line strips.
    // Feature-to-feature seam — the minimap fills it in, the find bar calls it.
    public var setSearchMarkers: ((_ byteRanges: [Range<Int>], _ current: Int?) -> Void)?
    public var clearSearchMarkers: (() -> Void)?
    // Search metrics on the status island: the find bar publishes a compact summary
    // ("12 of 288 · Ln 907 · 4 ms"); nil clears the segment (find bar dismissed).
    public var setSearchStatus: ((String?) -> Void)?
    // Top content inset for the editor scroll view — the find bar sets this to its own height
    // while mounted so the first document lines scroll BELOW the bar instead of hiding under it.
    public var setEditorTopInset: ((CGFloat) -> Void)?

    // Multi-caret (P10): ⌘D adds the next occurrence of the current selection as an extra
    // caret; ⌘⇧L selects every occurrence at once. Both operate directly on the rich editor's
    // `NSTextView.selectedRanges` — AppKit's own multi-insertion-point mechanism — so typing
    // at N carets is one storage edit (one undo), for free. There is deliberately no separate
    // selection model to keep in sync with the text view (see `CodeEditorView`'s multi-caret
    // section for why that used to be broken: a model-owned `SelectionSet` existed but nothing
    // ever read it back into the real text view, so ⌘D had no visible effect).
    public var addNextCaretMatch: (() -> Void)?
    public var selectAllCaretMatches: (() -> Void)?

    // Surround-selection seam (ported from the legacy app's `EditorTextView+SurroundSelection`):
    // a feature calls this with a begin/end delimiter pair; AppShell wraps EVERY active
    // selection (or bare caret) in the rich editor's `NSTextView.selectedRanges` with them, as
    // one multi-range edit and one undo step. Same "text view is the source of truth" model as
    // the multi-caret seam above — a bare caret still gets wrapped, landing between the two
    // inserted delimiters (e.g. an empty selection surrounded with `'`/`'` becomes `''` with
    // the caret in the middle).
    public var surroundSelections: ((_ begin: String, _ end: String) -> Void)?

    // HUD seam: AppShell fills in via EditorWindowController.buildUI; features call to show
    // a transient frosted RunnerHUD toast anchored bottom-centre of the document window.
    // Parameters: (sfSymbolName, message). Error tinting is not exposed here — features
    // that need error style should call RunnerHUD.show(in:symbol:message:isError:) directly.
    public var showHUD: ((String, String) -> Void)?

    // Timing seam: features report a completed timed operation (label, wall-clock seconds).
    // AppShell forwards it to the status strip, which shows the most recent metric briefly.
    // Parameters: (label, duration). Sub-5ms ops are filtered by the strip as noise.
    public var reportTiming: ((String, TimeInterval) -> Void)?

    public func mount<V: View>(_ view: V, in region: SurfaceRegion) -> MountToken {
        let token = MountToken()
        let hosting = NSHostingView(rootView: view)
        let material: NSVisualEffectView.Material = {
            switch region {
            case .inspector: return .sidebar
            case .inlineBanner: return .underWindowBackground
            case .overlay: return .hudWindow
            case .floatingPanel: return .hudWindow
            }
        }()
        let effect = NSVisualEffectView()
        effect.material = material
        effect.blendingMode = .behindWindow
        effect.state = .active
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        mounts[token] = effect
        hostingViews[token] = hosting
        animateIn(effect, region: region)
        return token
    }

    public func unmount(_ token: MountToken) {
        guard let view = mounts[token] else { return }
        animateOut(view) { [weak self] in
            self?.mounts.removeValue(forKey: token)
            self?.hostingViews.removeValue(forKey: token)
        }
    }

    public func mountedView(for token: MountToken) -> NSView? { mounts[token] }

    public var mountedTokens: Set<MountToken> { Set(mounts.keys) }

    private func animateIn(_ view: NSView, region: SurfaceRegion) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion else { return }
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }
    }

    private func animateOut(_ view: NSView, completion: @escaping () -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            view.removeFromSuperview(); completion(); return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            view.animator().alphaValue = 0
        }, completionHandler: {
            view.removeFromSuperview(); completion()
        })
    }

    // Logic-level mount for tests (no SwiftUI needed)
    public func mountRaw(in region: SurfaceRegion) -> MountToken {
        let token = MountToken()
        mounts[token] = NSView()
        return token
    }
}

public protocol SurfaceMounting {
    @MainActor func mount<V: View>(_ view: V, in region: SurfaceRegion) -> MountToken
    @MainActor func unmount(_ token: MountToken)
}

extension WindowSurfaces: SurfaceMounting {}

#else
// Stub for Linux/test environments without AppKit
public enum SurfaceRegion: Sendable, Hashable {
    case inspector
    case inlineBanner
    case overlay(anchor: String)
    case floatingPanel
}

public struct MountToken: Sendable, Equatable, Hashable {
    public let id: UUID
    public init() { id = UUID() }
}

@MainActor
public final class WindowSurfaces {
    private var mounts: [MountToken: Bool] = [:]
    public init() {}

    public func mountRaw(in region: SurfaceRegion) -> MountToken {
        let token = MountToken()
        mounts[token] = true
        return token
    }

    public func unmount(_ token: MountToken) {
        mounts.removeValue(forKey: token)
    }

    public var mountedTokens: Set<MountToken> { Set(mounts.keys) }
    public func mountedView(for token: MountToken) -> Bool? { mounts[token] }
}
#endif
