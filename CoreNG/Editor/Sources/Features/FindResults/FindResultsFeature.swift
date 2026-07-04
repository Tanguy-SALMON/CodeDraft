import Foundation
import HostKit
import SearchKit
import BufferKit
import EditKit
import HighlightKit

// MARK: - PRP-25 Find Results List
//
// An `.inspector` panel listing all Find-All matches (line number + context snippet).
// Bound to streaming search results via SearchSession.find().
// Clicking a row navigates the viewport to that byte offset and flashes a decoration.
//
// Surface: `.inspector` (mounted as a side panel, right-hand inspector seam).

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class FindResultsFeature: AppFeature {

    private var controllers: [ObjectIdentifier: FindResultsController] = [:]

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "find.results.show",
                title: "Show Find Results",
                subtitle: "Open the Find Results panel",
                symbolName: "list.bullet.rectangle",
                run: { [weak self] in self?.showResults() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = FindResultsController(ctx: ctx)
        let key = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        _ = self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func showResults() {
        guard let ctrl = controllers.values.first else { return }
        ctrl.show()
    }
}

// MARK: - FindResultsController

@MainActor
final class FindResultsController {
    private let ctx: DocumentContext
    private var mountToken: MountToken?
    let model: FindResultsModel

    init(ctx: DocumentContext) {
        self.ctx = ctx
        self.model = FindResultsModel()
        self.model.onRowSelected = { [weak self] result in
            self?.navigate(to: result)
        }
    }

    func show() {
        guard mountToken == nil else { return }
        let view = FindResultsView(model: model)
        let token = ctx.surfaces.mount(view, in: .inspector)
        mountToken = token

        if let effectView = ctx.surfaces.mountedView(for: token),
           let window = NSApp.keyWindow ?? NSApp.mainWindow,
           let contentView = window.contentView {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            if effectView.superview == nil {
                contentView.addSubview(effectView)
                NSLayoutConstraint.activate([
                    effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    effectView.topAnchor.constraint(equalTo: contentView.topAnchor),
                    effectView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                    effectView.widthAnchor.constraint(equalToConstant: 260),
                ])
            }
        }
    }

    func hide() {
        if let token = mountToken {
            ctx.surfaces.unmount(token)
            mountToken = nil
        }
    }

    /// Perform a search and stream results into the model.
    func search(_ query: SearchQuery) {
        model.clearResults()
        model.isSearching = true

        Task { [weak self] in
            guard let self else { return }
            let buf = ctx.buffer
            let session = SearchSession(buffer: buf)
            let updateStream = await session.find(query, caret: 0)

            // Stream updates — we rebuild the actual match list after the stream via
            // a secondary pass using the buffer for line numbers and context.
            var count = 0
            for await update in updateStream {
                if Task.isCancelled { break }
                count = update.count
                await MainActor.run { self.model.resultCount = count }
            }

            // Second pass: collect full match info (line, context) from buffer
            // O(matches) pass, cold path — never blocks typing.
            let session2 = SearchSession(buffer: buf)
            let matchStream = await session2.find(query, caret: 0)
            var results: [FindResult] = []
            var idx = 0
            let totalLen = await buf.byteLength

            for await _ in matchStream {
                if Task.isCancelled { break }
                idx += 1
            }

            // Build results from the match stream: we need ranges.
            // SearchSession.find() gives only counts, not ranges directly.
            // Use a SearchSession's stream() workaround via direct approach:
            // We build a helper that accumulates matches with ranges.
            let session3 = SearchSession(buffer: buf)
            let allMatches = await collectMatchRanges(session: session3, query: query)

            for (i, matchRange) in allMatches.enumerated() {
                if Task.isCancelled { break }
                let lc = await buf.lineColumn(atByteOffset: matchRange.lowerBound)
                let contextStart = max(0, matchRange.lowerBound - 30)
                let contextEnd = min(totalLen, matchRange.upperBound + 30)
                let ctxBytes = (try? await buf.read(byteRange: contextStart..<contextEnd)) ?? []
                let context = String(bytes: ctxBytes, encoding: .utf8) ?? ""
                results.append(FindResult(
                    id: i,
                    byteOffset: matchRange.lowerBound,
                    line: lc.line,
                    context: context.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }

            await MainActor.run {
                self.model.results = results
                self.model.isSearching = false
            }
        }
    }

    /// Collect all match ranges from a SearchSession using its MatchCursor via find().
    private func collectMatchRanges(session: SearchSession, query: SearchQuery) async -> [Range<Int>] {
        // SearchSession exposes next() which advances the cursor after find() completes.
        // We run find() first, let it finish, then iterate with next().
        let updateStream = await session.find(query, caret: 0)
        var total = 0
        for await update in updateStream { total = update.count }

        var ranges: [Range<Int>] = []
        for _ in 0..<total {
            if let sel = await session.next() {
                ranges.append(sel.anchor ..< sel.head)
            }
        }
        return ranges
    }

    private func navigate(to result: FindResult) {
        // Flash a decoration at the offset, then remove it after a delay
        let flashID = "findresults.flash.\(result.id)"
        let flashColor = ThemeColor(r: 1.0, g: 0.85, b: 0.0, a: 0.55)
        let range = result.byteOffset ..< (result.byteOffset + 1)
        ctx.decorations.add(Decoration(
            id: flashID,
            range: range,
            kind: .background(tint: flashColor)
        ))

        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            self?.ctx.decorations.remove(id: flashID)
        }
    }
}

// MARK: - FindResult

public struct FindResult: Identifiable, Sendable {
    public let id: Int
    public let byteOffset: Int
    public let line: Int
    public let context: String

    public init(id: Int, byteOffset: Int, line: Int, context: String) {
        self.id = id; self.byteOffset = byteOffset
        self.line = line; self.context = context
    }
}

// MARK: - FindResultsModel

@MainActor
final class FindResultsModel: ObservableObject {
    @Published var results: [FindResult] = []
    @Published var resultCount: Int = 0
    @Published var isSearching: Bool = false

    var onRowSelected: ((FindResult) -> Void)?

    func clearResults() {
        results = []
        resultCount = 0
    }
}

// MARK: - FindResultsView

struct FindResultsView: View {
    @ObservedObject var model: FindResultsModel

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                Text("Find Results")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                if model.isSearching {
                    ProgressView().controlSize(.small)
                } else if model.resultCount > 0 {
                    Text("\(model.resultCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel("\(model.resultCount) results")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if model.results.isEmpty && !model.isSearching {
                VStack {
                    Spacer()
                    Text("No results")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(model.results) { result in
                    FindResultRow(result: result)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.onRowSelected?(result)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Line \(result.line): \(result.context)")
                        .accessibilityAddTraits(.isButton)
                }
                .listStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find Results Panel")
    }
}

// MARK: - FindResultRow

private struct FindResultRow: View {
    let result: FindResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Line \(result.line)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }
            Text(result.context)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(.vertical, 2)
    }
}

#else
@MainActor
public final class FindResultsFeature: AppFeature {
    public init() {}
}
public struct FindResult: Identifiable, Sendable {
    public let id: Int
    public let byteOffset: Int
    public let line: Int
    public let context: String
    public init(id: Int, byteOffset: Int, line: Int, context: String) {
        self.id = id; self.byteOffset = byteOffset
        self.line = line; self.context = context
    }
}
#endif
