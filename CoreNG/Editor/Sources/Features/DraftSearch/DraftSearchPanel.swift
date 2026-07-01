import HighlightKit
import HostKit
import SwiftUI

// MARK: - ThemeColor → SwiftUI Color

private extension ThemeColor {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

private extension Theme {
    /// The accent used for row highlights, the ≈ glyph, and selection: an explicit accent,
    /// else the (always-vivid) keyword colour.
    var uiAccent: Color { (accent ?? color(for: .keyword)).color }
}

// MARK: - Model

/// The mutable state and debounced pipeline behind the two-pane draft search panel.
///
/// Faithful port of the legacy `DraftSearchView.Model`, retargeted onto CoreNG's
/// `DraftSearchEngine` / `DraftStore` and the `HighlightKit` theme seam. Search runs off the
/// main thread (120 ms debounce); the preview reads off-main too (80 ms debounce, per-session
/// cache, stale-load token guard), so neither typing nor arrowing ever stutters.
@MainActor
@Observable
final class DraftSearchModel {

    /// What the area below the search field should display.
    enum Phase { case recents, results, searching, noResults, emptyArchive }

    // MARK: Public state

    var input: String = ""
    var selection: DraftSearchEngine.Result.ID?
    private(set) var results: [DraftSearchEngine.Result] = []
    private(set) var isSearching = false

    private(set) var previewText: String?
    private(set) var previewLanguage: Language?

    /// The live theme (accent + syntax colours). Retints the whole panel when it changes.
    private(set) var theme: Theme

    var onOpen: ((URL) -> Void)?
    var onClose: (() -> Void)?

    // MARK: Private

    private static let recentsLimit = 50

    private let store: DraftStore
    private let engine = DraftSearchEngine()
    private let themeProvider: ThemeProviding?

    private var searchTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var themeTask: Task<Void, Never>?
    private var previewToken = 0
    private var previewCache: [URL: String] = [:]

    init(store: DraftStore, themeProvider: ThemeProviding?) {
        self.store = store
        self.themeProvider = themeProvider
        self.theme = themeProvider?.current ?? .defaultDark
    }

    // MARK: Derived

    /// The panel's display state. While a newer search is in flight the previous rows stay
    /// visible (`.results`), Spotlight-style, to avoid flicker between keystrokes.
    var phase: Phase {
        if !results.isEmpty { return input.isEmpty ? .recents : .results }
        if isSearching { return .searching }
        return input.isEmpty ? .emptyArchive : .noResults
    }

    var selectedResult: DraftSearchEngine.Result? {
        results.first { $0.id == selection }
    }

    /// `true` when the preview pane should be visible (results exist and one is selected).
    var showPreview: Bool { !results.isEmpty && selection != nil }

    var accentColor: Color { theme.uiAccent }

    // MARK: Lifecycle

    /// Resets the panel and (re)starts the theme subscription + recents load.
    func activate() {
        input = ""
        results = []
        selection = nil
        previewText = nil
        previewLanguage = nil
        previewCache = [:]
        previewTask?.cancel()
        previewToken &+= 1
        observeTheme()
        search()
    }

    /// Tears down the async subscriptions (called when the panel closes).
    func deactivate() {
        searchTask?.cancel()
        previewTask?.cancel()
        themeTask?.cancel()
    }

    private func observeTheme() {
        guard let themeProvider else { return }
        theme = themeProvider.current
        themeTask?.cancel()
        themeTask = Task { [weak self] in
            for await next in themeProvider.changes {
                guard let self else { return }
                self.theme = next
            }
        }
    }

    // MARK: Search

    /// Schedules a (debounced) search for the current input. An empty input lists the newest
    /// drafts immediately; a query is debounced so fast typing doesn't search per keystroke.
    func search() {
        let query = input
        searchTask?.cancel()
        isSearching = true

        let store = self.store
        let engine = self.engine
        let limit = Self.recentsLimit
        searchTask = Task { [weak self] in
            if !query.isEmpty {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
            }

            let found: [DraftSearchEngine.Result] = await Task.detached(priority: .userInitiated) {
                let records = store.list()
                if query.isEmpty {
                    return Array(engine.search("", in: records).prefix(limit))
                }
                return engine.search(query, in: records)
            }.value

            guard let self, !Task.isCancelled else { return }
            self.results = found
            self.isSearching = false
            // Keep the current selection when it survives; else select the top row.
            if !found.contains(where: { $0.id == self.selection }) {
                self.selection = found.first?.id
            }
        }
    }

    /// Moves the selection to the adjacent result, wrapping at the ends.
    /// - Returns: whether a move was performed.
    @discardableResult
    func moveSelection(down: Bool) -> Bool {
        let count = results.count
        guard count > 0 else { return false }

        guard let index = results.firstIndex(where: { $0.id == selection }) else {
            selection = down ? results.first?.id : results.last?.id
            return true
        }
        let next = ((index + (down ? 1 : -1)) % count + count) % count
        selection = results[next].id
        return true
    }

    // MARK: Preview

    /// Loads the full content + language of the selected draft, debounced by 80 ms with a
    /// token guard so a stale read never lands after a newer selection.
    func loadPreview() {
        guard let result = selectedResult else {
            previewText = nil
            previewLanguage = nil
            return
        }

        previewTask?.cancel()
        previewToken &+= 1
        let token = previewToken
        let record = result.record
        let url = record.url

        // Language resolution is cheap — do it synchronously so the capsule updates instantly.
        previewLanguage = Language.forFileName(url.lastPathComponent)
            ?? Language.forExtension(url.pathExtension)

        if let cached = previewCache[url] {
            previewText = cached
            return
        }

        let store = self.store
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self, self.previewToken == token else { return }

            let content: String = await Task.detached(priority: .userInitiated) {
                store.bodyText(for: record) ?? ""
            }.value

            guard !Task.isCancelled, self.previewToken == token else { return }
            self.previewCache[url] = content
            self.previewText = content
        }
    }

    // MARK: Intents

    func activateSelection() {
        guard let result = selectedResult else { return }
        onClose?()
        onOpen?(result.record.url)
    }

    func cancel() { onClose?() }
}

// MARK: - View

/// The premium two-pane draft search "pocket": a Spotlight-style results column on the left
/// and a live, syntax-highlighted preview on the right.
struct DraftSearchView: View {

    @State var model: DraftSearchModel

    /// Called when the preview visibility flips so the window controller can spring-resize.
    var onPreviewVisibilityChange: (Bool) -> Void = { _ in }

    @FocusState private var fieldFocused: Bool
    @Namespace private var selectionNamespace

    /// Fixed width of the results column while the preview is showing (preview fills the rest).
    private static let listColumnWidth: CGFloat = 460

    var body: some View {
        HStack(spacing: 0) {
            if model.showPreview {
                searchColumn
                    .frame(width: Self.listColumnWidth)
                    .frame(maxHeight: .infinity)

                Divider()

                previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                searchColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .tint(model.accentColor)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: model.showPreview)
        .onAppear {
            fieldFocused = true
            model.activate()
        }
        .onDisappear { model.deactivate() }
        .onChange(of: model.input) { model.search() }
        // Preview loading lives at body level so it fires reliably across phase changes
        // (the in-list onChange only exists while a result list is mounted).
        .onChange(of: model.selection) { model.loadPreview() }
        .onChange(of: model.showPreview) { _, visible in onPreviewVisibilityChange(visible) }
    }

    // MARK: Search column

    @ViewBuilder private var searchColumn: some View {
        VStack(spacing: 0) {
            searchField

            switch model.phase {
            case .recents:
                resultList(header: "Recents")
            case .results:
                resultList(header: nil)
            case .searching:
                placeholderSection {
                    PlaceholderView(title: "Searching…") { ProgressView().controlSize(.small) }
                }
            case .noResults:
                placeholderSection {
                    PlaceholderView(title: "No Results",
                                    caption: "No drafts match “\(model.input)”.") {
                        Image(systemName: "magnifyingglass")
                    }
                }
            case .emptyArchive:
                placeholderSection {
                    PlaceholderView(
                        title: "No Drafts Yet",
                        caption: "Documents are archived here automatically when you close them."
                    ) {
                        Image(systemName: "tray")
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search your drafts…", text: $model.input)
                .textFieldStyle(.plain)
                .fontWeight(.light)
                .focused($fieldFocused)
                .onSubmit { model.activateSelection() }
                .accessibilityAddTraits(.isSearchField)
        }
        .font(.system(size: 20))
        .padding(12)
    }

    @ViewBuilder private func resultList(header: String?) -> some View {
        Divider().transition(.opacity)

        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if let header {
                        Text(header)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 2)
                    }
                    ForEach(model.results) { result in
                        DraftResultRow(
                            result: result,
                            query: model.input,
                            accent: model.accentColor,
                            isSelected: result.id == model.selection,
                            namespace: selectionNamespace
                        )
                        .id(result.id)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .contentShape(.rect)
                        .onTapGesture { model.selection = result.id; model.activateSelection() }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .animation(.spring(response: 0.28, dampingFraction: 0.85), value: model.results)
                .animation(.spring(response: 0.25, dampingFraction: 0.9), value: model.selection)
            }
            .onChange(of: model.selection) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.14)) { proxy.scrollTo(newValue, anchor: .center) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity.combined(with: .move(edge: .top)))

        footer
    }

    @ViewBuilder private var footer: some View {
        Divider()

        HStack(spacing: 12) {
            if model.phase == .results {
                Text("\(model.results.count) \(model.results.count == 1 ? "match" : "matches")")
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            KeyHintLabel(key: "↑↓", label: "Navigate")
            KeyHintLabel(key: "↩", label: "Open")
            KeyHintLabel(key: "esc", label: "Dismiss")
        }
        .font(.caption2)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .transition(.opacity)
    }

    @ViewBuilder private func placeholderSection(@ViewBuilder content: () -> some View) -> some View {
        Divider().transition(.opacity)
        content()
            .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Preview pane

    @ViewBuilder private var previewPane: some View {
        VStack(spacing: 0) {
            if let result = model.selectedResult {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(displayTitle(result.record.title))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let lang = model.previewLanguage, !lang.name.isEmpty {
                        Text(lang.name)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: .capsule)
                            .transition(.opacity.combined(with: .scale(scale: 0.88)))
                            .animation(.spring(response: 0.22, dampingFraction: 0.8),
                                       value: model.previewLanguage?.id)
                    }

                    ForEach(result.record.tags.prefix(3), id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(model.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(model.accentColor.opacity(0.14), in: .capsule)
                    }

                    Spacer()

                    Text(result.record.modified,
                         format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.15), value: result.id)
            }

            Divider()

            Group {
                if let text = model.previewText, !text.isEmpty {
                    DraftPreviewView(
                        content: text,
                        language: model.previewLanguage,
                        theme: model.theme,
                        matchTerm: model.selectedResult?.matchedTerm ?? nonEmptyQuery
                    )
                } else {
                    Color.clear.overlay {
                        if model.previewText == nil {
                            ProgressView().controlSize(.small).opacity(0.5)
                        }
                    }
                }
            }
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.18), value: model.previewText)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Helpers

    private var nonEmptyQuery: String? {
        model.input.isEmpty ? nil : model.input
    }

    private func displayTitle(_ slug: String) -> String {
        slug.replacingOccurrences(of: "-", with: " ")
    }
}

// MARK: - Result Row

/// A two-line result row: title (with the matched term tinted), a fuzzy `≈` glyph, a relative
/// date, and a match-centered snippet. The selection highlight glides between rows.
private struct DraftResultRow: View {

    let result: DraftSearchEngine.Result
    let query: String
    let accent: Color
    let isSelected: Bool
    let namespace: Namespace.ID

    @State private var isHovered = false

    private var displayTitle: String {
        result.record.title.replacingOccurrences(of: "-", with: " ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "doc.text")
                .font(.callout)
                .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(.tertiary))

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(highlighted(displayTitle, font: .body))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if result.isFuzzy {
                        Text("≈")
                            .font(.caption.weight(.light))
                            .foregroundStyle(accent.opacity(0.65))
                            .transition(.opacity)
                            .accessibilityLabel(Text("fuzzy match"))
                    }

                    Spacer()

                    Text(result.record.modified,
                         format: .relative(presentation: .named, unitsStyle: .narrow))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }

                if !result.snippet.isEmpty {
                    Text(highlighted(result.snippet, font: .caption))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .contentShape(.rect)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(accent.opacity(0.22))
                    .matchedGeometryEffect(id: "selection", in: namespace)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quinary)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Emphasises every occurrence of the effective term in the theme accent. Uses
    /// `matchedTerm` for fuzzy hits (so the highlighted word is actually present), else the query.
    private func highlighted(_ string: String, font: Font) -> AttributedString {
        var attributed = AttributedString(string)
        let term = (result.isFuzzy ? result.matchedTerm : nil) ?? query
        guard !term.isEmpty else { return attributed }

        var searchRange = attributed.startIndex..<attributed.endIndex
        while let range = attributed[searchRange].range(
            of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].foregroundColor = accent
            attributed[range].font = font.weight(.semibold)
            searchRange = range.upperBound..<attributed.endIndex
        }
        return attributed
    }
}

// MARK: - Placeholder

private struct PlaceholderView<Icon: View>: View {
    let title: LocalizedStringKey
    var caption: LocalizedStringKey? = nil
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(spacing: 8) {
            icon()
                .font(.system(size: 27, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
    }
}

// MARK: - Key Hint

private struct KeyHintLabel: View {
    let key: String
    let label: LocalizedStringKey

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption2.weight(.medium))
                .monospaced()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(.quinary, in: .rect(cornerRadius: 4))
            Text(label)
                .foregroundStyle(.tertiary)
        }
    }
}
