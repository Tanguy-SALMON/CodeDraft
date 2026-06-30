import SwiftUI

/// View model backing the draft search panel. Owns the query, the ranked results, and the
/// keyboard selection. Ranking runs on a background queue so typing never stutters.
@MainActor
final class DraftSearchViewModel: ObservableObject {

    @Published var query: String = "" { didSet { scheduleRefresh() } }
    @Published private(set) var results: [DraftSearchEngine.Result] = []
    @Published var selection: Int = 0

    private let store: DraftStore
    private let engine = DraftSearchEngine()
    private var refreshTask: Task<Void, Never>?

    var onOpen: ((URL) -> Void)?
    var onClose: (() -> Void)?

    init(store: DraftStore) {
        self.store = store
    }

    /// Reload the archive and re-rank for the current query (called on summon).
    func reload() {
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        let q = query
        let store = self.store
        let engine = self.engine
        refreshTask = Task { [weak self] in
            let ranked = await Task.detached(priority: .userInitiated) {
                engine.search(q, in: store.list())
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    self.results = ranked
                    self.selection = min(self.selection, max(0, ranked.count - 1))
                }
            }
        }
    }

    // MARK: Keyboard intents

    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        let next = (selection + delta).clamped(to: 0...(results.count - 1))
        withAnimation(.easeOut(duration: 0.1)) { selection = next }
    }

    func activateSelection() {
        guard results.indices.contains(selection) else { return }
        let url = results[selection].record.url
        onClose?()
        onOpen?(url)
    }

    func cancel() { onClose?() }
}

/// #2/#26 The premium Spotlight-style draft search panel.
struct DraftSearchPanel: View {

    @ObservedObject var model: DraftSearchViewModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider().opacity(0.6)
            resultsList
        }
        .frame(width: 620, height: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear { fieldFocused = true; model.reload() }
    }

    // MARK: Field

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search drafts", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .regular))
                .focused($fieldFocused)
                .onSubmit { model.activateSelection() }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .animation(.easeOut(duration: 0.12), value: model.query.isEmpty)
    }

    // MARK: Results

    @ViewBuilder private var resultsList: some View {
        if model.results.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, result in
                            DraftRow(record: result.record, selected: index == model.selection)
                                .id(index)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.selection = index
                                    model.activateSelection()
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selection) { _, new in
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(new, anchor: .center) }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: model.query.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(model.query.isEmpty ? "No drafts yet" : "No matches")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }
}

/// A single result row with a muted selection highlight that animates as focus moves.
private struct DraftRow: View {
    let record: DraftRecord
    let selected: Bool

    private var displayTitle: String {
        record.title.replacingOccurrences(of: "-", with: " ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 15))
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                if !record.preview.isEmpty {
                    Text(record.preview)
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8))
                                                  : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(record.modified, format: .relative(presentation: .named))
                .font(.system(size: 11))
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.7))
                                          : AnyShapeStyle(.tertiary))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear))
        )
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
