//
//  DraftSearchView.swift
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
import Defaults


// MARK: - Main View

struct DraftSearchView: View {

    // MARK: Observable Model

    /// The mutable state and debounced search pipeline for the draft search panel.
    @MainActor @Observable final class Model {

        /// What the area below the search field should display.
        enum Phase {
            case recents       // input is empty → newest drafts
            case results       // a search produced (or is refreshing) rows to show
            case searching     // a search is in flight and there is nothing to show yet
            case noResults     // a search finished without matches
            case emptyArchive  // input is empty and the archive contains no drafts
        }


        // MARK: Public Properties

        var input: String = ""

        /// The ID of the currently highlighted result row.
        var selection: DraftManager.DraftFile.ID?

        /// The rows currently displayed; assignable within this file for previews.
        fileprivate(set) var results: [DraftManager.DraftFile] = []

        private(set) var isSearching = false

        // MARK: Preview Properties

        /// Full content of the currently previewed draft, or `nil` when nothing is selected.
        private(set) var previewText: String?

        /// Display-language name for the previewed draft (e.g. "Swift", "Python"), or `nil`.
        private(set) var previewLanguage: String?


        // MARK: Private Properties

        /// Maximum number of drafts listed when the query is empty.
        private static let recentsLimit = 50

        private var searchTask: Task<Void, Never>?

        /// In-flight preview load — cancelled whenever the selection changes.
        private var previewTask: Task<Void, Never>?

        /// Monotonically increasing load token — guards against stale async results
        /// landing after a newer selection has already started loading.
        private var previewToken: Int = 0

        /// Per-session content cache: URL → full text.  Cleared on `activate()`.
        private var previewCache: [URL: String] = [:]


        // MARK: Methods

        /// The panel's current display state, derived from input, results, and search activity.
        ///
        /// While a newer search is still in flight the previous rows stay visible
        /// (`.results`), Spotlight-style, to avoid flicker between keystrokes.
        var phase: Phase {

            if !self.results.isEmpty {
                return self.input.isEmpty ? .recents : .results
            }
            if self.isSearching { return .searching }
            return self.input.isEmpty ? .emptyArchive : .noResults
        }


        /// The currently selected draft, if any.
        var selectedFile: DraftManager.DraftFile? {

            self.results[id: self.selection]
        }


        /// `true` when the preview pane should be visible (results exist and one is selected).
        var showPreview: Bool {

            !self.results.isEmpty && self.selection != nil
        }


        /// Resets the panel to a fresh state and loads the recent drafts list.
        func activate() {

            self.input = ""
            self.results = []
            self.selection = nil
            self.previewText = nil
            self.previewLanguage = nil
            self.previewCache = [:]
            self.previewTask?.cancel()
            self.previewToken &+= 1
            self.search()
        }


        /// Schedules a (debounced) search for the current input.
        ///
        /// An empty input lists the newest drafts immediately; a query is debounced so
        /// fast typing doesn't trigger a search per keystroke. A newly scheduled search
        /// cancels the previous one, and cancelled searches never touch the state.
        func search() {

            let query = self.input

            self.searchTask?.cancel()
            self.isSearching = true
            self.searchTask = Task { [weak self] in
                if !query.isEmpty {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                }

                let found: [DraftManager.DraftFile]
                if query.isEmpty {
                    found = Array(await DraftManager.shared.allDrafts().prefix(Self.recentsLimit))
                } else {
                    found = await DraftManager.shared.drafts(matching: query)
                }

                guard let self, !Task.isCancelled else { return }

                self.results = found
                self.isSearching = false
                // Keep the current selection when it survives into the new results.
                if !found.contains(where: { $0.id == self.selection }) {
                    self.selection = found.first?.id
                }
            }
        }


        /// Moves the selection to the adjacent result.
        ///
        /// - Parameter down: `true` to move down, `false` to move up.
        /// - Returns: Whether the move was performed.
        func moveSelection(down: Bool) -> Bool {

            let count = self.results.count
            guard count > 0 else { return false }

            // No current selection yet (e.g. the very first arrow press): start at the top
            // when going down, the bottom when going up.
            guard let index = self.results.firstIndex(where: { $0.id == self.selection }) else {
                self.selection = down ? self.results.first?.id : self.results.last?.id
                return true
            }

            // Wrap around the ends so you can cycle through every draft with one key.
            let next = ((index + (down ? 1 : -1)) % count + count) % count
            self.selection = self.results[next].id
            return true
        }


        /// Loads the full content and language of the currently selected draft, debounced by 80 ms.
        ///
        /// Guards against out-of-order results: if the selection changes again before the
        /// 80 ms fires, the stale load is cancelled and only the latest one lands.
        func loadPreview() {

            guard let file = self.selectedFile else {
                self.previewText = nil
                self.previewLanguage = nil
                return
            }

            self.previewTask?.cancel()
            self.previewToken &+= 1
            let token = self.previewToken
            let url = file.url

            // If the content is already cached, update synchronously (no debounce needed).
            if let cached = self.previewCache[url] {
                self.previewText = cached
                self.previewLanguage = DraftLanguageGuesser.guess(content: cached)
                return
            }

            self.previewTask = Task { [weak self] in
                // Debounce: skip the file read while the user is still arrowing.
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self, self.previewToken == token else { return }

                let content: String = await Task.detached(priority: .userInitiated) {
                    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                }.value

                guard !Task.isCancelled, self.previewToken == token else { return }

                self.previewCache[url] = content
                self.previewText = content
                self.previewLanguage = DraftLanguageGuesser.guess(content: content)
            }
        }
    }


    // MARK: Properties

    @State var model: Model

    weak var parent: NSWindow?

    @AppStorage(.theme) private var themeName: String

    @State private var position = ScrollPosition(edge: .top)
    @Namespace private var selectionHighlight

    /// Fixed width of the results column once the preview pane is showing (the preview pane fills
    /// the remaining window width). The window size itself is owned by `DraftSearchWindowController`.
    private static let listColumnWidth: CGFloat = 460


    // MARK: Body

    var body: some View {

        HStack(spacing: 0) {

            // ── Left column: search field + results list ──────────────────────
            // Fixed width beside the preview; fills the whole window when there's no preview.
            if self.model.showPreview {
                self.searchColumn
                    .frame(width: Self.listColumnWidth)
                    .frame(maxHeight: .infinity)

                Divider()

                // ── Right column: live preview pane (fills the rest of the window) ──
                self.previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                self.searchColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // The SwiftUI content fills the window; the window size is driven explicitly by the
        // window controller (compact when search-only, large while previewing).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Preview pane slides in/out as results appear or disappear.
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: self.model.showPreview)
        .onChange(of: self.model.input) {
            self.model.search()
        }
        .onChange(of: self.model.selection) { _, newValue in
            self.position.scrollTo(id: newValue)
            self.model.loadPreview()
        }
        // Fallback arrow-key handling for when focus leaves the search field;
        // while the field is focused, its field editor forwards the same commands.
        .onKeyPress(.upArrow) {
            self.model.moveSelection(down: false) ? .handled : .ignored
        }
        .onKeyPress(.downArrow) {
            self.model.moveSelection(down: true) ? .handled : .ignored
        }
        .glassEffect(in: .rect)
        .themeAccentTint()
    }


    // MARK: Subviews

    /// The left column: the search field above the results list / placeholder for the current phase.
    @ViewBuilder private var searchColumn: some View {

        VStack(spacing: 0) {
            self.searchField

            switch self.model.phase {
                case .recents:
                    self.resultList(header: String(localized: "Recents", table: "DraftSearch"))
                case .results:
                    self.resultList(header: nil)
                case .searching:
                    self.placeholderSection {
                        DraftPlaceholderView(title: Text("Searching…", tableName: "DraftSearch")) {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                case .noResults:
                    self.placeholderSection {
                        DraftPlaceholderView(
                            title: Text("No Results", tableName: "DraftSearch"),
                            caption: Text("No drafts match “\(self.model.input)”.", tableName: "DraftSearch")
                        ) {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                case .emptyArchive:
                    self.placeholderSection {
                        DraftPlaceholderView(
                            title: Text("No Drafts Yet", tableName: "DraftSearch"),
                            caption: Text("Documents are archived here automatically when you close them.",
                                          tableName: "DraftSearch")
                        ) {
                            Image(systemName: "tray")
                        }
                    }
            }
        }
    }


    /// The Spotlight-style query field row.
    private var searchField: some View {

        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "doc.text.magnifyingglass")
                .foregroundStyle(.secondary)
            WindowDraggableTextField(
                String(localized: "Search your drafts…", table: "DraftSearch"),
                text: $model.input
            )
            .onSubmit(self.open)
            .onMoveUp { self.model.moveSelection(down: false) }
            .onMoveDown { self.model.moveSelection(down: true) }
            .fontWeight(.light)
            .textFieldStyle(.plain)
            .accessibilityAddTraits(.isSearchField)
        }
        .font(.system(size: 20))
        .padding(12)
    }


    /// The scrolling result list, optionally headed by a section label, plus the hint footer.
    @ViewBuilder private func resultList(header: String?) -> some View {

        Divider()
            .transition(.opacity)

        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 6) {
                if let header {
                    Text(header)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                }
                ForEach(self.model.results) { file in
                    DraftResultRow(
                        file: file,
                        query: self.model.input,
                        accent: self.themeAccent,
                        isSelected: file.id == self.model.selection,
                        namespace: self.selectionHighlight
                    )
                    .id(file.id)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .onMouseDown {
                        self.model.selection = file.id
                    } onMouseUp: { translation in
                        if translation == .zero {
                            self.open()
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .animation(.spring(response: 0.28, dampingFraction: 0.85), value: self.model.results)
            // Drives the matched-geometry slide of the selection highlight between rows.
            .animation(.spring(response: 0.25, dampingFraction: 0.9), value: self.model.selection)
        }
        .scrollPosition($position)
        .contentMargins(.vertical, 10, for: .scrollContent)
        // Fill the column height (the list scrolls); the window size is fixed by the controller.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity.combined(with: .move(edge: .top)))

        self.footer
    }


    /// A slim bar with the match count and muted key hints.
    @ViewBuilder private var footer: some View {

        Divider()

        HStack(spacing: 12) {
            if self.model.phase == .results {
                Text("^[\(self.model.results.count) match](inflect: true)", tableName: "DraftSearch")
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            Spacer()

            KeyHintLabel(key: "↑↓", label: Text("Navigate", tableName: "DraftSearch"))
            KeyHintLabel(key: "↩", label: Text("Open", tableName: "DraftSearch"))
            KeyHintLabel(key: "esc", label: Text("Dismiss", tableName: "DraftSearch"))
        }
        .font(.caption2)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .transition(.opacity)
    }


    /// Wraps a placeholder in the panel's content area, below the section divider.
    @ViewBuilder private func placeholderSection(@ViewBuilder content: () -> some View) -> some View {

        Divider()
            .transition(.opacity)

        content()
            .transition(.opacity.combined(with: .move(edge: .top)))
    }


    // MARK: Private Methods

    /// The accent color of the currently active theme.
    private var themeAccent: Color {

        let theme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()

        return Color(nsColor: theme.effectiveAccentColor)
    }


    /// The live preview pane shown on the right when a draft is selected.
    ///
    /// Shows a header (title, language chip, date) above the syntax-highlighted content.
    /// The content fades in/out smoothly when the previewed draft changes.
    @ViewBuilder private var previewPane: some View {

        let resolvedTheme = (try? ThemeManager.shared.setting(name: self.themeName)) ?? Theme()

        VStack(spacing: 0) {

            // ── Header ────────────────────────────────────────────────────────
            if let file = self.model.selectedFile {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(file.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let lang = self.model.previewLanguage {
                        Text(lang)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: .capsule)
                            .transition(.opacity.combined(with: .scale(scale: 0.88)))
                            .animation(.spring(response: 0.22, dampingFraction: 0.8),
                                       value: self.model.previewLanguage)
                    }

                    Spacer()

                    Text(file.modifiedAt, format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.15), value: file.id)
            }

            Divider()

            // ── Body ──────────────────────────────────────────────────────────
            Group {
                if let text = self.model.previewText, !text.isEmpty {
                    DraftPreviewPane(
                        content: text,
                        languageName: self.model.previewLanguage,
                        theme: resolvedTheme
                    )
                } else {
                    // Loading or empty state: subtle placeholder.
                    Color.clear
                        .overlay {
                            if self.model.previewText == nil {
                                ProgressView()
                                    .controlSize(.small)
                                    .opacity(0.5)
                            }
                        }
                }
            }
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.18), value: self.model.previewText)
        }
        .frame(maxHeight: .infinity)
    }


    /// Opens the currently selected draft and closes the panel.
    private func open() {

        guard let file = self.model.selectedFile else { return }

        // Close the panel first so the opened document window becomes key correctly.
        self.parent?.close()

        NSDocumentController.shared.openDocument(withContentsOf: file.url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }
}


// MARK: - Result Row

/// A two-line row displaying a single draft search result with the query highlighted.
private struct DraftResultRow: View {

    let file: DraftManager.DraftFile
    let query: String
    let accent: Color
    let isSelected: Bool
    let namespace: Namespace.ID

    @State private var isHovered = false


    var body: some View {

        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "doc.text")
                .font(.callout)
                .foregroundStyle(self.isSelected ? AnyShapeStyle(self.accent) : AnyShapeStyle(.tertiary))

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(self.highlighted(self.file.title, font: .body))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    // Fuzzy-match glyph: a muted `≈` tinted to the theme accent, shown only
                    // when the result was found via a non-exact signal (stem / prefix / trigram).
                    // The soft opacity transition prevents it from appearing harshly.
                    if self.file.isFuzzyMatch {
                        Text("≈")
                            .font(.caption.weight(.light))
                            .foregroundStyle(self.accent.opacity(0.65))
                            .transition(.opacity)
                            .accessibilityLabel(Text("fuzzy match", comment: "VoiceOver label for the ≈ glyph on fuzzy search results"))
                    }

                    Spacer()

                    Text(self.file.modifiedAt, format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }

                Text(self.highlighted(self.file.snippet, font: .caption))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .contentShape(.rect)
        .background {
            if self.isSelected {
                // Matched geometry makes the highlight glide between rows as the selection moves.
                RoundedRectangle(cornerRadius: 6)
                    .fill(self.accent.opacity(0.22))
                    .matchedGeometryEffect(id: "selection", in: self.namespace)
            } else if self.isHovered {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quinary)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: self.isHovered)
        .onHover { self.isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(self.isSelected ? [.isButton, .isSelected] : .isButton)
    }


    /// Returns `string` with every occurrence of the effective highlight term emphasized in
    /// the theme accent.
    ///
    /// For exact/phrase matches the raw `query` is highlighted (preserving today's behavior).
    /// For fuzzy matches `file.matchedTerm` is used instead, so the user sees *why* the row
    /// matched — e.g. `build` highlighted when they typed `built`.
    private func highlighted(_ string: String, font: Font) -> AttributedString {

        var attributed = AttributedString(string)

        // Use matchedTerm for fuzzy hits so the highlighted word is actually in the string;
        // fall back to the raw query for exact/phrase matches.
        let term = (self.file.isFuzzyMatch ? self.file.matchedTerm : nil) ?? self.query
        guard !term.isEmpty else { return attributed }

        var searchRange = attributed.startIndex..<attributed.endIndex
        while let range = attributed[searchRange].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].foregroundColor = self.accent
            attributed[range].font = font.weight(.semibold)
            searchRange = range.upperBound..<attributed.endIndex
        }

        return attributed
    }
}


// MARK: - Placeholder

/// A compact placeholder for the panel's loading, no-result, and empty-archive states.
private struct DraftPlaceholderView<Icon: View>: View {

    private let title: Text
    private let caption: Text?
    private let icon: Icon


    init(title: Text, caption: Text? = nil, @ViewBuilder icon: () -> Icon) {

        self.title = title
        self.caption = caption
        self.icon = icon()
    }


    var body: some View {

        VStack(spacing: 8) {
            self.icon
                .font(.system(size: 27, weight: .light))
                .foregroundStyle(.tertiary)

            self.title
                .font(.callout)
                .foregroundStyle(.secondary)

            if let caption {
                caption
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
    }
}


// MARK: - Key Hint

/// A muted "key cap + label" pairing for the footer hint bar.
private struct KeyHintLabel: View {

    let key: String
    let label: Text


    var body: some View {

        HStack(spacing: 4) {
            Text(self.key)
                .font(.caption2.weight(.medium))
                .monospaced()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(.quinary, in: .rect(cornerRadius: 4))

            self.label
                .foregroundStyle(.tertiary)
        }
    }
}


// MARK: - View Extension (mouse events)

private extension View {

    /// Adds simultaneous mouse-down and mouse-up handlers to the view.
    ///
    /// - Parameters:
    ///   - onMouseDown: Called when the drag gesture recognises a press.
    ///   - onMouseUp:   Called when the drag gesture ends, passing the translation.
    func onMouseDown(
        _ onMouseDown: @escaping () -> Void,
        onMouseUp: @escaping (_ translation: CGSize) -> Void = { _ in }
    ) -> some View {

        self.simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in onMouseDown() }
                .onEnded { onMouseUp($0.translation) }
        )
    }
}


// MARK: - Previews

#Preview("Draft Search — Empty Archive") {
    DraftSearchView(model: .init())
}

#Preview("Draft Search — No Results") {
    let model = DraftSearchView.Model()
    model.input = "zzz"
    return DraftSearchView(model: model)
}

#Preview("Draft Search — Results") {
    let model = DraftSearchView.Model()
    model.input = "built"
    model.results = [
        // Exact/phrase hit — no ≈ glyph.
        .init(url: URL(fileURLWithPath: "/tmp/draft1.draft"),
              title: "build setup",
              snippet: "built the app first, then launched the debugger",
              modifiedAt: Date(timeIntervalSinceNow: -7_200),
              matchedTerm: nil,
              isFuzzyMatch: false),
        // Stem hit — ≈ glyph shown; snippet re-centered on the matched draft token `build`.
        .init(url: URL(fileURLWithPath: "/tmp/draft2.draft"),
              title: "dev notes",
              snippet: "…run build_app.sh before opening Xcode…",
              modifiedAt: Date(timeIntervalSinceNow: -86_400),
              matchedTerm: "build",
              isFuzzyMatch: true),
        // Trigram hit — ≈ glyph shown; highlights matched term.
        .init(url: URL(fileURLWithPath: "/tmp/draft3.draft"),
              title: "staging url",
              snippet: "STAGING_URL=https://api.example.com/graphql",
              modifiedAt: Date(timeIntervalSinceNow: -259_200),
              matchedTerm: "building",
              isFuzzyMatch: true),
    ]
    model.selection = model.results.first?.id
    return DraftSearchView(model: model)
}
