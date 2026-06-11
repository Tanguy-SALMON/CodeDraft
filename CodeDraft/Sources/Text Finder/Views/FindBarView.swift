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

    /// Set to the replace-all count by the host; cleared after the toast fades.
    var replaceAllCount: Int? = nil

    // MARK: All-documents scope

    /// Total matches across all open documents (nil when scope is "This Document").
    var allDocsMatchCount: Int? = nil
    /// Number of files that contain at least one match (nil when scope is "This Document").
    var allDocsFileCount: Int? = nil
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
    @AppStorage(.findPreservesCase) private var preservesCase: Bool
    @AppStorage(.findInterpretsEscapes) private var interpretsEscapes: Bool
    @AppStorage(.findInAllDocuments) private var findInAllDocuments: Bool
    @AppStorage(.theme) private var themeName: String

    @FocusState private var focusedField: Field?

    @State private var pressedButton: String? = nil
    @State private var showFindHistory: Bool = false
    @State private var showReplaceHistory: Bool = false
    @State private var showRegexHelp: Bool = false
    @State private var showReplaceToast: Bool = false
    @State private var replaceToastCount: Int = 0
    @State private var toastTask: Task<Void, Never>?


    // MARK: - Computed helpers

    private var hasQuery: Bool { !settings.findString.isEmpty }

    private var themeAccent: Color {
        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()
        return Color(nsColor: theme.effectiveAccentColor)
    }

    private var hasNoResults: Bool {
        guard hasQuery else { return false }
        if findInAllDocuments {
            return (model.allDocsMatchCount ?? 1) == 0
        }
        return (model.matchCount ?? 1) == 0
    }

    private var countText: String? {
        guard hasQuery else { return nil }
        if findInAllDocuments {
            guard let total = model.allDocsMatchCount else { return nil }
            if total == 0 { return "No results" }
            let files = model.allDocsFileCount ?? 0
            let fileWord = files == 1 ? "file" : "files"
            return "\(total) in \(files) \(fileWord)"
        }
        guard let count = model.matchCount else { return nil }
        if count == 0 { return "No results" }
        if let idx = model.currentMatchIndex { return "\(idx) of \(count)" }
        return "\(count) found"
    }

    private var findHistory: [String] {
        Array(UserDefaults.standard[.findHistory].reversed())
    }

    private var replaceHistory: [String] {
        Array(UserDefaults.standard[.replaceHistory].reversed())
    }

    private var replaceAllTitle: String {
        if let count = model.matchCount, count > 0 { return "All (\(count))" }
        return "All"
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
            .pointerStyle(.link)
            .help(model.showReplace ? "Collapse Replace" : "Expand Replace")

            Divider()
                .opacity(0.3)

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
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay {
                    // Subtle tint over the frosted glass: mint normally, shifting to
                    // red when the query has no results. Replaces the old border.
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: hasNoResults
                                    ? [Color.red.opacity(0.22), Color.red.opacity(0.04)]
                                    : [themeAccent.opacity(0.07), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .animation(.easeInOut(duration: 0.25), value: hasNoResults)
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
                model.allDocsMatchCount = nil
                model.allDocsFileCount = nil
            }
            onIncrementalSearch?()
        }
        .onChange(of: usesRegex) { onIncrementalSearch?() }
        .onChange(of: ignoresCase) { onIncrementalSearch?() }
        .onChange(of: matchesFullWord) { onIncrementalSearch?() }
        .onChange(of: findInSelection) { _, newValue in
            // Mutual exclusivity: "find in selection" and "all documents" are incompatible.
            if newValue && findInAllDocuments {
                findInAllDocuments = false
                model.allDocsMatchCount = nil
                model.allDocsFileCount = nil
            }
            onIncrementalSearch?()
        }
        .onChange(of: findInAllDocuments) { _, newValue in
            // Mutual exclusivity: turning on all-docs clears the in-selection flag.
            if newValue && findInSelection {
                findInSelection = false
            }
            if !newValue {
                // Returning to single-doc scope — clear aggregated counts.
                model.allDocsMatchCount = nil
                model.allDocsFileCount = nil
            }
            onIncrementalSearch?()
        }
        .onChange(of: interpretsEscapes) { onIncrementalSearch?() }
        .onChange(of: model.replaceAllCount) { _, count in
            guard let count else { return }
            replaceToastCount = count
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                showReplaceToast = true
            }
            // Restart the dismiss timer; cancel any in-flight one so rapid Replace-All
            // presses don't race two toasts to clear.
            toastTask?.cancel()
            toastTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    showReplaceToast = false
                }
                try? await Task.sleep(for: .seconds(0.35))
                guard !Task.isCancelled else { return }
                model.replaceAllCount = nil
            }
        }
        .themeAccentTint()
    }


    // MARK: - Find row

    private var findRow: some View {

        HStack(spacing: 2) {

            // Find field + history affordance
            ZStack(alignment: .trailing) {
                TextField("Find", text: $settings.findString)
                    .font(.system(size: 13))
                    .textFieldStyle(.plain)
                    .focused($focusedField, equals: .find)
                    .onSubmit { onAction(.nextMatch) }
                    .padding(.horizontal, 8)
                    .padding(.trailing, findHistory.isEmpty ? 0 : 16)
                    .frame(minWidth: 0)
                    .onKeyPress(.downArrow) {
                        guard settings.findString.isEmpty, !findHistory.isEmpty else { return .ignored }
                        showFindHistory = true
                        return .handled
                    }

                if !findHistory.isEmpty {
                    historyChevron(isPresented: $showFindHistory)
                        .popover(isPresented: $showFindHistory, arrowEdge: .bottom) {
                            historyMenu(
                                items: findHistory,
                                onClear: {
                                    UserDefaults.standard[.findHistory] = []
                                    showFindHistory = false
                                },
                                onSelect: { item in
                                    settings.findString = item
                                    showFindHistory = false
                                    onIncrementalSearch?()
                                }
                            )
                        }
                }
            }

            // Match Case toggle
            iconToggle(
                isOn: Binding(get: { !ignoresCase }, set: { ignoresCase = !$0 }),
                help: "Match Case (⌥⌘C)"
            ) { Image(systemName: "textformat").font(.system(size: 11)) }
            .keyboardShortcut("c", modifiers: [.option, .command])

            // Whole Word toggle
            iconToggle(
                isOn: $matchesFullWord,
                help: "Match Whole Word (⌥⌘W)"
            ) { Image(systemName: "textformat.abc.dottedunderline").font(.system(size: 11)) }
            .keyboardShortcut("w", modifiers: [.option, .command])

            // Regex toggle
            iconToggle(
                isOn: $usesRegex,
                help: "Use Regular Expression (⌥⌘R)"
            ) { Text(".*").font(.system(size: 11, weight: .medium, design: .monospaced)) }
            .keyboardShortcut("r", modifiers: [.option, .command])

            // Interpret Escapes toggle — hidden in regex mode (regex owns its own escaping)
            if !usesRegex {
                iconToggle(
                    isOn: $interpretsEscapes,
                    help: "Interpret Escape Sequences \\n \\t \\r (⌥⌘E)"
                ) { Text("\\n").font(.system(size: 10, weight: .medium, design: .monospaced)) }
                .keyboardShortcut("e", modifiers: [.option, .command])
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            // Regex quick-reference — shown only when regex is on
            if usesRegex {
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                        showRegexHelp.toggle()
                    }
                } label: {
                    Text("?")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 22)
                        .foregroundStyle(showRegexHelp ? themeAccent : Color.secondary)
                }
                .buttonStyle(.plain)
            .pointerStyle(.link)
                .help("Regex Reference")
                .popover(isPresented: $showRegexHelp, arrowEdge: .bottom) {
                    regexReferenceView
                }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            // Count / Replace-All toast
            Group {
                if showReplaceToast {
                    Text("Replaced \(replaceToastCount)")
                        .font(.system(size: 11))
                        .foregroundStyle(themeAccent)
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .transition(.scale(scale: 0.9, anchor: .center).combined(with: .opacity))
                } else if let text = countText {
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(hasNoResults ? Color.red : Color.secondary)
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: showReplaceToast)
            .animation(.easeInOut(duration: 0.15), value: countText)

            Divider().frame(height: 14).opacity(0.4)

            iconButton("chevron.up", help: "Previous Match (⇧↩)") { onAction(.previousMatch) }
            iconButton("chevron.down", help: "Next Match (↩)") { onAction(.nextMatch) }

            Divider().frame(height: 14).opacity(0.4)

            // Find in Selection toggle
            iconToggle(
                isOn: $findInSelection,
                help: "Find in Selection (⌥⌘L)"
            ) { Image(systemName: "text.line.first.and.arrowtriangle.forward").font(.system(size: 11)) }
            .keyboardShortcut("l", modifiers: [.option, .command])

            // All Open Documents scope toggle
            scopeToggle

            iconButton("xmark", help: "Close (Esc)") { closeBar() }
        }
        .padding(.vertical, 5)
        .padding(.trailing, 4)
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: usesRegex)
    }


    // MARK: - Replace row

    private var replaceRow: some View {

        HStack(spacing: 2) {

            // Replace field + history affordance
            ZStack(alignment: .trailing) {
                TextField("Replace", text: $settings.replacementString)
                    .font(.system(size: 13))
                    .textFieldStyle(.plain)
                    .focused($focusedField, equals: .replace)
                    .onSubmit { onAction(.replaceAndFind) }
                    .padding(.horizontal, 8)
                    .padding(.trailing, replaceHistory.isEmpty ? 0 : 16)
                    .frame(minWidth: 0)
                    .onKeyPress(.downArrow) {
                        guard settings.replacementString.isEmpty, !replaceHistory.isEmpty else { return .ignored }
                        showReplaceHistory = true
                        return .handled
                    }

                if !replaceHistory.isEmpty {
                    historyChevron(isPresented: $showReplaceHistory)
                        .popover(isPresented: $showReplaceHistory, arrowEdge: .bottom) {
                            historyMenu(
                                items: replaceHistory,
                                onClear: {
                                    UserDefaults.standard[.replaceHistory] = []
                                    showReplaceHistory = false
                                },
                                onSelect: { item in
                                    settings.replacementString = item
                                    showReplaceHistory = false
                                }
                            )
                        }
                }
            }

            // Preserve Case toggle — always visible in replace row
            iconToggle(
                isOn: $preservesCase,
                help: "Preserve Case (⌥⌘P)"
            ) { Image(systemName: "textformat.alt").font(.system(size: 11)) }
            .keyboardShortcut("p", modifiers: [.option, .command])

            replaceButton("Replace", identifier: "replace", help: "Replace Current Match (↩)") {
                onAction(.replace)
            }

            replaceButton(replaceAllTitle, identifier: "all", help: "Replace All (⌘↩)") {
                onAction(.replaceAll)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .padding(.trailing, 4)
        }
        .padding(.vertical, 5)
    }


    // MARK: - Sub-views

    /// A compact two-state toggle that switches between "This Document" and "All Open Documents".
    /// It uses the same `iconToggle` visual language — accent background when active, plain otherwise.
    @ViewBuilder
    private var scopeToggle: some View {

        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                findInAllDocuments.toggle()
            }
        } label: {
            Image(systemName: findInAllDocuments ? "doc.on.doc.fill" : "doc.on.doc")
                .font(.system(size: 11))
                .foregroundStyle(findInAllDocuments ? Color.black.opacity(0.85) : Color.primary)
                .frame(width: 24, height: 22)
                .background(
                    findInAllDocuments ? themeAccent : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .animation(.easeInOut(duration: 0.1), value: findInAllDocuments)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
            .pointerStyle(.link)
        .help(findInAllDocuments ? "Searching All Open Documents — click to limit to This Document" : "Search All Open Documents (⌥⌘A)")
        .keyboardShortcut("a", modifiers: [.option, .command])
    }


    @ViewBuilder
    private func iconToggle(isOn: Binding<Bool>, help: String, @ViewBuilder label: () -> some View) -> some View {

        Toggle(isOn: isOn, label: label)
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .foregroundStyle(isOn.wrappedValue ? Color.black.opacity(0.85) : Color.primary)
            .frame(width: 24, height: 22)
            .background(
                isOn.wrappedValue ? themeAccent : Color.clear,
                in: RoundedRectangle(cornerRadius: 6)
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
            .pointerStyle(.link)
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
            .pointerStyle(.link)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(hasQuery ? themeAccent : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            (hasQuery ? themeAccent.opacity(0.15) : Color.primary.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .scaleEffect(pressedButton == identifier ? 0.97 : 1.0)
        .animation(.spring(response: 0.12, dampingFraction: 0.7), value: pressedButton)
        .help(help)
    }


    /// Subtle ▾ chevron shown at the trailing edge of a field when history is available.
    @ViewBuilder
    private func historyChevron(isPresented: Binding<Bool>) -> some View {

        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                isPresented.wrappedValue.toggle()
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(isPresented.wrappedValue ? themeAccent : Color.secondary.opacity(0.6))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
            .pointerStyle(.link)
        .padding(.trailing, 2)
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isPresented.wrappedValue)
        .help("Show Recent Searches")
    }


    /// Compact popover list of recent strings.
    @ViewBuilder
    private func historyMenu(
        items: [String],
        onClear: @escaping () -> Void,
        onSelect: @escaping (String) -> Void
    ) -> some View {

        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.prefix(12)), id: \.self) { item in
                Button {
                    onSelect(item)
                } label: {
                    Text(item)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            .pointerStyle(.link)
                .hoverHighlight(cornerRadius: 4, color: themeAccent.opacity(0.15))
            }

            Divider().padding(.vertical, 4)

            Button {
                onClear()
            } label: {
                Text("Clear Recent")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .hoverHighlight(cornerRadius: 4, color: Color.red.opacity(0.12))
        }
        .padding(.vertical, 4)
        .frame(minWidth: 200, maxWidth: 300)
    }


    /// Compact regex cheat-sheet shown when regex mode is active.
    private var regexReferenceView: some View {

        VStack(alignment: .leading, spacing: 6) {
            Text("Regex Reference")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .padding(.bottom, 2)

            regexRow("\\d \\w \\s .", "digit, word, space, any char")
            regexRow("^ $", "start / end of line")
            regexRow("* + ? {n}", "0+, 1+, 0–1, exact count")
            regexRow("(…)", "capturing group")
            regexRow("$1 $2", "back-reference in replacement")
            regexRow("(?i)", "inline case-insensitive flag")
        }
        .padding(12)
        .frame(minWidth: 230)
    }

    @ViewBuilder
    private func regexRow(_ pattern: String, _ description: String) -> some View {
        HStack(spacing: 8) {
            Text(pattern)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(themeAccent)
                .frame(width: 82, alignment: .leading)
            Text(description)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
        }
    }


    // MARK: - Actions

    private func closeBar() {
        toastTask?.cancel()
        showReplaceToast = false
        model.isVisible = false
        onClose?()
    }
}


// MARK: - Hover-highlight helper

private struct HoverHighlightModifier: ViewModifier {

    var cornerRadius: CGFloat
    var color: Color

    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isHovered ? color : Color.clear, in: RoundedRectangle(cornerRadius: cornerRadius))
            .onHover { isHovered = $0 }
            .animation(.easeInOut(duration: 0.1), value: isHovered)
    }
}

private extension View {

    func hoverHighlight(cornerRadius: CGFloat = 4, color: Color = Color.primary.opacity(0.08)) -> some View {
        modifier(HoverHighlightModifier(cornerRadius: cornerRadius, color: color))
    }
}
