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
    nonisolated(unsafe) private static var didInstallOverrides = false

    /// The saved original class-getter implementations. The themed getters call
    /// these directly (via a typed function pointer), so the fallback path can
    /// never dispatch back into itself — i.e. it cannot infinitely recurse.
    nonisolated(unsafe) private static var originalControlAccentIMP: IMP?
    nonisolated(unsafe) private static var originalSelectedContentBackgroundIMP: IMP?


    /// Overrides `controlAccentColor` app-wide so every AppKit and SwiftUI control —
    /// buttons, toggles, sliders, selections, menu highlights, focus rings — uses the
    /// active theme's accent color. Pass `nil` to fall back to the system accent.
    ///
    /// This is the only way to make AppKit's native controls (which read the static
    /// system accent) follow the theme at runtime.
    static func setThemeAccentColor(_ color: NSColor?) {

        if !self.didInstallOverrides {
            self.didInstallOverrides = true
            self.originalControlAccentIMP = Self.installOverride(
                getter: #selector(getter: NSColor.controlAccentColor),
                replacement: #selector(NSColor.cd_themeControlAccentColor))
            self.originalSelectedContentBackgroundIMP = Self.installOverride(
                getter: #selector(getter: NSColor.selectedContentBackgroundColor),
                replacement: #selector(NSColor.cd_themeSelectedContentBackgroundColor))
        }

        self.themeAccent = color
    }


    /// Points a class-getter at our themed replacement and returns the original
    /// implementation so it can be invoked directly later.
    private static func installOverride(getter: Selector, replacement: Selector) -> IMP? {

        guard let originalMethod = class_getClassMethod(NSColor.self, getter),
              let replacementMethod = class_getClassMethod(NSColor.self, replacement)
        else { return nil }

        let original = method_getImplementation(originalMethod)
        method_setImplementation(originalMethod, method_getImplementation(replacementMethod))
        return original
    }


    /// Invokes a saved original class-getter implementation — the real system
    /// color — through a typed function pointer (no Objective-C dispatch, so no
    /// risk of re-entering our replacement).
    private static func callOriginal(_ imp: IMP?, _ selector: Selector) -> NSColor {

        guard let imp else { return .controlColor }  // override wasn't installed
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSColor
        let function = unsafeBitCast(imp, to: Getter.self)
        return function(NSColor.self, selector)
    }


    /// Backs `controlAccentColor` once installed: the theme accent if set,
    /// otherwise the original system accent.
    @objc private static func cd_themeControlAccentColor() -> NSColor {

        self.themeAccent
            ?? Self.callOriginal(self.originalControlAccentIMP, #selector(getter: NSColor.controlAccentColor))
    }


    /// Backs `selectedContentBackgroundColor` so list and table selections (e.g. the
    /// theme list) use the theme accent instead of the system selection color.
    @objc private static func cd_themeSelectedContentBackgroundColor() -> NSColor {

        self.themeAccent
            ?? Self.callOriginal(self.originalSelectedContentBackgroundIMP, #selector(getter: NSColor.selectedContentBackgroundColor))
    }
}
