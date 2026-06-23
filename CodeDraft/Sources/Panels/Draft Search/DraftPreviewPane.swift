//
//  DraftPreviewPane.swift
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

import SwiftUI
import AppKit
import SyntaxFormat


/// A minimal `NSLayoutManager` that conforms to `ValidationIgnorable` so the syntax highlighter's
/// `groupTemporaryAttributesUpdate` does not trap, without the editor `LayoutManager`'s
/// editor-specific drawing/typesetting (which mis-lays-out a bare preview text view).
private final class PreviewLayoutManager: NSLayoutManager, ValidationIgnorable {

    var ignoresDisplayValidation = false
}


// MARK: - Preview Pane

/// An in-panel read-only preview showing the selected draft's syntax-highlighted content.
///
/// A single `Coordinator` owns one `NSTextStorage` + `SyntaxController` pair that is
/// reused as the selection changes — no object is recreated per arrow press.
struct DraftPreviewPane: NSViewRepresentable {

    let content: String
    let languageName: String?
    let theme: Theme


    // MARK: NSViewRepresentable

    func makeCoordinator() -> Coordinator {

        Coordinator()
    }


    func makeNSView(context: Context) -> NSScrollView {

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay

        let textView = context.coordinator.textView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindPanel = false
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isIncrementalSearchingEnabled = false
        textView.textContainerInset = NSSize(width: 14, height: 12)

        // Horizontal scrolling off — wrap at the view width. With `widthTracksTextView`, the
        // container width must be 0 (tracked); a finite/huge width would disable wrapping and
        // let long lines run off the right edge. Height is unbounded so it scrolls vertically.
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.size = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView

        return scrollView
    }


    func updateNSView(_ scrollView: NSScrollView, context: Context) {

        context.coordinator.update(content: self.content,
                                   languageName: self.languageName,
                                   theme: self.theme)
    }


    // MARK: - Coordinator

    /// Owns the reusable `NSTextStorage` + `SyntaxController` pair.
    ///
    /// Both are created once and re-fed as the selection changes.  `SyntaxController` is
    /// recreated only when the syntax *name* changes; `textStorage` and `textView` persist
    /// for the panel's entire lifetime to avoid object churn on fast arrow-key presses.
    @MainActor final class Coordinator: NSObject {

        // MARK: Properties

        let textView: NSTextView

        private let textStorage: NSTextStorage
        private var syntaxController: SyntaxController?
        private var currentLanguageName: String?
        private var currentTheme: Theme = Theme()


        // MARK: Lifecycle

        override init() {

            let storage = NSTextStorage()

            // The syntax highlighter applies temporary attributes via `groupTemporaryAttributesUpdate`,
            // which asserts the layout manager conforms to `ValidationIgnorable`. Use a minimal
            // conforming subclass — NOT the editor's full `LayoutManager`, whose invisible drawing
            // and editor-tuned typesetting collapse line heights in a bare standalone text view
            // (lines drawn on top of each other). A plain layout manager lays the preview out
            // correctly while still satisfying the highlighter's contract.
            let layoutManager = PreviewLayoutManager()
            let container = NSTextContainer()

            container.widthTracksTextView = true
            layoutManager.addTextContainer(container)
            storage.addLayoutManager(layoutManager)

            let textView = NSTextView(frame: .zero, textContainer: container)
            self.textView = textView
            self.textStorage = storage

            super.init()
        }


        // Note: `SyntaxController` has an `isolated deinit` that calls `cancel()` —
        // no explicit teardown needed here.  Retaining `syntaxController` until the
        // Coordinator is deallocated is correct: it must outlive any in-flight parse.


        // MARK: Update

        /// Feeds new content and, if the language changed, rebuilds the `SyntaxController`.
        func update(content: String, languageName: String?, theme: Theme) {

            // Apply the monospaced editor font so the preview reads like the real editor.
            let editorFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            self.textView.font = editorFont
            self.textView.textColor = .labelColor

            // --- Content update ---
            // Replace storage content only when it changed to avoid needless re-layout.
            if self.textStorage.string != content {
                let attributed = NSAttributedString(
                    string: content,
                    attributes: [
                        .font: editorFont,
                        .foregroundColor: NSColor.labelColor,
                    ]
                )
                self.textStorage.setAttributedString(attributed)
                // Scroll back to the top for every new draft.
                self.textView.scrollToBeginningOfDocument(nil)
            }

            // --- Syntax controller ---
            let resolvedName = languageName.flatMap { name -> String? in
                // Ask SyntaxManager whether it knows about this display name.
                let names = SyntaxManager.shared.settingNames
                return names.contains(name) ? name : nil
            } ?? SyntaxName.none

            // Rebuild the controller only when the language actually changed.
            if resolvedName != self.currentLanguageName {
                self.syntaxController?.cancel()

                let syntax = (try? SyntaxManager.shared.setting(name: resolvedName)) ?? Syntax.none
                let controller = SyntaxController(textStorage: self.textStorage,
                                                  syntax: syntax,
                                                  name: resolvedName)
                controller.theme = theme
                controller.setupParser()
                self.syntaxController = controller
                self.currentLanguageName = resolvedName
                self.currentTheme = theme
            } else if theme != self.currentTheme {
                // Language unchanged but theme changed — re-apply colours without a full reparse.
                self.syntaxController?.theme = theme
                for layoutManager in self.textStorage.layoutManagers {
                    layoutManager.invalidateHighlight(theme: theme)
                }
                self.currentTheme = theme
            }
        }
    }
}
