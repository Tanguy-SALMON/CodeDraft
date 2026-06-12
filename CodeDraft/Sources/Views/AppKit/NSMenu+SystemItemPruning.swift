//
//  NSMenu+SystemItemPruning.swift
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

extension NSMenu {

    /// Removes the system submenus AppKit injects into text-field context menus that don't belong in
    /// this app — **AutoFill** (Contact / Passwords / Credit Card) and **Services**.
    ///
    /// These are matched by title (stable for the app's forced-English UI) and pruned in place. Call
    /// from a field editor's `menu(for:)` **and** `willOpenMenu(_:with:)`, since AppKit adds them lazily.
    func removeInjectedSystemItems() {

        let unwantedTitles: Set<String> = ["AutoFill", "Services"]
        self.items.removeAll { unwantedTitles.contains($0.title) }
    }
}


/// A window field editor that strips AppKit's injected **AutoFill** / **Services** submenus from the
/// context menus of plain text fields. Returned from `windowWillReturnFieldEditor(_:to:)`.
///
/// AppKit adds those submenus lazily, so the menu is pruned both when it's built (`menu(for:)`) and
/// right before it opens (`willOpenMenu(_:with:)`).
final class PrunedFieldEditor: NSTextView {

    override func menu(for event: NSEvent) -> NSMenu? {

        let menu = super.menu(for: event)
        menu?.removeInjectedSystemItems()
        return menu
    }


    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {

        super.willOpenMenu(menu, with: event)
        menu.removeInjectedSystemItems()
    }
}
