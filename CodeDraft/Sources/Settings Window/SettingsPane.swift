//
//  SettingsPane.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2023-01-23.
//
//  ---------------------------------------------------------------------------
//
//  © 2023-2026 1024jp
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
import ControlUI

enum SettingsPane: String, ControlUI.SettingsPane {
    
    case general
    case appearance
    case window
    case edit
    case mode
    case format
    case snippets
    case keyBindings
    case runner
    case quickDraft

    
    static let width: Double = 580
    
    
    /// The localized label.
    var label: String {
        
        switch self {
            case .general:
                String(localized: "SettingsPane.general.label",
                       defaultValue: "General",
                       table: "Settings")
            case .appearance:
                String(localized: "SettingsPane.appearance.label",
                       defaultValue: "Appearance",
                       table: "Settings")
            case .window:
                String(localized: "SettingsPane.window.label",
                       defaultValue: "Window",
                       table: "Settings")
            case .edit:
                String(localized: "SettingsPane.edit.label",
                       defaultValue: "Edit",
                       table: "Settings")
            case .mode:
                String(localized: "SettingsPane.mode.label",
                       defaultValue: "Mode",
                       table: "Settings")
            case .format:
                String(localized: "SettingsPane.format.label",
                       defaultValue: "Format",
                       table: "Settings")
            case .snippets:
                String(localized: "SettingsPane.snippets.label",
                       defaultValue: "Snippets",
                       table: "Settings")
            case .keyBindings:
                String(localized: "SettingsPane.keyBindings.label",
                       defaultValue: "Key Bindings",
                       table: "Settings")
            case .runner:
                String(localized: "SettingsPane.runner.label",
                       defaultValue: "Runner",
                       table: "Settings")
            case .quickDraft:
                String(localized: "SettingsPane.quickDraft.label",
                       defaultValue: "Quick Draft",
                       table: "Settings")
        }
    }
    
    
    /// The symbol image for tab item.
    var systemSymbolName: String {
        
        switch self {
            case .general: "slider.horizontal.3"
            case .appearance: "wand.and.stars"
            case .window: "macwindow.on.rectangle"
            case .edit: "text.cursor"
            case .mode: "arrow.triangle.swap"
            case .format: "doc.badge.gearshape"
            case .snippets: "curlybraces.square"
            case .keyBindings: "command.square.fill"
            case .runner: "play.circle.fill"
            case .quickDraft: "bolt.circle.fill"
        }
    }
    
    
    /// The content view, tinted with the active theme's accent color.
    @MainActor var view: any View {

        self.paneContent
            .themeAccentTint()
    }


    /// The raw content view for the pane.
    @ViewBuilder @MainActor private var paneContent: some View {

        switch self {
            case .general: GeneralSettingsView()
            case .appearance: AppearanceSettingsView()
            case .window: WindowSettingsView()
            case .edit: EditSettingsView()
            case .mode: ModeSettingsView()
            case .format: FormatSettingsView()
            case .snippets: SnippetsSettingsView()
            case .keyBindings: KeyBindingsSettingsView()
            case .runner: RunnerSettingsView()
            case .quickDraft: QuickDraftSettingsView()
        }
    }
}
