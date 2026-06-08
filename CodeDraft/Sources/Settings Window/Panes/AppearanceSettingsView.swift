//
//  AppearanceSettingsView.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2014-04-18.
//
//  ---------------------------------------------------------------------------
//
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

import SwiftUI
import Defaults

struct AppearanceSettingsView: View {
    
    private static let windowAlphaRange = 0.2...1.0
    
    @Namespace private var accessibility
    
    @Environment(\.layoutDirection) private var layoutDirection
    
    @AppStorage(.monospacedFont) private var monospacedFont
    @AppStorage(.monospacedShouldAntialias) private var monospacedShouldAntialias
    @AppStorage(.monospacedLigature) private var monospacedLigature
    
    @AppStorage(.lineHeight) private var lineHeight
    @AppStorage(.documentAppearance) private var documentAppearance
    @AppStorage(.windowChrome) private var windowChrome
    @AppStorage(.windowVibrancyIntensity) private var windowVibrancyIntensity: Double
    @AppStorage(.windowAlpha) private var windowAlpha
    @AppStorage(.showsEditorGrid) private var showsEditorGrid
    
    var body: some View {
        
        Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 12) {
            GridRow {
                Text("Font:", tableName: "AppearanceSettings")
                    .gridColumnAlignment(.trailing)
                    .accessibilityLabeledPair(role: .label, id: "monospacedFont", in: self.accessibility)

                CuratedFontPickerView(data: $monospacedFont, fallback: FontType.monospaced.systemFont(), antialias: $monospacedShouldAntialias, ligature: $monospacedLigature)
                    .accessibilityLabeledPair(role: .content, id: "monospacedFont", in: self.accessibility)
            }
            
            GridRow {
                Text("Line height:", tableName: "AppearanceSettings")
                    .gridColumnAlignment(.trailing)
                    .accessibilityLabeledPair(role: .label, id: "lineHeight", in: self.accessibility)
                
                HStack(alignment: .firstTextBaseline) {
                    Stepper(value: $lineHeight, in: 0.1...10, step: 0.1, format: .number.precision(.fractionLength(1...2)).numberLocale, label: EmptyView.init)
                        .monospacedDigit()
                        .multilineTextAlignment(self.layoutDirection == .rightToLeft ? .leading : .trailing)
                        .accessibilityValue(String(localized: "\(self.lineHeight, format: .number) times", table: "AppearanceSettings",
                                                   comment: "accessibility label for line height"))
                    
                    Text("times", tableName: "AppearanceSettings", comment: "unit for line height")
                        .accessibilityHidden(true)
                }
                .accessibilityLabeledPair(role: .content, id: "lineHeight", in: self.accessibility)
            }
            
            GridRow {
                Text("Appearance:", tableName: "AppearanceSettings")
                    .gridColumnAlignment(.trailing)
                    .accessibilityLabeledPair(role: .label, id: "documentAppearance", in: self.accessibility)
                
                Picker(selection: $documentAppearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) {
                        Text($0.label)
                    }
                } label: {
                    EmptyView()
                }
                .accessibilityLabeledPair(role: .content, id: "documentAppearance", in: self.accessibility)
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            
            GridRow {
                Text("Window chrome:")
                    .gridColumnAlignment(.trailing)

                Picker(selection: $windowChrome) {
                    ForEach(WindowChromeStyle.allCases, id: \.self) {
                        Text($0.label)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }

            if self.windowChrome == .vibrancy {
                GridRow(alignment: .firstTextBaseline) {
                    Text("Intensity:")
                        .gridColumnAlignment(.trailing)

                    Slider(value: $windowVibrancyIntensity, in: 0.1...1.0) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("0%").font(.caption).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("100%").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: 240)
                }
            }

            GridRow(alignment: .firstTextBaseline) {
                Text("Editor opacity:", tableName: "AppearanceSettings")
                    .gridColumnAlignment(.trailing)
                    .accessibilityLabeledPair(role: .label, id: "windowAlpha", in: self.accessibility)
                
                HStack {
                    Slider(value: self.windowAlphaBinding, in: Self.windowAlphaRange) {
                        EmptyView()
                    } currentValueLabel: {
                        Text(self.windowAlphaBinding.wrappedValue, format: .percent)
                    } minimumValueLabel: {
                        OpacitySample(opacity: 0.2)
                            .help(String(localized: "OpacitySlider.minimumValue.label", defaultValue: "Transparent", table: "AppearanceSettings"))
                    } maximumValueLabel: {
                        OpacitySample(opacity: 1)
                            .help(String(localized: "OpacitySlider.maximumValue.label", defaultValue: "Opaque", table: "AppearanceSettings"))
                    } ticks: {
                        SliderTickContentForEach(Array(stride(from: 0.2, through: 1, by: 0.1)), id: \.self) { value in
                            SliderTick(value)
                        }
                    }
                    .sensoryFeedback(.levelChange, trigger: self.windowAlpha == 1)
                    .frame(width: 240)
                    
                    TextField(value: self.windowAlphaBinding, format: .percent.precision(.fractionLength(0)), prompt: Text(1, format: .percent), label: EmptyView.init)
                        .monospacedDigit()
                        .multilineTextAlignment(self.layoutDirection == .rightToLeft ? .leading : .trailing)
                        .frame(width: 64)
                }
                .accessibilityLabeledPair(role: .content, id: "windowAlpha", in: self.accessibility)
            }
            .accessibilityElement(children: .contain)
            
            GridRow(alignment: .firstTextBaseline) {
                Text("Editor grid:", tableName: "AppearanceSettings")
                    .gridColumnAlignment(.trailing)

                Toggle(String(localized: "Show", table: "AppearanceSettings"), isOn: $showsEditorGrid)
            }

            ThemeView()
                .padding(.top, 10)

            HStack {
                Button("Reset Appearance to Defaults") {
                    self.resetToDefaults()
                }
                .foregroundStyle(.red)
                Spacer()
                HelpLink(anchor: "settings_appearance")
            }
        }
    }


    private func resetToDefaults() {

        monospacedFont = try? FontType.monospaced.systemFont().archivedData
        monospacedShouldAntialias = true
        monospacedLigature = false
        lineHeight = 1.3
        documentAppearance = .default
        windowChrome = .standard
        windowVibrancyIntensity = 0.8
        windowAlpha = 1.0
        showsEditorGrid = false
    }
    
    
    /// A binding for the editor opacity clamped to the supported range.
    private var windowAlphaBinding: Binding<Double> {

        Binding(get: { self.windowAlpha.clamped(to: Self.windowAlphaRange) },
                set: { self.windowAlpha = $0.clamped(to: Self.windowAlphaRange) })
    }


}


private struct CuratedFontPickerView: View {

    @Binding var data: Data?
    var fallback: NSFont
    @Binding var antialias: Bool
    @Binding var ligature: Bool

    private static let curatedFamilies: [String] = [
        "JetBrains Mono",
        "Fira Code",
        "Source Code Pro",
        "Hack",
        "Cascadia Code",
        "Cascadia Mono",
        "Monaspace Neon",
        "Monaspace Argon",
        "Monaspace Krypton",
        "Monaspace Radon",
        "Monaspace Xenon",
        "Commit Mono",
        "Geist Mono",
        "Departure Mono",
    ]

    private var installedFamilies: Set<String> {
        Set(NSFontManager.shared.availableFontFamilies)
    }

    private var font: Binding<NSFont> {
        Binding(
            get: { self.data.flatMap(NSFont.init(archivedData:)) ?? self.fallback },
            set: { self.data = (try? $0.archivedData) ?? self.data }
        )
    }

    private var selectedFamily: Binding<String> {
        Binding(
            get: {
                let current = (self.data.flatMap(NSFont.init(archivedData:)) ?? self.fallback).familyName ?? ""
                return Self.curatedFamilies.contains(current) ? current : (Self.curatedFamilies.first ?? "")
            },
            set: { newFamily in
                let size = (self.data.flatMap(NSFont.init(archivedData:)) ?? self.fallback).pointSize
                let members = NSFontManager.shared.availableMembers(ofFontFamily: newFamily) ?? []
                let regularMember = members.first { member in
                    guard let traits = member[3] as? UInt else { return false }
                    return traits & UInt(NSFontTraitMask.boldFontMask.rawValue) == 0
                } ?? members.first
                if let memberName = regularMember?[0] as? String,
                   let newFont = NSFont(name: memberName, size: size) {
                    self.data = (try? newFont.archivedData) ?? self.data
                }
            }
        )
    }


    var body: some View {

        VStack(alignment: .leading) {
            HStack {
                Picker("", selection: self.selectedFamily) {
                    ForEach(Self.curatedFamilies, id: \.self) { family in
                        let installed = self.installedFamilies.contains(family)
                        Text(installed ? family : "\(family) — not installed")
                            .foregroundStyle(installed ? .primary : .secondary)
                            .tag(family)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)

                FontSizeStepper(String(localized: "Font size", table: "AppearanceSettings"), font: self.font)
                    .accessibilityValue(String(localized: "\(self.font.wrappedValue.pointSize, format: .number) points",
                                               table: "AppearanceSettings", comment: "accessibility label for font size"))
                    .padding(.leading, -4)
            }
            HStack {
                Toggle(String(localized: "Antialias", table: "AppearanceSettings"), isOn: $antialias)
                Toggle(String(localized: "Ligatures", table: "AppearanceSettings"), isOn: $ligature)
            }.controlSize(.small)
        }
    }
}


private extension WindowChromeStyle {

    var label: String {
        switch self {
            case .standard: "Standard"
            case .transparentTitlebar: "Hidden title bar"
            case .vibrancy: "Vibrancy"
        }
    }
}



private extension AppearanceMode {
    
    var label: String {
        
        switch self {
            case .default:
                String(localized: "AppearanceMode.automatic.label",
                       defaultValue: "Match System",
                       table: "AppearanceSettings")
            case .light:
                String(localized: "AppearanceMode.light.label",
                       defaultValue: "Light",
                       table: "AppearanceSettings")
            case .dark:
                String(localized: "AppearanceMode.dark.label",
                       defaultValue: "Dark",
                       table: "AppearanceSettings")
        }
    }
}


// MARK: - Preview

#Preview {
    AppearanceSettingsView()
        .scenePadding()
}

#Preview("CuratedFontPickerView") {
    @Previewable @State var antialias = false
    @Previewable @State var ligature = false

    CuratedFontPickerView(data: .constant(nil), fallback: .monospacedSystemFont(ofSize: 13, weight: .regular), antialias: $antialias, ligature: $ligature)
        .scenePadding()
}
