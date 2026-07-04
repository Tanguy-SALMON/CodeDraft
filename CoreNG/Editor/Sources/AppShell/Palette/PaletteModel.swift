import Foundation
import Combine
import HostKit

@MainActor
enum PaletteItem: @MainActor Identifiable, Sendable {
    case command(PaletteCommand, FuzzyMatch)
    case file(FileHit, FuzzyMatch)

    var id: String {
        switch self {
        case .command(let c, _): return "cmd:\(c.id)"
        case .file(let f, _): return "file:\(f.url.path)"
        }
    }

    var score: Int {
        switch self {
        case .command(_, let m): return m.score + 1000
        case .file(_, let m): return m.score
        }
    }

    var title: String {
        switch self {
        case .command(let c, _): return c.title
        case .file(let f, _): return f.display
        }
    }

    var subtitle: String? {
        switch self {
        case .command(let c, _): return c.subtitle
        case .file(let f, _): return f.url.path
        }
    }

    /// Menu-bar-style shortcut glyph (e.g. "⇧⌘M") shown at the trailing edge of a palette row —
    /// nil for commands with no bound shortcut, and always nil for file results.
    var shortcutDisplay: String? {
        switch self {
        case .command(let c, _): return c.shortcutDisplay
        case .file: return nil
        }
    }

    var matchedIndices: [Int] {
        switch self {
        case .command(_, let m): return m.matchedIndices
        case .file(_, let m): return m.matchedIndices
        }
    }

    var isCommand: Bool { if case .command = self { return true }; return false }
}

@MainActor
final class PaletteModel: ObservableObject {
    @Published var query: String = "" {
        didSet { scheduleUpdate() }
    }
    @Published private(set) var results: [PaletteItem] = []
    @Published var selection: Int = 0

    var onRun: @MainActor () -> Void = {}
    var openFile: @MainActor (URL) -> Void = { _ in }

    private let registry: HostKit.CommandRegistry
    private let fileSource: FileSearchSource
    private var fileTask: Task<Void, Never>?
    private var debounce: Task<Void, Never>?

    init(registry: HostKit.CommandRegistry, fileSource: FileSearchSource) {
        self.registry = registry
        self.fileSource = fileSource
    }

    func scheduleUpdate() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            self?.updateResults()
        }
    }

    func updateResults() {
        selection = 0
        let q = query
        let palCmds = registry.all().map { PaletteCommand($0) }
        var items: [PaletteItem] = palCmds.compactMap { c in
            FuzzyMatcher.best(query: q, in: [c.title]).map { .command(c, $0) }
        }
        items.sort { $0.score > $1.score }
        results = items

        fileTask?.cancel()
        fileTask = Task { [weak self] in
            guard let self else { return }
            for await hit in fileSource.search(query: q) {
                guard !Task.isCancelled else { break }
                if let m = FuzzyMatcher.match(query: q, in: hit.display)
                    ?? FuzzyMatcher.match(query: q, in: hit.url.path) {
                    let newItem = PaletteItem.file(hit, m)
                    results = mergeFile(newItem, into: results)
                }
            }
        }
    }

    private func mergeFile(_ item: PaletteItem, into list: [PaletteItem]) -> [PaletteItem] {
        var r = list
        r.append(item)
        r.sort { $0.score > $1.score }
        return r
    }

    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(0, selection + delta), results.count - 1)
    }

    func runSelected() {
        guard results.indices.contains(selection) else { return }
        switch results[selection] {
        case .command(let c, _): c.action()
        case .file(let f, _): openFile(f.url)
        }
        onRun()
    }

    func reset() {
        query = ""
        results = []
        selection = 0
        debounce?.cancel()
        fileTask?.cancel()
    }
}
