//
//  DocumentWindowController+Shortcuts.swift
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


extension DocumentWindowController {

    // MARK: - User Interface Validation

    /// Validates menu items and toolbar items for the actions defined in this extension.
    ///
    /// Called by AppKit through the `NSMenuItemValidation` / `NSUserInterfaceValidations` protocols
    /// before displaying a menu. Selectors not handled here are passed to the superclass.
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {

        switch menuItem.action {
            case #selector(focusEditor(_:)):
                // Enabled only when a document with a live editor is in the window.
                guard let contentVC = self.contentViewController as? WindowContentViewController else { return false }
                return contentVC.documentViewController?.focusedTextView != nil

            case #selector(reopenClosedTab(_:)):
                // Enabled only when there is a recently-closed document not currently open.
                let openURLs = Set(NSDocumentController.shared.documents.compactMap(\.fileURL))
                return NSDocumentController.shared.recentDocumentURLs.contains { !openURLs.contains($0) }

            default:
                return true
        }
    }


    // MARK: - Editor Focus

    /// Moves keyboard focus to the main editor text view (⌘L).
    ///
    /// Mirrors the browser convention of ⌘L snapping focus to the URL bar.
    @objc func focusEditor(_ sender: Any?) {

        guard
            let window = self.window,
            let contentVC = self.contentViewController as? WindowContentViewController,
            let textView = contentVC.documentViewController?.focusedTextView
        else { return }

        window.makeFirstResponder(textView)
    }


    // MARK: - File Actions

    /// Reveals the current document's file in the Finder (⌘⇧R).
    ///
    /// No-op when the document is unsaved (has no fileURL).
    @objc func revealInFinder(_ sender: Any?) {

        guard let fileURL = self.fileDocument?.fileURL else { return }

        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }


    /// Copies the current document's absolute file path to the pasteboard (⌘⌥C).
    ///
    /// Writes the URL object so recipients can access both path and URL metadata.
    @objc func copyFilePath(_ sender: Any?) {

        guard let fileURL = self.fileDocument?.fileURL else { return }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([fileURL as NSURL])
    }


    // MARK: - Tab Management

    /// Reopens the most recently closed document (⌘⇧T).
    ///
    /// Uses `NSDocumentController.recentDocumentURLs` to find the last closed document
    /// and reopens it in a new tab if it is not already open.
    @objc func reopenClosedTab(_ sender: Any?) {

        let openURLs = Set(NSDocumentController.shared.documents.compactMap(\.fileURL))

        guard
            let lastClosedURL = NSDocumentController.shared.recentDocumentURLs
                .first(where: { !openURLs.contains($0) })
        else { return }

        NSDocumentController.shared.openDocument(withContentsOf: lastClosedURL, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }


    /// Closes all open documents (⌘⌥W).
    ///
    /// Delegates to `NSDocumentController.closeAllDocuments(withDelegate:...)` which
    /// prompts the user to save any unsaved changes before closing.
    @objc func closeAllDocuments(_ sender: Any?) {

        NSDocumentController.shared.closeAllDocuments(withDelegate: nil, didCloseAllSelector: nil, contextInfo: nil)
    }
}
