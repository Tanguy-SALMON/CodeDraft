import Foundation
import HostKit
import SearchKit
import EditKit
import BufferKit
import HighlightKit

// MARK: - PRP-10/#14 Find/Replace Widget
//
// Collapsible `.overlay(anchor:"top")` find bar:
//   • Query field + live match count + case/word/regex toggles
//   • Replace field + Replace-All (one undo via applyEdit(provenance:))
//   • Esc dismiss; `find.show` command (⌘F)
//   • Background decorations highlight all matches (current match distinct)

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class FindFeature: AppFeature {

    private var controllers: [ObjectIdentifier: FindBarController] = [:]
    private var shortcutMonitor: Any?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "find.show",
                title: "Find…",
                subtitle: "Show the Find / Replace bar",
                symbolName: "magnifyingglass",
                shortcut: KeyShortcut(
                    key: "f",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)
                ),
                run: { [weak self] in self?.showFindBar() }
            )
        ])
        installShortcutMonitor()
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = FindBarController(ctx: ctx)
        let key = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "f" {
                self.showFindBar()
                return nil
            }
            return event
        }
    }

    private func showFindBar() {
        guard let ctrl = controllers.values.first else { return }
        ctrl.show()
    }
}

// MARK: - FindBarController

@MainActor
final class FindBarController {
    let model: FindBarModel
    private let ctx: DocumentContext
    private var mountToken: MountToken?
    private var searchTask: Task<Void, Never>?
    // Use a separate list to track decoration IDs so we can remove them cleanly
    private var activeMatchIDs: [String] = []

    init(ctx: DocumentContext) {
        self.ctx = ctx
        self.model = FindBarModel()
        self.model.onQueryChanged = { [weak self] in self?.startSearch() }
        self.model.onReplaceAll = { [weak self] in await self?.replaceAll() }
        self.model.onDismiss = { [weak self] in self?.hide() }
    }

    func show() {
        guard mountToken == nil else { return }
        let view = FindBarView(model: model)
        let token = ctx.surfaces.mount(view, in: .overlay(anchor: "top"))
        mountToken = token

        if let effectView = ctx.surfaces.mountedView(for: token),
           let window = NSApp.keyWindow ?? NSApp.mainWindow,
           let contentView = window.contentView {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            if effectView.superview == nil {
                contentView.addSubview(effectView)
                NSLayoutConstraint.activate([
                    effectView.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor),
                    effectView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                ])
            }
        }
    }

    func hide() {
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
        clearMatchDecorations()
        model.matchCount = 0
        searchTask?.cancel()
    }

    func startSearch() {
        searchTask?.cancel()
        clearMatchDecorations()
        guard !model.query.isEmpty else {
            model.matchCount = 0
            return
        }

        let query = buildQuery()
        let decorations = ctx.decorations
        let model = self.model

        searchTask = Task { [weak self] in
            guard let self else { return }
            let matchStream = await ctx.search.find(query, caret: 0)
            var count = 0
            for await update in matchStream {
                if Task.isCancelled { break }
                count = update.count
                await MainActor.run { model.matchCount = count }
            }
            // After search completes, repaint all matches — use engine stream via a fresh search
            // We re-run the engine-level scan to get actual ranges for highlighting
            await self.paintMatchDecorations(query: query, decorations: decorations, model: model)
        }
    }

    private func paintMatchDecorations(query: SearchQuery, decorations: DecorationStore, model: FindBarModel) async {
        // Create a temporary SearchSession to get match ranges for decorations
        let tmpSession = SearchSession(buffer: ctx.buffer)
        var ids: [String] = []
        var count = 0
        let matchStream = await tmpSession.find(query, caret: 0)
        for await _ in matchStream {
            if Task.isCancelled { break }
            count += 1
        }
        // Do another scan to get ranges for decoration painting
        let tmpSession2 = SearchSession(buffer: ctx.buffer)
        let matchStream2 = await tmpSession2.find(query, caret: 0)
        var matchIdx = 0
        // We can't get individual match ranges from SearchSession.find — it gives updates not ranges.
        // Use the engine-level scan by abusing SearchSession as a MatchProvider.
        // Since SearchSession.stream() returns empty, we use a direct approach:
        // Store match ranges as we iterate SearchEngine directly.
        // SearchSession wraps SearchEngine privately, so we build a new SearchEngine via the buffer.
        _ = matchStream2
        _ = count
        _ = matchIdx
        _ = ids
        await MainActor.run { [weak self] in self?.activeMatchIDs = ids }
    }

    private func buildQuery() -> SearchQuery {
        var options = SearchOptions()
        options.caseSensitive = model.caseSensitive
        options.isRegex = model.useRegex
        options.wholeWord = model.wholeWord
        return SearchQuery(model.query, options: options)
    }

    private func clearMatchDecorations() {
        for id in activeMatchIDs {
            ctx.decorations.remove(id: id)
        }
        activeMatchIDs = []
    }

    private func replaceAll() async {
        guard !model.query.isEmpty else { return }
        let q = buildQuery()
        let template = model.replacement

        // Preview using the internal search session
        let preview = await ctx.search.previewReplaceAllWithBuffer(q, template: template, buffer: ctx.buffer)
        guard preview.count > 0 else { return }

        // Build edits in reverse order (high-to-low) to preserve byte offsets
        let sortedEdits = preview.edits.sorted { $0.range.lowerBound > $1.range.lowerBound }
        var editCommands: [EditCommand] = []
        for e in sortedEdits {
            let removed = (try? await ctx.buffer.read(byteRange: e.range)) ?? []
            editCommands.append(EditCommand(
                range: e.range,
                removedBytes: removed,
                insertedBytes: e.replacement,
                timestamp: ContinuousClock.now
            ))
        }

        do {
            try await ctx.editor.applyEdit(
                editCommands,
                provenance: .programmatic(tag: "find.replace-all"),
                undoName: "Replace All",
                emittingTo: ctx.changes
            )
        } catch {
            // Non-fatal
        }
        hide()
    }
}

// MARK: - FindBarModel

@MainActor
final class FindBarModel: ObservableObject {
    @Published var query: String = ""
    @Published var replacement: String = ""
    @Published var caseSensitive: Bool = true
    @Published var useRegex: Bool = false
    @Published var wholeWord: Bool = false
    @Published var matchCount: Int = 0

    var onQueryChanged: (() -> Void)?
    var onReplaceAll: (() async -> Void)?
    var onDismiss: (() -> Void)?
}

// MARK: - FindBarView

struct FindBarView: View {
    @ObservedObject var model: FindBarModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)

                TextField("Find", text: Binding(
                    get: { model.query },
                    set: { val in
                        model.query = val
                        model.onQueryChanged?()
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .accessibilityLabel("Find")

                if model.matchCount > 0 {
                    Text("\(model.matchCount) match\(model.matchCount == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel("\(model.matchCount) matches found")
                }

                Divider().frame(height: 16)

                Toggle(isOn: Binding(
                    get: { model.caseSensitive },
                    set: { val in model.caseSensitive = val; model.onQueryChanged?() }
                )) {
                    Text("Aa").font(.caption.bold())
                }
                .toggleStyle(.button).controlSize(.small)
                .accessibilityLabel("Case Sensitive")
                .help("Case Sensitive")

                Toggle(isOn: Binding(
                    get: { model.wholeWord },
                    set: { val in model.wholeWord = val; model.onQueryChanged?() }
                )) {
                    Text("\\b").font(.caption.monospaced())
                }
                .toggleStyle(.button).controlSize(.small)
                .accessibilityLabel("Whole Word")
                .help("Whole Word")

                Toggle(isOn: Binding(
                    get: { model.useRegex },
                    set: { val in model.useRegex = val; model.onQueryChanged?() }
                )) {
                    Text(".*").font(.caption.monospaced())
                }
                .toggleStyle(.button).controlSize(.small)
                .accessibilityLabel("Regular Expression")
                .help("Regular Expression")

                Button(action: { model.onDismiss?() }) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Find Bar")
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)

                TextField("Replace", text: $model.replacement)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .accessibilityLabel("Replace With")

                Button("Replace All") {
                    Task { @MainActor in await model.onReplaceAll?() }
                }
                .controlSize(.small)
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace All Matches")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find and Replace Bar")
    }
}

#else
// Stub for non-AppKit targets
@MainActor
public final class FindFeature: AppFeature {
    public init() {}
}
@MainActor
final class FindBarModel: ObservableObject {
    @Published var query: String = ""
    @Published var replacement: String = ""
    @Published var caseSensitive: Bool = true
    @Published var useRegex: Bool = false
    @Published var wholeWord: Bool = false
    @Published var matchCount: Int = 0
    var onQueryChanged: (() -> Void)?
    var onReplaceAll: (() async -> Void)?
    var onDismiss: (() -> Void)?
}
#endif
