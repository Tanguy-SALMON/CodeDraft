import Foundation
import HostKit
import HighlightKit
import EditKit
import BufferKit

// MARK: - PRP-28 Change Markers
//
// Programmatic edits (provenance == .programmatic) are tracked per document.
// Each change-run gets three decorations via DecorationStore:
//   • gutterMarker  — SF Symbol "pencil.and.sparkles" in accent color
//   • inlineRun     — subtle highlight on the inserted range
//   • leftBorder    — accent-colored left border on the changed line
// The `revert` closure applies the inverse edit as a single undo step.
//
// User edits (.user) are NOT decorated by default; set `highlightsManualEdits = true`
// to opt-in. Anchors shift on later edits via DecorationStore.applyEdit — already
// built into DecorationStore itself; we wire it here per the text-change stream.

@MainActor
public final class ChangeMarkersFeature: AppFeature {

    /// When true, user-provenance edits are also decorated. Off by default (AI/programmatic only).
    public var highlightsManualEdits = false

    public init() {}

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let tracker = ChangeMarkerTracker(
            decorations: ctx.decorations,
            highlightsManualEdits: highlightsManualEdits
        )
        Task { @MainActor in
            for await batch in ctx.changes.stream {
                tracker.handle(batch: batch, ctx: ctx)
            }
        }
    }
}

// MARK: - ChangeMarkerTracker

/// Per-document state: groups consecutive programmatic edits into "change-runs"
/// and paints / manages decorations for each run.
@MainActor
final class ChangeMarkerTracker {
    private let decorations: DecorationStore
    private let highlightsManualEdits: Bool

    // Active change runs: id → ChangeRun
    private var runs: [String: ChangeRun] = [:]
    private var runCounter = 0

    // Accent color for AI/programmatic markers
    static let accent = ThemeColor(r: 0.4, g: 0.75, b: 1.0, a: 1.0)
    static let accentUser = ThemeColor(r: 0.9, g: 0.65, b: 0.2, a: 1.0)

    init(decorations: DecorationStore, highlightsManualEdits: Bool) {
        self.decorations = decorations
        self.highlightsManualEdits = highlightsManualEdits
    }

    func handle(batch: [TextChange], ctx: DocumentContext) {
        for change in batch {
            switch change.provenance {
            case .user:
                // Shift all existing decoration anchors
                decorations.applyEdit(editRange: change.range, insertedLength: change.insertedLength)
                if highlightsManualEdits {
                    addRun(for: change, tag: "user", ctx: ctx)
                }
            case .programmatic(let tag):
                decorations.applyEdit(editRange: change.range, insertedLength: change.insertedLength)
                addRun(for: change, tag: tag, ctx: ctx)
            }
        }
    }

    private func addRun(for change: TextChange, tag: String, ctx: DocumentContext) {
        runCounter += 1
        let runID = "cm.\(tag).\(runCounter)"
        let insertedRange = change.range.lowerBound ..< (change.range.lowerBound + change.insertedLength)
        guard !insertedRange.isEmpty else { return }

        let isAI = tag != "user"
        let color = isAI ? Self.accent : Self.accentUser

        // Capture the inverse edit info for revert
        let originalRange = change.range
        let originalLength = change.insertedLength
        let removedLength = change.range.count

        let run = ChangeRun(
            id: runID,
            range: insertedRange,
            tag: tag,
            revertAction: { [weak self] in
                self?.revert(runID: runID, insertedRange: insertedRange,
                             originalRemovedLength: removedLength, ctx: ctx)
            }
        )
        runs[runID] = run

        let revertClosure = run.revertAction

        // 1. Gutter marker
        decorations.add(Decoration(
            id: "\(runID).gutter",
            range: insertedRange,
            kind: .gutterMarker(symbolName: isAI ? "sparkles" : "pencil", tint: color),
            revert: revertClosure
        ))

        // 2. Inline run (highlight)
        decorations.add(Decoration(
            id: "\(runID).inline",
            range: insertedRange,
            kind: .inlineRun(style: .highlight(ThemeColor(r: color.r, g: color.g, b: color.b, a: 0.18))),
            revert: nil
        ))

        // 3. Left border
        decorations.add(Decoration(
            id: "\(runID).border",
            range: insertedRange,
            kind: .leftBorder(tint: color),
            revert: nil
        ))

        _ = originalRange
        _ = originalLength
    }

    private func revert(runID: String, insertedRange: Range<Int>,
                        originalRemovedLength: Int, ctx: DocumentContext) {
        // Remove decorations for this run
        decorations.remove(id: "\(runID).gutter")
        decorations.remove(id: "\(runID).inline")
        decorations.remove(id: "\(runID).border")
        runs.removeValue(forKey: runID)

        // Apply inverse edit: replace the inserted range with empty bytes (or original content).
        // We do a best-effort revert: delete the inserted text.
        Task { @MainActor in
            let bufLen = await ctx.buffer.byteLength
            guard insertedRange.lowerBound <= bufLen,
                  insertedRange.upperBound <= bufLen else { return }
            let removed = (try? await ctx.buffer.read(byteRange: insertedRange)) ?? []
            let now = ContinuousClock.now
            let cmd = EditCommand(
                range: insertedRange,
                removedBytes: removed,
                insertedBytes: [],
                timestamp: now
            )
            try? await ctx.editor.applyEdit(
                [cmd],
                provenance: .programmatic(tag: "revert"),
                undoName: "Revert Change",
                emittingTo: ctx.changes
            )
        }
    }
}

// MARK: - ChangeRun

struct ChangeRun {
    let id: String
    let range: Range<Int>
    let tag: String
    let revertAction: @MainActor () -> Void
}
