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
                subtitle: "Show the Find bar",
                symbolName: "magnifyingglass",
                shortcut: KeyShortcut(
                    key: "f",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)
                ),
                run: { [weak self] in self?.showFindBar(replace: false) }
            ),
            Command(
                id: "find.replace",
                title: "Find & Replace…",
                subtitle: "Show the Find bar with the Replace row",
                symbolName: "arrow.2.squarepath",
                shortcut: KeyShortcut(
                    key: "r",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)
                ),
                run: { [weak self] in self?.showFindBar(replace: true) }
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
            let char = event.charactersIgnoringModifiers?.lowercased()
            if flags == [.command] {
                switch char {
                case "f": self.showFindBar(replace: false); return nil
                case "r": self.showFindBar(replace: true); return nil
                // ⌘G — next match; only consumed when the bar is up with results.
                case "g": return self.stepFront(forward: true) ? nil : event
                default: return event
                }
            }
            // ⇧⌘G — previous match.
            if flags == [.command, .shift], char == "g" {
                return self.stepFront(forward: false) ? nil : event
            }
            return event
        }
    }

    /// The newest controller on the key window (fall back to the newest overall).
    private func frontController() -> FindBarController? { controllers.frontController() }

    private func showFindBar(replace: Bool) {
        frontController()?.show(replace: replace)
    }

    /// ⌘G / ⇧⌘G: step the front bar if it's showing with matches. Returns whether it acted, so
    /// the monitor only swallows the key when it did something (otherwise the event passes through).
    private func stepFront(forward: Bool) -> Bool {
        frontController()?.stepIfActive(forward: forward) ?? false
    }
}

// MARK: - FindBarController

@MainActor
final class FindBarController {
    let model: FindBarModel
    private let ctx: DocumentContext
    private var mountToken: MountToken?
    private var topConstraint: NSLayoutConstraint?   // drives the slide-down/up entrance/exit
    private var frameObserver: NSObjectProtocol?     // bar height → editor top inset, live
    private var searchTask: Task<Void, Never>?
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

    /// ⌘G / ⇧⌘G entry point: advance to the next/previous match, but only while the bar is up
    /// with matches. Returns whether it acted so the shortcut monitor can pass unhandled keys on.
    func stepIfActive(forward: Bool) -> Bool {
        guard mountToken != nil, model.matchCount > 0 else { return false }
        step(forward: forward)
        return true
    }

    /// `replace: true` (⌘R) opens with the Replace row expanded; `false` (⌘F) collapses it.
    func show(replace: Bool = false) {
        if mountToken == nil {
            mountBar()
            model.showReplace = replace   // first open: no row animation, just the bar slide
        } else {
            withAnimation(.easeOut(duration: 0.18)) { model.showReplace = replace }
        }
        // VS Code-style: seed the query from the current selection and immediately search +
        // jump to the first match. If nothing is selected, keep whatever query is already there.
        seedFromSelectionAndSearch()
    }

    /// Seed the find field, run the search, and jump to the first occurrence. Preference order:
    /// 1. A single-line editor selection, if one exists.
    /// 2. Otherwise, the general pasteboard's string content (VS Code-style clipboard seeding).
    /// If neither yields a usable string, leave the existing query untouched.
    private func seedFromSelectionAndSearch() {
        let seed: String
        if let sel = ctx.surfaces.editorSelectedText?(), !sel.isEmpty, !sel.contains("\n") {
            seed = sel
        } else if let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty {
            seed = clip
        } else {
            return
        }
        model.query = seed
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

        // Pin to the EDITOR PANE, not the window content view — a window-wide bar overflows the
        // folder-navigator column on the left. The pane seam covers just the text/hex area.
        let pane = ctx.surfaces.editorPaneOverlay?()
        let host: NSView? = pane ?? (hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow)?.contentView
        if let effectView = ctx.surfaces.mountedView(for: token), let host {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            if effectView.superview == nil {
                host.addSubview(effectView)
                // Muted slide-down entrance: start tucked 14 pt above the pane edge (the mount's
                // own fade runs concurrently), then ease the constraint to 0.
                let top = effectView.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor,
                                                          constant: -14)
                topConstraint = top
                NSLayoutConstraint.activate([
                    top,
                    effectView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    effectView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                ])
                host.layoutSubtreeIfNeeded()
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    top.constant = 0
                } else {
                    NSAnimationContext.runAnimationGroup { anim in
                        anim.duration = 0.22
                        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        anim.allowsImplicitAnimation = true
                        top.animator().constant = 0
                        host.layoutSubtreeIfNeeded()
                    }
                }

                // The bar overlays the editor's top — inset the scroll view by the bar's height
                // so line 1 scrolls BELOW the bar, never hides under it. Tracked live: the height
                // changes when the Replace row discloses/collapses.
                effectView.postsFrameChangedNotifications = true
                frameObserver = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: effectView, queue: .main
                ) { [weak self, weak effectView] _ in
                    MainActor.assumeIsolated {
                        guard let self, let effectView else { return }
                        self.ctx.surfaces.setEditorTopInset?(effectView.frame.height)
                    }
                }
                ctx.surfaces.setEditorTopInset?(effectView.frame.height)
            }
        }
    }

    func hide() {
        if let token = mountToken {
            // Muted slide-up exit alongside the unmount fade.
            if let top = topConstraint, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { anim in
                    anim.duration = 0.15
                    anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    anim.allowsImplicitAnimation = true
                    top.animator().constant = -14
                    top.firstItem.flatMap { ($0 as? NSView)?.superview?.layoutSubtreeIfNeeded() }
                }
            }
            topConstraint = nil
            if let obs = frameObserver { NotificationCenter.default.removeObserver(obs) }
            frameObserver = nil
            ctx.surfaces.setEditorTopInset?(0)
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
        clearMatchDecorations()
        model.matchCount = 0
        model.currentIndex = nil
        ctx.surfaces.setSearchStatus?(nil)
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
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.model.matchCount = 0
                self.model.currentIndex = nil
                self.ctx.surfaces.setSearchStatus?(nil)
            }
            return
        }
        let query = buildQuery()
        let t0 = ContinuousClock.now
        let matchStream = await ctx.search.find(query, caret: 0)
        var count = 0
        for await update in matchStream {
            if Task.isCancelled { break }
            count = update.count
            await MainActor.run { [weak self] in self?.model.matchCount = count }
        }
        lastSearchDuration = ContinuousClock.now - t0
        if Task.isCancelled { return }
        let ranges = await ctx.search.allMatchRanges()
        await MainActor.run { [weak self] in
            self?.model.currentIndex = current
            self?.ctx.surfaces.setSearchHighlights?(ranges, current)
            self?.ctx.surfaces.setSearchMarkers?(ranges, current)
        }
        let curRange: Range<Int>? = current.flatMap { $0 < ranges.count ? ranges[$0] : nil }
        await publishStatus(count: count, idx: current, range: curRange)
    }

    private var lastSearchDuration: Duration?

    /// Compose "12 of 288 · Ln 907, Col 42 · 4 ms" for the status island; nil clears it.
    private func publishStatus(count: Int, idx: Int?, range: Range<Int>?) async {
        guard count > 0 else {
            await MainActor.run { [weak self] in self?.ctx.surfaces.setSearchStatus?(nil) }
            return
        }
        var parts: [String] = []
        if let idx {
            parts.append("\(idx + 1) of \(count)")
        } else {
            parts.append("\(count) match\(count == 1 ? "" : "es")")
        }
        if let range {
            let lc = await ctx.buffer.lineColumn(atByteOffset: range.lowerBound)
            parts.append("Ln \(lc.line), Col \(lc.column + 1)")
        }
        if let d = lastSearchDuration {
            let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            parts.append(ms < 1000 ? String(format: "%.0f ms", ms) : String(format: "%.2f s", ms / 1000))
        }
        let text = parts.joined(separator: " · ")
        await MainActor.run { [weak self] in self?.ctx.surfaces.setSearchStatus?(text) }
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
                self.model.currentIndex = idx
                self.ctx.surfaces.scrollToByteRange?(sel.range)
                self.ctx.surfaces.setSearchHighlights?(ranges, idx)
                self.ctx.surfaces.setSearchMarkers?(ranges, idx)
            }
            await publishStatus(count: ranges.count, idx: idx, range: sel.range)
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
    @Published var currentIndex: Int?
    @Published var showReplace: Bool = false

    var onQueryChanged: (() -> Void)?
    var onReplaceAll: (() async -> Void)?
    var onReplace: (() async -> Void)?
    var onReplaceAndFind: (() async -> Void)?
    var onDismiss: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?

    // MARK: Search history (⌘F bar) — shell-style up/down recall over the shared MRU store.

    /// Index into `FindHistoryStore.shared.entries` while navigating; nil means "not recalling"
    /// (the field shows the user's live draft, not a history entry).
    private var historyNav: Int?
    /// The in-progress query captured the moment recall starts, restored when Down walks past the
    /// newest entry — so browsing history never destroys what the user was typing.
    private var historyDraft: String = ""

    /// Commit the current query: record it in the MRU history (deduped, capped) and step to the
    /// next match. Called on Return. Empty queries are neither recorded nor stepped.
    func commitSearch() {
        let q = query
        historyNav = nil
        guard !q.isEmpty else { return }
        FindHistoryStore.shared.push(q)
        onNext?()
    }

    /// Recall an OLDER history entry (Up arrow). First press stashes the live draft and shows the
    /// most-recent entry; each subsequent press walks further back, clamped at the oldest.
    func recallOlder() {
        let entries = FindHistoryStore.shared.entries
        guard !entries.isEmpty else { return }
        if let nav = historyNav {
            historyNav = min(nav + 1, entries.count - 1)
        } else {
            historyDraft = query
            historyNav = 0
        }
        query = entries[historyNav ?? 0]
        onQueryChanged?()
    }

    /// Recall a NEWER entry (Down arrow). Walks toward the present; stepping past the newest entry
    /// restores the stashed draft and exits recall. No-op when not currently recalling.
    func recallNewer() {
        guard let nav = historyNav else { return }
        let entries = FindHistoryStore.shared.entries
        if nav <= 0 {
            historyNav = nil
            query = historyDraft
        } else {
            historyNav = nav - 1
            query = entries[min(historyNav ?? 0, max(entries.count - 1, 0))]
        }
        onQueryChanged?()
    }

    /// The user typed into the field — abandon any in-flight history recall so Down/Up restart clean.
    func noteManualEdit() { historyNav = nil }
}

// MARK: - Pill styles (Apple-design pass)
//
// Fully-rounded capsules; the ACTIVE state fills with the theme accent (controlAccentColor is
// swizzled app-wide to the current theme's accent — see NSColor+ThemeAccent).

private struct FindPillToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let accent = Color(nsColor: .controlAccentColor)
        Button {
            withAnimation(.easeOut(duration: 0.15)) { configuration.isOn.toggle() }
        } label: {
            configuration.label
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(configuration.isOn ? Color.white : Color.secondary)
                .background(
                    Capsule(style: .continuous)
                        .fill(configuration.isOn ? accent : Color.primary.opacity(0.07))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(configuration.isOn ? accent.opacity(0.9) : Color.primary.opacity(0.12),
                                      lineWidth: 1)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct FindPillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let accent = Color(nsColor: .controlAccentColor)
        configuration.label
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.85))
            .background(
                Capsule(style: .continuous)
                    .fill(prominent ? accent.opacity(configuration.isPressed ? 0.75 : 1)
                                    : Color.primary.opacity(configuration.isPressed ? 0.16 : 0.07))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(prominent ? 0 : 0.12), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

// MARK: - FindBarView

struct FindBarView: View {
    @ObservedObject var model: FindBarModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Disclosure chevron (VS Code-style): reveals/collapses the Replace row.
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { model.showReplace.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(model.showReplace ? 90 : 0))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.showReplace ? "Hide Replace" : "Show Replace")
                .help(model.showReplace ? "Hide Replace" : "Show Replace (⌘R)")

                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)

                TextField("Find", text: Binding(
                    get: { model.query },
                    set: { val in
                        model.query = val
                        model.noteManualEdit()
                        model.onQueryChanged?()
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .accessibilityLabel("Find")
                // Return commits the query to search history (MRU) and steps to the next match.
                .onSubmit { model.commitSearch() }
                // Shell-style recall: Up = older query, Down = newer / back to the live draft.
                .onKeyPress(.upArrow) { model.recallOlder(); return .handled }
                .onKeyPress(.downArrow) { model.recallNewer(); return .handled }

                if model.matchCount > 0 {
                    Text(model.currentIndex.map { "\($0 + 1) of \(model.matchCount)" }
                         ?? "\(model.matchCount) match\(model.matchCount == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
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
                .toggleStyle(FindPillToggleStyle())
                .accessibilityLabel("Case Sensitive")
                .help("Case Sensitive")

                Toggle(isOn: Binding(
                    get: { model.wholeWord },
                    set: { val in model.wholeWord = val; model.onQueryChanged?() }
                )) {
                    Text("\\b").font(.caption.monospaced())
                }
                .toggleStyle(FindPillToggleStyle())
                .accessibilityLabel("Whole Word")
                .help("Whole Word")

                Toggle(isOn: Binding(
                    get: { model.useRegex },
                    set: { val in model.useRegex = val; model.onQueryChanged?() }
                )) {
                    Text(".*").font(.caption.monospaced())
                }
                .toggleStyle(FindPillToggleStyle())
                .accessibilityLabel("Regular Expression")
                .help("Regular Expression")

                Toggle(isOn: Binding(
                    get: { model.inSelection },
                    set: { val in model.inSelection = val; model.onQueryChanged?() }
                )) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward").imageScale(.small)
                }
                .toggleStyle(FindPillToggleStyle())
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

            if model.showReplace {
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
                .toggleStyle(FindPillToggleStyle())
                .accessibilityLabel("Preserve Case")
                .help("Preserve Case (foo→bar, Foo→Bar, FOO→BAR)")

                Button {
                    Task { @MainActor in await model.onReplace?() }
                } label: {
                    Text("Replace").font(.caption)
                }
                .buttonStyle(FindPillButtonStyle())
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace Current Match")
                .help("Replace")

                Button {
                    Task { @MainActor in await model.onReplaceAndFind?() }
                } label: {
                    Text("Replace & Find").font(.caption)
                }
                .buttonStyle(FindPillButtonStyle())
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace and Find Next")
                .help("Replace & Find Next")

                Button {
                    Task { @MainActor in await model.onReplaceAll?() }
                } label: {
                    Text("All").font(.caption.weight(.medium))
                }
                .buttonStyle(FindPillButtonStyle(prominent: true))
                .disabled(model.query.isEmpty || model.matchCount == 0)
                .accessibilityLabel("Replace All Matches")
                .help("Replace All")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            // Muted slide: the row eases down from under the find row and fades in.
            .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()   // the sliding row stays masked under the find row instead of overflowing
        .animation(.easeOut(duration: 0.18), value: model.showReplace)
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
