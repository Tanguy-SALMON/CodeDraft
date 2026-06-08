//
//  NSColor+ThemeAccent.swift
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
import ObjectiveC

extension NSColor {

    /// The accent color used app-wide while a theme override is active.
    nonisolated(unsafe) private static var themeAccent: NSColor?
    nonisolated(unsafe) private static var didSwizzleControlAccent = false


    /// Overrides `controlAccentColor` app-wide so every AppKit and SwiftUI control —
    /// buttons, toggles, sliders, selections, menu highlights, focus rings — uses the
    /// active theme's accent color. Pass `nil` to fall back to the system accent.
    ///
    /// This is the only way to make AppKit's native controls (which read the static
    /// system accent) follow the theme at runtime.
    static func setThemeAccentColor(_ color: NSColor?) {

        if !self.didSwizzleControlAccent {
            self.didSwizzleControlAccent = true
            self.swizzle(#selector(getter: NSColor.controlAccentColor), with: #selector(NSColor.cd_themeControlAccentColor))
            self.swizzle(#selector(getter: NSColor.selectedContentBackgroundColor), with: #selector(NSColor.cd_themeSelectedContentBackgroundColor))
        }

        self.themeAccent = color
    }


    /// Exchanges a class-method getter with our themed replacement.
    private static func swizzle(_ original: Selector, with replacement: Selector) {

        if let originalMethod = class_getClassMethod(NSColor.self, original),
           let replacementMethod = class_getClassMethod(NSColor.self, replacement) {
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }


    /// Backs `controlAccentColor` after swizzling. The call below reaches the original
    /// implementation (the methods were exchanged), so a `nil` override is transparent.
    @objc private static func cd_themeControlAccentColor() -> NSColor {

        self.themeAccent ?? self.cd_themeControlAccentColor()
    }


    /// Backs `selectedContentBackgroundColor` so list and table selections (e.g. the theme
    /// list) use the theme accent instead of the system selection color.
    @objc private static func cd_themeSelectedContentBackgroundColor() -> NSColor {

        self.themeAccent ?? self.cd_themeSelectedContentBackgroundColor()
    }
}
