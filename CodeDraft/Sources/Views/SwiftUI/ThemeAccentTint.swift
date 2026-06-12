//
//  ThemeAccentTint.swift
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
import Defaults

extension View {

    /// Tints the view hierarchy with the current theme's accent color so controls
    /// (segmented pickers, buttons, toggles, focus rings) match the active theme.
    ///
    /// The tint updates automatically when the user switches themes.
    func themeAccentTint() -> some View {

        self.modifier(ThemeAccentTintModifier())
    }


    /// Fills the view's background with the active theme's editor background color, so embedded panels
    /// (e.g. the AI chat) blend with the editor instead of the default system material.
    ///
    /// The color updates automatically when the user switches themes.
    func themeBackground() -> some View {

        self.modifier(ThemeBackgroundModifier())
    }
}


private struct ThemeAccentTintModifier: ViewModifier {

    @AppStorage(.theme) private var themeName: String


    func body(content: Content) -> some View {

        content.tint(self.accentColor)
    }


    /// The accent color of the currently active theme.
    private var accentColor: Color {

        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()

        return Color(nsColor: theme.effectiveAccentColor)
    }
}


private struct ThemeBackgroundModifier: ViewModifier {

    @AppStorage(.theme) private var themeName: String


    func body(content: Content) -> some View {

        content.background(self.backgroundColor)
    }


    /// The editor background color of the currently active theme.
    private var backgroundColor: Color {

        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()

        return Color(nsColor: theme.background.color)
    }
}
