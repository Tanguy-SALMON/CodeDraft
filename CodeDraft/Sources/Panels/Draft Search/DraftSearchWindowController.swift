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


    // MARK: Lifecycle

    init() {

        let panel = DraftSearchPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        let hostingView = NSHostingView(rootView: DraftSearchView(model: self.model, parent: panel))
        hostingView.safeAreaRegions = []

        // Allow the hosting view to resize the panel automatically as SwiftUI layout changes.
        // This is what drives the slim → wide width transition when the preview pane appears.
        hostingView.sizingOptions = .intrinsicContentSize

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

        panel.setContentSize(hostingView.intrinsicContentSize)
        panel.center()

        super.init(window: panel)
    }


    required init?(coder: NSCoder) {

        fatalError("init(coder:) has not been implemented")
    }


    override func showWindow(_ sender: Any?) {

        // Reset state and kick off the recent-drafts load before becoming key
        // so the panel always opens fresh and immediately useful.
        if self.window?.isVisible != true {
            self.model.activate()
        }

        super.showWindow(sender)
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
