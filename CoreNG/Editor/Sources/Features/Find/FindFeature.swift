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

    // Ordered (newest last): every buildUI creates a fresh DocumentContext, and a window can be
    // rebuilt in place (untitled → file open), so several controllers may point at one window.
    // ⌘F must resolve to the KEY window's NEWEST controller — a Dictionary's `values.first` is
    // arbitrary and routinely picked a stale controller bound to a dead buffer (search always 0).
    private var controllers: [(key: ObjectIdentifier, ctrl: FindBarController)] = []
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
        controllers.append((key: key, ctrl: ctrl))

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeAll { $0.key == key }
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
        // Newest controller attached to the key window; fall back to the newest overall.
        let keyWin = NSApp.keyWindow ?? NSApp.mainWindow
        let ctrl = controllers.last(where: { $0.ctrl.hostWindow != nil && $0.ctrl.hostWindow === keyWin })?.ctrl
            ?? controllers.last?.ctrl
        ctrl?.show()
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
    // Byte range captured when "in selection" is enabled; scopes the search.
    private var inSelectionScope: Range<Int>?

    /// The window this controller's document lives in — resolved through the overlay seam so the
    /// find bar always mounts into (and ⌘F routes to) its OWN window, never a random key window.
    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }

    init(ctx: DocumentContext) {
        self.ctx = ctx
        self.model = FindBarModel()
        self.model.onQueryChanged = { [weak self] in self?.startSearch() }
        self.model.onReplaceAll = { [weak self] in await self?.replaceAll() }
        self.model.onDismiss = { [weak self] in self?.hide() }
        self.model.onNext = { [weak self] in self?.step(forward: true) }
        self.model.onPrev = { [weak self] in self?.step(forward: false) }
        self.model.onReplace = { [weak self] in await self?.replaceCurrent(thenFindNext: false) }
        self.model.onReplaceAndFind = { [weak self] in await self?.replaceCurrent(thenFindNext: true) }
    }

    func show() {
        if mountToken == nil {
            mountBar()
        }
        // VS Code-style: seed the query from the current selection and immediately search +
        // jump to the first match. If nothing is selected, keep whatever query is already there.
        seedFromSelectionAndSearch()
    }

    /// If the editor has a (single-line) selection, put it in the find field, run the search, and
    /// jump to the first occurrence.
    private func seedFromSelectionAndSearch() {
        guard let sel = ctx.surfaces.editorSelectedText?(),
              !sel.isEmpty, !sel.contains("\n") else { return }
        model.query = sel
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            await self?.runSearch(current: nil)
            self?.step(forward: true)
        }
    }

    private func mountBar() {
        let view = FindBarView(model: model)
        let token = ctx.surfaces.mount(view, in: .overlay(anchor: "top"))
        mountToken = token

        if let effectView = ctx.surfaces.mountedView(for: token),
           let window = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow,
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
        // Capture the in-selection scope once when enabled (the live selection changes as we
        // step through matches, so we can't re-read it each search).
        if model.inSelection {
            if inSelectionScope == nil { inSelectionScope = ctx.surfaces.editorSelectedByteRange?() }
        } else {
            inSelectionScope = nil
        }
        searchTask = Task { [weak self] in await self?.runSearch(current: nil) }
    }

    /// Run the query on ctx.search, publish the count, and paint all matches (emphasising
    /// `current` if given). Shared by live search and post-replace re-search.
    private func runSearch(current: Int?) async {
        guard !model.query.isEmpty else {
            await MainActor.run { model.matchCount = 0 }
            return
        }
        let query = buildQuery()
        let matchStream = await ctx.search.find(query, caret: 0)
        var count = 0
        for await update in matchStream {
            if Task.isCancelled { break }
            count = update.count
            await MainActor.run { [weak self] in self?.model.matchCount = count }
        }
        if Task.isCancelled { return }
        let ranges = await ctx.search.allMatchRanges()
        await MainActor.run { [weak self] in
            self?.ctx.surfaces.setSearchHighlights?(ranges, current)
            self?.ctx.surfaces.setSearchMarkers?(ranges, current)
        }
    }

    private func buildQuery() -> SearchQuery {
        var options = SearchOptions()
        options.caseSensitive = model.caseSensitive
        options.isRegex = model.useRegex
        options.wholeWord = model.wholeWord
        options.preserveCase = model.preserveCase
        options.scope = model.inSelection ? inSelectionScope : nil
        return SearchQuery(model.query, options: options)
    }

    private func clearMatchDecorations() {
        ctx.surfaces.clearSearchHighlights?()
        ctx.surfaces.clearSearchMarkers?()
        activeMatchIDs = []
    }

    /// Move to the next/previous match: advance the shared cursor, then select+scroll to it and
    /// re-paint highlights with the current match emphasised.
    private func step(forward: Bool) {
        guard model.matchCount > 0 else { return }
        Task { [weak self] in
            guard let self else { return }
            let sel = forward ? await ctx.search.next() : await ctx.search.previous()
            guard let sel else { return }
            let idx = await ctx.search.currentIndex()
            let ranges = await ctx.search.allMatchRanges()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.ctx.surfaces.scrollToByteRange?(sel.range)
                self.ctx.surfaces.setSearchHighlights?(ranges, idx)
                self.ctx.surfaces.setSearchMarkers?(ranges, idx)
            }
        }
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

    /// Replace the current match (the one from the last next/prev), then re-search so the editor
    /// reflects the shifted offsets. With `thenFindNext`, advance to the following match.
    private func replaceCurrent(thenFindNext: Bool) async {
        guard !model.query.isEmpty else { return }
        // No current match yet → treat Replace as "find the first match".
        guard let match = await ctx.search.currentMatch() else {
            await runSearch(current: nil)
            step(forward: true)
            return
        }
        let q = buildQuery()
        let rep = await ctx.search.replacementBytes(for: match, template: model.replacement,
                                                    isRegex: q.options.isRegex,
                                                    preserveCase: model.preserveCase, buffer: ctx.buffer)
        let removed = (try? await ctx.buffer.read(byteRange: match.range)) ?? []
        let cmd = EditCommand(range: match.range, removedBytes: removed,
                              insertedBytes: rep, timestamp: ContinuousClock.now)
        do {
            try await ctx.editor.applyEdit([cmd],
                                           provenance: .programmatic(tag: "find.replace"),
                                           undoName: "Replace",
                                           emittingTo: ctx.changes)
        } catch { return }
        // Buffer offsets shifted — re-scan, then optionally advance.
        await runSearch(current: nil)
        if thenFindNext { step(forward: true) }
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
    @Published var inSelection: Bool = false
    @Published var preserveCase: Bool = false
    @Published var matchCount: Int = 0

    var onQueryChanged: (() -> Void)?
    var onReplaceAll: (() async -> Void)?
    var onReplace: (() async -> Void)?
    var onReplaceAndFind: (() async -> Void)?
    var onDismiss: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?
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
                .onSubmit { model.onNext?() }

                if model.matchCount > 0 {
                    Text("\(model.matchCount) match\(model.matchCount == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel("\(model.matchCount) matches found")
                }

                Button(action: { model.onPrev?() }) {
                    Image(systemName: "chevron.up").imageScale(.small)
                }
                .buttonStyle(.plain).disabled(model.matchCount == 0)
                .accessibilityLabel("Previous Match").help("Previous Match (⇧⏎)")

                Button(action: { model.onNext?() }) {
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .buttonStyle(.plain).disabled(model.matchCount == 0)
                .accessibilityLabel("Next Match").help("Next Match (⏎)")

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

                Toggle(isOn: Binding(
                    get: { model.inSelection },
                    set: { val in model.inSelection = val; model.onQueryChanged?() }
                )) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward").imageScale(.small)
                }
                .toggleStyle(.button).controlSize(.small)
                .accessibilityLabel("Find in Selection")
                .help("Find in Selection")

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

                Toggle(isOn: $model.preserveCase) {
                    Text("Aa").font(.caption).italic()
                }
                .toggleStyle(.button).controlSize(.small)
                .accessibilityLabel("Preserve Case")
                .help("Preserve Case (foo→bar, Foo→Bar, FOO→BAR)")

                Button("Replace") {
                    Task { @MainActor in await model.onReplace?() }
                }
                .controlSize(.small)
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace Current Match")
                .help("Replace")

                Button("Replace & Find") {
                    Task { @MainActor in await model.onReplaceAndFind?() }
                }
                .controlSize(.small)
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace and Find Next")
                .help("Replace & Find Next")

                Button("All") {
                    Task { @MainActor in await model.onReplaceAll?() }
                }
                .controlSize(.small)
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace All Matches")
                .help("Replace All")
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
    @Published var inSelection: Bool = false
    @Published var preserveCase: Bool = false
    var onQueryChanged: (() -> Void)?
    var onReplaceAll: (() async -> Void)?
    var onReplace: (() async -> Void)?
    var onReplaceAndFind: (() async -> Void)?
    var onDismiss: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?
}
#endif
