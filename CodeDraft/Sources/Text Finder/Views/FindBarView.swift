//
//  FindBarView.swift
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

@MainActor @Observable final class FindBarModel {

    var isVisible: Bool = false
    var showReplace: Bool = false
    var focusedField: FindBarView.Field? = nil
    var matchCount: Int? = nil
    var currentMatchIndex: Int? = nil
}


struct FindBarView: View {

    enum Field { case find, replace }

    var model: FindBarModel
    var onAction: (TextFinder.Action) -> Void
    var onIncrementalSearch: (() -> Void)?
    var onClose: (() -> Void)?

    @State private var settings = TextFinderSettings.shared

    @AppStorage(.findUsesRegularExpression) private var usesRegex: Bool
    @AppStorage(.findIgnoresCase) private var ignoresCase: Bool
    @AppStorage(.findMatchesFullWord) private var matchesFullWord: Bool
    @AppStorage(.findInSelection) private var findInSelection: Bool

    @FocusState private var focusedField: Field?

    @State private var pressedButton: String? = nil


    // MARK: - Computed helpers

    private var hasQuery: Bool { !settings.findString.isEmpty }

    private var hasNoResults: Bool { hasQuery && (model.matchCount ?? 1) == 0 }

    private var countText: String? {
        guard hasQuery, let count = model.matchCount else { return nil }
        if count == 0 { return "No results" }
        if let idx = model.currentMatchIndex { return "\(idx) of \(count)" }
        return "\(count) found"
    }


    // MARK: - Body

    var body: some View {

        HStack(spacing: 0) {
            // Left chevron column — toggles replace row
            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    model.showReplace.toggle()
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(model.showReplace ? 90 : 0))
                    .animation(.spring(response: 0.22, dampingFraction: 0.82), value: model.showReplace)
                    .frame(width: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.showReplace ? "Collapse Replace" : "Expand Replace")

            Divider()
                .opacity(0.3)

            // Right content — find row + optional replace row
            VStack(alignment: .leading, spacing: 0) {
                findRow

                if model.showReplace {
                    Divider().opacity(0.3)
                    replaceRow
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: model.showReplace)
        }
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    hasNoResults ? Color.red.opacity(0.7) : Color.primary.opacity(0.12),
                    lineWidth: 0.5
                )
                .animation(.easeInOut(duration: 0.2), value: hasNoResults)
        }
        .frame(width: 420)
        .onKeyPress(.escape) {
            closeBar()
            return .handled
        }
        .onChange(of: model.focusedField) { _, field in
            focusedField = field
        }
        .onChange(of: model.isVisible) { _, visible in
            if visible { focusedField = model.focusedField }
        }
        .onChange(of: settings.findString) { _, newValue in
            if newValue.isEmpty {
                model.matchCount = nil
                model.currentMatchIndex = nil
            }
            onIncrementalSearch?()
        }
        .onChange(of: usesRegex) { onIncrementalSearch?() }
        .onChange(of: ignoresCase) { onIncrementalSearch?() }
        .onChange(of: matchesFullWord) { onIncrementalSearch?() }
        .onChange(of: findInSelection) { onIncrementalSearch?() }
        .themeAccentTint()
    }


    // MARK: - Find row

    private var findRow: some View {

        HStack(spacing: 2) {
            TextField("Find", text: $settings.findString)
                .font(.system(size: 13))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .find)
                .onSubmit { onAction(.nextMatch) }
                .padding(.horizontal, 8)
                .frame(minWidth: 0)

            // Match Case toggle (inverted: ignoresCase → !matchCase)
            iconToggle(
                image: Image(systemName: "textformat"),
                isOn: Binding(get: { !ignoresCase }, set: { ignoresCase = !$0 }),
                help: "Match Case (⌥⌘C)"
            )
            .keyboardShortcut("c", modifiers: [.option, .command])

            // Whole Word toggle
            iconToggle(
                image: Image(systemName: "textformat.abc.dottedunderline"),
                isOn: $matchesFullWord,
                help: "Match Whole Word (⌥⌘W)"
            )
            .keyboardShortcut("w", modifiers: [.option, .command])

            // Regex toggle — ".*" text label
            iconToggleText(
                label: Text(".*").font(.system(size: 11, weight: .medium, design: .monospaced)),
                isOn: $usesRegex,
                help: "Use Regular Expression (⌥⌘R)"
            )
            .keyboardShortcut("r", modifiers: [.option, .command])

            // Match count display
            if let text = countText {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(hasNoResults ? Color.red : Color.secondary)
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.15), value: countText)
            }

            Divider().frame(height: 14).opacity(0.4)

            iconButton("chevron.up", help: "Previous Match (⇧↩)") { onAction(.previousMatch) }
            iconButton("chevron.down", help: "Next Match (↩)") { onAction(.nextMatch) }

            Divider().frame(height: 14).opacity(0.4)

            // Find in Selection toggle
            iconToggle(
                image: Image(systemName: "text.line.first.and.arrowtriangle.forward"),
                isOn: $findInSelection,
                help: "Find in Selection (⌥⌘L)"
            )
            .keyboardShortcut("l", modifiers: [.option, .command])

            iconButton("xmark", help: "Close (Esc)") { closeBar() }
        }
        .padding(.vertical, 5)
        .padding(.trailing, 4)
    }


    // MARK: - Replace row

    private var replaceRow: some View {

        HStack(spacing: 2) {
            TextField("Replace", text: $settings.replacementString)
                .font(.system(size: 13))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .replace)
                .onSubmit { onAction(.replaceAndFind) }
                .padding(.horizontal, 8)
                .frame(minWidth: 0)

            replaceButton("Replace", identifier: "replace", help: "Replace Current Match (↩)") {
                onAction(.replace)
            }

            replaceButton("All", identifier: "all", help: "Replace All (⌘↩)") {
                onAction(.replaceAll)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .padding(.trailing, 4)
        }
        .padding(.vertical, 5)
    }


    // MARK: - Sub-views

    @ViewBuilder
    private func iconToggle(image: Image, isOn: Binding<Bool>, help: String) -> some View {

        Toggle(isOn: isOn) {
            image
                .font(.system(size: 11))
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .frame(width: 22, height: 22)
        .background(
            isOn.wrappedValue ? Color.accentColor.opacity(0.25) : Color.clear,
            in: RoundedRectangle(cornerRadius: 3)
        )
        .animation(.easeInOut(duration: 0.1), value: isOn.wrappedValue)
        .help(help)
    }


    @ViewBuilder
    private func iconToggleText(label: Text, isOn: Binding<Bool>, help: String) -> some View {

        Toggle(isOn: isOn) {
            label
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .frame(width: 22, height: 22)
        .background(
            isOn.wrappedValue ? Color.accentColor.opacity(0.25) : Color.clear,
            in: RoundedRectangle(cornerRadius: 3)
        )
        .animation(.easeInOut(duration: 0.1), value: isOn.wrappedValue)
        .help(help)
    }


    @ViewBuilder
    private func iconButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {

        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help(help)
    }


    @ViewBuilder
    private func replaceButton(_ title: String, identifier: String, help: String, action: @escaping () -> Void) -> some View {

        Button(title) {
            withAnimation(.spring(response: 0.12, dampingFraction: 0.7)) {
                pressedButton = identifier
            }
            action()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.12))
                withAnimation(.spring(response: 0.12, dampingFraction: 0.7)) {
                    pressedButton = nil
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
        .scaleEffect(pressedButton == identifier ? 0.97 : 1.0)
        .animation(.spring(response: 0.12, dampingFraction: 0.7), value: pressedButton)
        .help(help)
    }


    // MARK: - Actions

    private func closeBar() {
        model.isVisible = false
        onClose?()
    }
}
