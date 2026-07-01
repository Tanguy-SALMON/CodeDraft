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

    // Scroll seam: AppShell fills in, features consume
    public var onScrollChange: ((CGFloat) -> Void)?   // fires with fraction 0…1 on scroll
    public var scrollToFraction: ((CGFloat) -> Void)? // call to scroll editor to fraction 0…1

    // Font seam: AppShell fills in, features consume
    public var currentFontSize: (() -> CGFloat)?  // returns editor's live font size (pt)

    // Overlay seam: AppShell fills in (window contentView); features add plain overlay
    // subviews directly (no visual-effect wrapping) for background decorations like the grid.
    public var overlayContainerView: (() -> NSView?)?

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
