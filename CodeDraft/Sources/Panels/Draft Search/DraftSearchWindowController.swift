//
//  DraftSearchWindowController.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import SwiftUI


// MARK: - Window Controller

final class DraftSearchWindowController: NSWindowController {

    // MARK: Public Properties

    static let shared = DraftSearchWindowController()


    // MARK: Private Properties

    private let model = DraftSearchView.Model()

    /// Panel size when only the search box + results list are shown (no preview).
    private static let compactSize = NSSize(width: 680, height: 460)

    /// Panel size once a draft is being previewed — large enough to read the list and the
    /// preview comfortably. Clamped to the visible screen at apply time.
    private static let previewSize = NSSize(width: 1320, height: 880)


    // MARK: Lifecycle

    init() {

        let panel = DraftSearchPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        let hostingView = NSHostingView(rootView: DraftSearchView(model: self.model, parent: panel))
        hostingView.safeAreaRegions = []

        panel.contentView = hostingView
        panel.title = String(localized: "Draft Pocket", table: "DraftSearch")  // for VoiceOver
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior.insert(.fullScreenAuxiliary)
        panel.isFloatingPanel = true
        panel.isMovableByWindowBackground = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true

        // Clear background to expose the glass effect
        panel.backgroundColor = .clear

        panel.setContentSize(Self.compactSize)
        panel.center()

        super.init(window: panel)

        self.observePreviewState()
    }


    required init?(coder: NSCoder) {

        fatalError("init(coder:) has not been implemented")
    }


    override func showWindow(_ sender: Any?) {

        // Reset state and kick off the recent-drafts load before becoming key
        // so the panel always opens fresh and immediately useful.
        if self.window?.isVisible != true {
            self.model.activate()
            self.applyPanelSize(animated: false)
        }

        super.showWindow(sender)

        // Make the search field the first responder so typing and — crucially — arrow-key
        // navigation work the instant the panel appears. The field forwards ↑/↓/↩ to the list
        // via its field editor, so it must own the keyboard. Hop one runloop so the SwiftUI
        // hosting view has built its text field.
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.window, let field = panel.contentView?.firstDescendantTextField else { return }
            panel.makeFirstResponder(field)
        }
    }


    // MARK: Private Methods

    /// Re-arms an observation that resizes the panel whenever the preview appears or disappears.
    private func observePreviewState() {

        withObservationTracking {
            _ = self.model.showPreview
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyPanelSize(animated: true)
                self.observePreviewState()
            }
        }
    }


    /// Sizes the panel to compact (search only) or preview (large) state, clamped to the visible
    /// screen and re-centered on its current center so it grows/shrinks symmetrically.
    @MainActor private func applyPanelSize(animated: Bool) {

        guard let panel = self.window else { return }

        var size = self.model.showPreview ? Self.previewSize : Self.compactSize
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            size.width = min(size.width, visible.width * 0.94)
            size.height = min(size.height, visible.height * 0.94)
        }

        let contentRect = NSRect(origin: .zero, size: size)
        var newFrame = panel.frameRect(forContentRect: contentRect)
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        newFrame.origin = NSPoint(x: center.x - newFrame.width / 2, y: center.y - newFrame.height / 2)

        // Keep fully on screen.
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            newFrame.origin.x = min(max(newFrame.origin.x, visible.minX), visible.maxX - newFrame.width)
            newFrame.origin.y = min(max(newFrame.origin.y, visible.minY), visible.maxY - newFrame.height)
        }

        panel.setFrame(newFrame, display: true, animate: animated)
    }
}


// MARK: - Private Panel Subclass

private final class DraftSearchPanel: NSPanel {

    override func cancelOperation(_ sender: Any?) {

        // Close manually because the panel has no close button.
        self.close()
    }


    override func resignKey() {

        super.resignKey()

        self.close()
    }
}


// MARK: -

private extension NSView {

    /// The first `NSTextField` found in the receiver's subtree, depth-first.
    var firstDescendantTextField: NSTextField? {

        if let field = self as? NSTextField { return field }

        for subview in self.subviews {
            if let field = subview.firstDescendantTextField { return field }
        }
        return nil
    }
}
