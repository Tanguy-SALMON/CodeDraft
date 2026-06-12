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

        /// Tags currently selected in the filter row; multi-select narrows (AND).
        var selectedTags: Set<DraftTag> = []

        /// All tags present across the archive, in canonical order — the filter-row chips.
        fileprivate(set) var availableTags: [DraftTag] = []


        // MARK: Private Properties

        /// Maximum number of drafts listed when the query is empty.
        private static let recentsLimit = 50

        private var searchTask: Task<Void, Never>?


        // MARK: Methods

        /// The panel's current display state, derived from input, results, and search activity.
        ///
        /// While a newer search is still in flight the previous rows stay visible
        /// (`.results`), Spotlight-style, to avoid flicker between keystrokes.
        var phase: Phase {

            let isFiltering = !self.input.isEmpty || !self.selectedTags.isEmpty
            if !self.results.isEmpty {
                return isFiltering ? .results : .recents
            }
            if self.isSearching { return .searching }
            return isFiltering ? .noResults : .emptyArchive
        }


        /// The currently selected draft, if any.
        var selectedFile: DraftManager.DraftFile? {

            self.results[id: self.selection]
        }


        /// Resets the panel to a fresh state and loads the recent drafts list.
        func activate() {

            self.input = ""
            self.results = []
            self.selection = nil
            self.selectedTags = []
            self.search()
            self.loadTags()
        }


        /// Loads the set of tags present in the archive for the filter row.
        private func loadTags() {

            Task { [weak self] in
                let tags = await DraftManager.shared.allTags()
                guard let self, !Task.isCancelled else { return }
                self.availableTags = tags
            }
        }


        /// Toggles a tag in the filter selection and re-runs the search.
        func toggleTag(_ tag: DraftTag) {

            if self.selectedTags.contains(tag) {
                self.selectedTags.remove(tag)
            } else {
                self.selectedTags.insert(tag)
            }
            self.search()
        }


        /// Schedules a (debounced) search for the current input.
        ///
        /// An empty input lists the newest drafts immediately; a query is debounced so
        /// fast typing doesn't trigger a search per keystroke. A newly scheduled search
        /// cancels the previous one, and cancelled searches never touch the state.
        func search() {

            let query = self.input
            let tags = self.selectedTags

            self.searchTask?.cancel()
            self.isSearching = true
            self.searchTask = Task { [weak self] in
                if !query.isEmpty {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                }

                let found: [DraftManager.DraftFile]
                if query.isEmpty {
                    found = Array(await DraftManager.shared.allDrafts(tags: tags).prefix(Self.recentsLimit))
                } else {
                    found = await DraftManager.shared.drafts(matching: query, tags: tags)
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

            guard
                let index = self.results.firstIndex(where: { $0.id == self.selection }),
                let next = self.results[safe: index + (down ? 1 : -1)]
            else { return false }

            self.selection = next.id
            return true
        }
    }


    // MARK: Properties

    @State var model: Model

    weak var parent: NSWindow?

    @AppStorage(.theme) private var themeName: String

    @State private var position = ScrollPosition(edge: .top)
    @Namespace private var selectionHighlight


    // MARK: Body

    var body: some View {

        VStack(spacing: 0) {
            self.searchField

            if !self.model.availableTags.isEmpty {
                self.tagFilterRow
            }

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
        // Panel height expands/collapses with a soft spring when the content area changes.
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: self.model.phase)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: self.model.results)
        .animation(.spring(response: 0.3, dampingFraction: 0.84), value: self.model.availableTags)
        .animation(.spring(response: 0.3, dampingFraction: 0.84), value: self.model.selectedTags)
        .onChange(of: self.model.input) {
            self.model.search()
        }
        .onChange(of: self.model.selection) { _, newValue in
            self.position.scrollTo(id: newValue)
        }
        // Fallback arrow-key handling for when focus leaves the search field;
        // while the field is focused, its field editor forwards the same commands.
        .onKeyPress(.upArrow) {
            self.model.moveSelection(down: false) ? .handled : .ignored
        }
        .onKeyPress(.downArrow) {
            self.model.moveSelection(down: true) ? .handled : .ignored
        }
        .frame(width: 500)
        .glassEffect(in: .rect)
        .themeAccentTint()
    }


    // MARK: Subviews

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


    /// A horizontally-scrolling row of tag chips that filter the results (multi-select narrows).
    ///
    /// Chips enter and leave with a soft scale-and-fade so archive changes never pop, and the
    /// row's horizontal edges fade out to hint quietly at overflow instead of a scroll bar.
    private var tagFilterRow: some View {

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(self.model.availableTags) { tag in
                    TagChip(tag: tag, isSelected: self.model.selectedTags.contains(tag)) {
                        self.model.toggleTag(tag)
                    }
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 2)      // headroom so the hover lift is never clipped
            .padding(.bottom, 8)
        }
        .mask {
            // Soft edge fades; narrower than the 12 pt content inset, so resting chips
            // are untouched and only overflowing content dissolves at the edges.
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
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
        .frame(maxHeight: 340)
        .fixedSize(horizontal: false, vertical: true)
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
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(self.highlighted(self.file.title, font: .body))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    // Fuzzy-match glyph: a muted `≈` tinted to the theme accent, shown only
                    // when the result was found via a non-exact signal (stem / prefix /
                    // trigram / semantic). The soft opacity transition prevents it from
                    // appearing harshly; it sits close to the title so it reads as a
                    // qualifier of the match, not a separate ornament.
                    if self.file.isFuzzyMatch {
                        Text("≈")
                            .font(.caption.weight(.light))
                            .foregroundStyle(self.accent.opacity(0.65))
                            .transition(.opacity)
                            .help(Text("Approximate match", tableName: "DraftSearch"))
                            .accessibilityLabel(Text("fuzzy match", comment: "VoiceOver label for the ≈ glyph on fuzzy search results"))
                    }

                    Spacer(minLength: 8)

                    Text(self.file.modifiedAt, format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }

                Text(self.highlighted(self.file.snippet, font: .caption))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                // Per-result tag badges (up to 3; a "+n" pill collapses any overflow).
                if !self.file.tags.isEmpty {
                    let ordered = DraftTag.allCases.filter { self.file.tags.contains($0) }
                    HStack(spacing: 4) {
                        ForEach(ordered.prefix(3)) { tag in
                            TagBadge(tag: tag)
                        }
                        if ordered.count > 3 {
                            Text(verbatim: "+\(ordered.count - 3)")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(.quinary))
                                .accessibilityLabel(Text("\(ordered.count - 3) more tags",
                                                         comment: "VoiceOver label for the overflow pill on result tag badges"))
                        }
                    }
                    .padding(.top, 2)
                }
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


// MARK: - Tag Chip (interactive filter)

/// A tappable filter chip in the panel's tag row.
///
/// Interaction language: a gentle hover lift, a press-down dip, and a smooth fill/stroke
/// crossfade into the selected state — spring-based and deliberately quiet, matching the
/// panel's selection glide. All motion collapses to plain state changes under Reduce Motion.
private struct TagChip: View {

    let tag: DraftTag
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false


    var body: some View {

        Button(action: self.action) {
            HStack(spacing: 3.5) {
                Image(systemName: self.tag.symbolName)
                    .font(.system(size: 9, weight: .semibold))
                Text(self.tag.label)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
        }
        .buttonStyle(TagChipButtonStyle(tint: self.tag.tint,
                                        isSelected: self.isSelected,
                                        isHovered: self.isHovered))
        .onHover { self.isHovered = $0 }
        .accessibilityLabel(self.tag.label)
        .accessibilityAddTraits(self.isSelected ? [.isButton, .isSelected] : .isButton)
    }
}


/// Renders a `TagChip`'s capsule across its hover / press / selection states.
///
/// A `ButtonStyle` (rather than modifiers on the label) is required to observe
/// `configuration.isPressed` for the press-down dip. The capsule fill *crossfades* between
/// state opacities of one tint instead of swapping shapes, so selecting reads as a single
/// continuous surface change; the hairline stroke dissolves as the fill takes over.
private struct TagChipButtonStyle: ButtonStyle {

    let tint: Color
    let isSelected: Bool
    let isHovered: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    func makeBody(configuration: Configuration) -> some View {

        configuration.label
            .foregroundStyle(self.isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(self.tint))
            .background {
                Capsule()
                    .fill(self.tint.opacity(self.fillOpacity(pressed: configuration.isPressed)))
                Capsule()
                    .strokeBorder(self.tint.opacity(self.isSelected ? 0 : 0.35), lineWidth: 0.5)
            }
            .contentShape(.capsule)
            .scaleEffect(self.scale(pressed: configuration.isPressed))
            .animation(.spring(response: 0.2, dampingFraction: 0.85), value: configuration.isPressed)
            .animation(.spring(response: 0.25, dampingFraction: 0.85), value: self.isHovered)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: self.isSelected)
    }


    /// The capsule fill opacity for the current interaction state (1 = solid tint when selected).
    ///
    /// An unselected press deepens *toward* the selected fill, previewing the outcome.
    private func fillOpacity(pressed: Bool) -> Double {

        switch (self.isSelected, pressed, self.isHovered) {
            case (true, true, _): 0.85
            case (true, false, _): 1
            case (false, true, _): 0.3
            case (false, false, true): 0.22
            case (false, false, false): 0.13
        }
    }


    /// A gentle lift on hover, a dip on press; identity under Reduce Motion.
    private func scale(pressed: Bool) -> Double {

        guard !self.reduceMotion else { return 1 }
        if pressed { return 0.96 }
        return self.isHovered ? 1.03 : 1
    }
}


// MARK: - Tag Badge (read-only result chip)

/// A compact, non-interactive tag badge shown beneath a result's snippet.
///
/// Deliberately quiet: small type, a translucent tint wash, and a slightly softened foreground
/// so badges read as metadata *below* the title/snippet hierarchy, never as controls — and they
/// stay legible without fighting the selection highlight behind them.
private struct TagBadge: View {

    let tag: DraftTag


    var body: some View {

        HStack(spacing: 2.5) {
            Image(systemName: self.tag.symbolName)
                .font(.system(size: 8, weight: .medium))
            Text(self.tag.label)
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundStyle(self.tag.tint.opacity(0.9))
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(Capsule().fill(self.tag.tint.opacity(0.12)))
        .accessibilityLabel(self.tag.label)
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
              isFuzzyMatch: true,
              tags: [.command, .note]),
        // Trigram hit — ≈ glyph shown; highlights matched term; badge overflow pill.
        .init(url: URL(fileURLWithPath: "/tmp/draft3.draft"),
              title: "staging url",
              snippet: "STAGING_URL=https://api.example.com/graphql",
              modifiedAt: Date(timeIntervalSinceNow: -259_200),
              matchedTerm: "building",
              isFuzzyMatch: true,
              tags: [.command, .url, .graphql, .secret]),
    ]
    model.selection = model.results.first?.id
    return DraftSearchView(model: model)
}
