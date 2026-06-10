//
//  EditorViewController.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by nakamuxu on 2006-03-18.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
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
import Combine
import Defaults

final class EditorViewController: NSSplitViewController {

    // MARK: Public Properties

    var textView: EditorTextView?  { self.textViewController.textView }


    // MARK: Private Properties

    private let document: Document
    private let splitState: SplitState

    private lazy var textViewController = EditorTextViewController(document: self.document)


    // MARK: Lifecycle

    init(document: Document, splitState: SplitState) {

        self.document = document
        self.splitState = splitState

        super.init(nibName: nil, bundle: nil)
    }


    required init?(coder: NSCoder) {

        fatalError("init(coder:) has not been implemented")
    }


    override func viewDidLoad() {

        super.viewDidLoad()

        self.splitView.isVertical = false

        // setup text view controller
        self.addChild(self.textViewController)

        // set accessibility
        self.view.setAccessibilityElement(true)
        self.view.setAccessibilityRole(.group)
        self.view.setAccessibilityLabel(String(localized: "Editor", table: "Document", comment: "accessibility label"))
    }


    // MARK: Split View Controller Methods

    override func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {

        .zero
    }


    // MARK: Public Methods

    /// Whether line number view is visible.
    var showsLineNumber: Bool {

        get { self.textViewController.showsLineNumber }
        set { self.textViewController.showsLineNumber = newValue }
    }
}
