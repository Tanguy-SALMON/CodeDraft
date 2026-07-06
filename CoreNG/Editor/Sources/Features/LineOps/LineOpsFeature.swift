import Foundation
import HostKit
import EditKit
import BufferKit

// MARK: - Line-manipulation commands ported from the legacy app
//
// Source of truth: `CodeDraft/Sources/Document Window/Text View/EditorTextView+LineProcessing.swift`
// and `Packages/EditorCore/Sources/TextEditing/String+LineProcessing.swift` (legacy, NSString/UTF-16
// based, whole-document `NSMutableString` copies). This port keeps the exact selection/caret
// semantics but reads/writes only the byte ranges an operation actually touches (via
// `DocumentBuffer`'s line-index API — `byteOffset(ofLineStart:)` / `lineColumn(atByteOffset:)` —
// never a full-document scan), except where the legacy behavior is inherently whole-document
// (Sort/Trim with no selection) or inherently spans from the first to the last touched selection
// (Move Line Up/Down with widely-separated multi-cursors — the legacy code has the same span cost
// via `NSRange.formUnion` across all edits).
//
// Shortcuts: kept identical to the legacy app's Main.storyboard where the shortcut is compatible
// with `CommandKeyDispatcher` (which requires the Command key on every shortcut):
//   - Move Line Up/Down:  ⌃⌘↑ / ⌃⌘↓            (same as legacy)
//   - Join Lines:         ⌘J                    (same as legacy)
//   - Sort / Delete Duplicates / Trim Trailing Whitespace: no shortcut (same as legacy)
//   - Duplicate Line:     ⇧⌘D  — legacy uses plain ⌘D, but v2's FindMulti feature already owns
//     ⌘D for "Add Next Match" (a v2-only addition); ⇧⌘D avoids the collision.
//   - Delete Line:        ⌘⌃⇧K — legacy uses ⌃⇧K with NO Command key, which
//     `CommandKeyDispatcher` cannot dispatch (it hard-requires ⌘); adding ⌘ keeps the same
//     mnemonic while making it a real, working shortcut.
//
// Menu wiring: sibling REWRITE features (Reformat, Find, FindMulti, Runner, Favorites, Markdown)
// do not add literal NSMenuItems for their commands — they register a `Command` (which feeds the
// Command Palette) and rely on `CommandKeyDispatcher` for the actual key equivalent. This file
// follows that same convention rather than hand-adding Edit-menu items.

#if canImport(AppKit)
import AppKit

@MainActor
public final class LineOpsFeature: AppFeature {

    private var controllers: [(key: ObjectIdentifier, ctrl: LineOpsController)] = []

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "lineOps.moveLineUp",
                title: "Move Line Up",
                subtitle: "Move the selected line(s) up",
                symbolName: "arrow.up.to.line",
                shortcut: KeyShortcut(
                    key: "\u{F700}",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .control]).rawValue)),
                run: { [weak self] in self?.frontController()?.moveLineUp() }
            ),
            Command(
                id: "lineOps.moveLineDown",
                title: "Move Line Down",
                subtitle: "Move the selected line(s) down",
                symbolName: "arrow.down.to.line",
                shortcut: KeyShortcut(
                    key: "\u{F701}",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .control]).rawValue)),
                run: { [weak self] in self?.frontController()?.moveLineDown() }
            ),
            Command(
                id: "lineOps.sortLinesAscending",
                title: "Sort Lines",
                subtitle: "Sort the selected lines (or whole document) ascending",
                symbolName: "arrow.up.arrow.down",
                run: { [weak self] in self?.frontController()?.sortLinesAscending() }
            ),
            Command(
                id: "lineOps.deleteDuplicateLine",
                title: "Delete Duplicate Lines",
                subtitle: "Remove duplicate lines, keeping the first occurrence",
                symbolName: "eraser",
                run: { [weak self] in self?.frontController()?.deleteDuplicateLine() }
            ),
            Command(
                id: "lineOps.duplicateLine",
                title: "Duplicate Line",
                subtitle: "⇧⌘D — Duplicate the selected line(s) below",
                symbolName: "plus.square.on.square",
                shortcut: KeyShortcut(
                    key: "d",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)),
                run: { [weak self] in self?.frontController()?.duplicateLine() }
            ),
            Command(
                id: "lineOps.deleteLine",
                title: "Delete Line",
                subtitle: "⌘⌃⇧K — Delete the selected line(s)",
                symbolName: "eraser",
                shortcut: KeyShortcut(
                    key: "k",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .control, .shift]).rawValue)),
                run: { [weak self] in self?.frontController()?.deleteLine() }
            ),
            Command(
                id: "lineOps.joinLines",
                title: "Join Lines",
                subtitle: "⌘J — Join the selected lines into one",
                symbolName: "plus.square.dashed",
                shortcut: KeyShortcut(
                    key: "j",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)),
                run: { [weak self] in self?.frontController()?.joinLines() }
            ),
            Command(
                id: "lineOps.trimTrailingWhitespace",
                title: "Trim Trailing Whitespace",
                subtitle: "Remove trailing whitespace from every line",
                symbolName: "eraser",
                run: { [weak self] in self?.frontController()?.trimTrailingWhitespace() }
            ),
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = LineOpsController(ctx: ctx)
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

    /// Newest controller attached to the key window; falls back to the newest overall — same
    /// resolution rule as FindFeature/FindMultiFeature so a shortcut always lands on the document
    /// the user is actually looking at.
    private func frontController() -> LineOpsController? { controllers.frontController() }
}

// MARK: - LineOpsController

@MainActor
final class LineOpsController {
    private let ctx: DocumentContext

    init(ctx: DocumentContext) {
        self.ctx = ctx
    }

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }

    /// Line ops act on the rich editor's live selections. Other surface tiers (the read-only
    /// huge-file viewer, images) still have `EditSession`'s default caret, so without this gate
    /// a shortcut would silently mutate a buffer the on-screen view never re-renders — and the
    /// phantom edit would be written to disk on the next save. Same seam CommentingFeature uses.
    private func editableSurfaceOrExplain() -> Bool {
        if ctx.surfaces.editorSelectionOrCaretByteRange?() != nil { return true }
        ctx.surfaces.showHUD?("text.line.first.and.arrowtriangle.forward", "Line ops aren't available in this view.")
        return false
    }

    func moveLineUp() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performMoveLine(up: true) } }
    func moveLineDown() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performMoveLine(up: false) } }
    func sortLinesAscending() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performSort() } }
    func deleteDuplicateLine() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performDeleteDuplicateLine() } }
    func duplicateLine() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performDuplicateLine() } }
    func deleteLine() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performDeleteLine() } }
    func joinLines() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performJoinLines() } }
    func trimTrailingWhitespace() { guard editableSurfaceOrExplain() else { return }; Task { [weak self] in await self?.performTrimTrailingWhitespace() } }

    // MARK: Shared apply

    /// Applies a compound edit with explicit final selections (mirrors `Editor.applyEdit`'s
    /// provenance/undo tagging, but that convenience always keeps selections unchanged — every
    /// op here needs to *move* the caret/selection, so we call `applyCompound` directly and
    /// yield the change batch ourselves, exactly as `applyEdit` does internally).
    /// `revision`: the `ctx.buffer.revision` captured at the very start of the op, before any of
    /// its geometry reads. The buffer applies the splices only if it's still at that revision, so
    /// an edit that landed while this op was computing its ranges (fast typing, another feature)
    /// aborts cleanly instead of splicing stale byte ranges into shifted content.
    private func apply(_ parts: [EditCommand], label: String, finalSelections: [Selection],
                       ifRevision revision: UInt64) async {
        guard !parts.isEmpty, !finalSelections.isEmpty else { return }
        do {
            try await ctx.editor.applyCompound(parts, label: label, finalSelections: finalSelections,
                                               ifRevision: revision)
            for part in parts {
                ctx.changes.yield(TextChange(range: part.range, insertedLength: part.insertedBytes.count,
                                             provenance: .programmatic(tag: "lineOps")))
            }
        } catch is EditSessionError {
            // File lock rejected the edit at the session layer — tell the user why nothing moved.
            ctx.surfaces.showHUD?("lock.fill", "File is locked")
        } catch BufferError.staleRevision {
            // The buffer changed under us mid-compute — drop this op silently; the user can retry.
        } catch {
            // Non-fatal — leave the buffer untouched from the caller's perspective.
        }
    }

    private func beep() {
        NSSound.beep()
    }

    // MARK: Line-index helpers (buffer-native — never a full-document scan)

    private func lineNumber(at byteOffset: Int) async -> Int {
        await ctx.buffer.lineColumn(atByteOffset: byteOffset).line
    }

    private func lineStartByte(_ line: Int) async -> Int {
        await ctx.buffer.byteOffset(ofLineStart: line)
    }

    /// The full byte range (content + line ending) of 1-based `line`.
    private func fullLineRange(_ line: Int, lineCount: Int, bufLen: Int) async -> Range<Int> {
        let start = await lineStartByte(line)
        let end = line < lineCount ? await lineStartByte(line + 1) : bufLen
        return start ..< max(start, end)
    }

    /// The full line range(s) spanned by a selection's byte range, as one merged byte range.
    private func fullLineRange(for byteRange: Range<Int>, lineCount: Int, bufLen: Int) async -> Range<Int> {
        let startLine = await lineNumber(at: byteRange.lowerBound)
        let endLine = byteRange.isEmpty
            ? startLine
            : await lineNumber(at: max(byteRange.lowerBound, byteRange.upperBound - 1))
        let start = await lineStartByte(startLine)
        let end = endLine < lineCount ? await lineStartByte(endLine + 1) : bufLen
        return start ..< max(start, end)
    }

    /// Each selection's full-line byte range, with touching/overlapping ranges coalesced into one.
    /// Shared by Move Line and Delete Line (Duplicate Line needs the parallel selection grouping,
    /// so it keeps its own loop).
    private func mergedFullLineRanges(for selections: [Selection], lineCount: Int, bufLen: Int) async -> [Range<Int>] {
        var merged: [Range<Int>] = []
        for sel in selections {
            let r = await fullLineRange(for: sel.range, lineCount: lineCount, bufLen: bufLen)
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound ..< max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    /// Cheap bounded probe (≤4KB) for the document's dominant line ending — avoids a
    /// whole-document scan just to know whether to append "\n", "\r\n", or "\r".
    private func inferLineEnding() async -> Character {
        let bufLen = await ctx.buffer.byteLength
        let probeLen = min(bufLen, 4096)
        guard probeLen > 0,
              let bytes = try? await ctx.buffer.read(byteRange: 0 ..< probeLen),
              let text = String(bytes: bytes, encoding: .utf8)
        else { return "\n" }
        return text.first(where: \.isNewline) ?? "\n"
    }

    private func documentEndsWithNewline(bufLen: Int) async -> Bool {
        guard bufLen > 0, let last = try? await ctx.buffer.read(byteRange: (bufLen - 1) ..< bufLen) else { return false }
        return last.first == 0x0A || last.first == 0x0D
    }

    // MARK: UTF-16 <-> UTF-8 byte offset conversion (only ever run over small local windows)

    private func utf8PrefixByteLength(_ ns: NSString, upTo utf16Offset: Int) -> Int {
        guard utf16Offset > 0 else { return 0 }
        return ns.substring(to: utf16Offset).utf8.count
    }

    private func utf16Offset(forByteOffset byteOffset: Int, in bytes: [UInt8]) -> Int {
        guard byteOffset > 0 else { return 0 }
        let clamped = min(max(byteOffset, 0), bytes.count)
        return String(decoding: bytes[0 ..< clamped], as: UTF8.self).utf16.count
    }

    // MARK: Post-edit selection remap

    /// Remaps `selections` through `parts` (sorted by original position): a position at/after a
    /// part's original range end shifts by the part's byte delta; a position strictly inside a
    /// replaced range clamps to the end of that part's inserted content; a position that equals a
    /// part's start (including a zero-length insert there) is handled by the first rule. Used by
    /// every op except Move Line Up/Down, which computes selections as part of its own swap.
    private func finalSelections(afterApplying parts: [EditCommand], startingFrom selections: [Selection]) -> [Selection] {
        let sorted = parts.sorted { $0.range.lowerBound < $1.range.lowerBound }
        func shift(_ offset: Int) -> Int {
            var result = offset
            for part in sorted {
                if offset >= part.range.upperBound {
                    result += part.byteDelta
                } else if offset > part.range.lowerBound {
                    result = part.range.lowerBound + part.insertedBytes.count
                }
            }
            return result
        }
        return selections.map { Selection(anchor: shift($0.anchor), head: shift($0.head)) }
    }

    // MARK: - Move Line Up / Down

    private func performMoveLine(up: Bool) async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        let rev = await ctx.buffer.revision
        let lineCount = await ctx.buffer.lineCount
        let bufLen = await ctx.buffer.byteLength

        let spans = await mergedFullLineRanges(for: selections, lineCount: lineCount, bufLen: bufLen)
        guard !spans.isEmpty else { return }

        let windowStart: Int
        let windowEnd: Int
        if up {
            guard spans.first!.lowerBound != 0 else { beep(); return }
            let firstLine = await lineNumber(at: spans.first!.lowerBound)
            windowStart = await lineStartByte(firstLine - 1)
            windowEnd = spans.last!.upperBound
        } else {
            let endsWithNewline = await documentEndsWithNewline(bufLen: bufLen)
            guard spans.last!.upperBound != bufLen || endsWithNewline else { beep(); return }
            let lastSpanContentEnd = max(spans.last!.lowerBound, spans.last!.upperBound - 1)
            let lastLine = await lineNumber(at: lastSpanContentEnd)
            windowStart = spans.first!.lowerBound
            windowEnd = await fullLineRange(lastLine + 1, lineCount: lineCount, bufLen: bufLen).upperBound
        }
        guard windowStart < windowEnd, windowEnd <= bufLen else { return }

        guard let originalBytes = try? await ctx.buffer.read(byteRange: windowStart ..< windowEnd),
              let originalString = String(bytes: originalBytes, encoding: .utf8)
        else { return }

        let mutable = NSMutableString(string: originalString)

        func mutLineRange(at index: Int) -> NSRange {
            mutable.lineRange(for: NSRange(location: max(0, min(index, mutable.length)), length: 0))
        }

        let localSelRanges: [NSRange] = selections.map { sel in
            let lo = utf16Offset(forByteOffset: sel.range.lowerBound - windowStart, in: originalBytes)
            let hi = utf16Offset(forByteOffset: sel.range.upperBound - windowStart, in: originalBytes)
            return NSRange(location: lo, length: hi - lo)
        }
        let spanLocalRanges: [NSRange] = spans.map { span in
            let lo = utf16Offset(forByteOffset: span.lowerBound - windowStart, in: originalBytes)
            let hi = utf16Offset(forByteOffset: span.upperBound - windowStart, in: originalBytes)
            return NSRange(location: lo, length: hi - lo)
        }

        var movedSelectedRanges = [NSRange?](repeating: nil, count: selections.count)

        if up {
            for lineRange in spanLocalRanges {
                let upperLineRange = mutLineRange(at: lineRange.location - 1)
                var lineString = mutable.substring(with: lineRange)
                var upperLineString = mutable.substring(with: upperLineRange)

                if lineString.last?.isNewline != true, let lineEnding = upperLineString.popLast() {
                    lineString.append(lineEnding)
                }

                let editRange = NSUnionRange(lineRange, upperLineRange)
                mutable.replaceCharacters(in: editRange, with: lineString + upperLineString)

                for (index, selRange) in localSelRanges.enumerated() {
                    let shifted = shiftedRange(selRange, acrossEdit: editRange, by: -upperLineRange.length)
                    if let shifted {
                        movedSelectedRanges[index] = movedSelectedRanges[index].map { NSUnionRange($0, shifted) } ?? shifted
                    }
                }
            }
        } else {
            for lineRange in spanLocalRanges.reversed() {
                let lowerLineRange = mutLineRange(at: lineRange.location + lineRange.length)
                var lineString = mutable.substring(with: lineRange)
                var lowerLineString = mutable.substring(with: lowerLineRange)

                if lowerLineString.last?.isNewline != true, let lineEnding = lineString.popLast() {
                    lowerLineString.append(lineEnding)
                }

                let editRange = NSUnionRange(lineRange, lowerLineRange)
                mutable.replaceCharacters(in: editRange, with: lowerLineString + lineString)

                let offset = (lineString.last?.isNewline == true)
                    ? lowerLineRange.length
                    : lowerLineRange.length + (lowerLineString.last.map(\.utf16.count) ?? 0)

                for (index, selRange) in localSelRanges.enumerated() {
                    let shifted = shiftedRange(selRange, acrossEdit: editRange, by: offset,
                                               touchShift: lowerLineRange.length)
                    if let shifted {
                        movedSelectedRanges[index] = movedSelectedRanges[index].map { NSUnionRange($0, shifted) } ?? shifted
                    }
                }
            }
        }

        let insertedBytes = Array((mutable as String).utf8)
        guard insertedBytes != originalBytes else { return }

        let cmd = EditCommand(range: windowStart ..< windowEnd, removedBytes: originalBytes,
                              insertedBytes: insertedBytes, timestamp: ContinuousClock.now)

        var finalSels: [Selection] = []
        for range in movedSelectedRanges {
            guard let range else { continue }
            let startByte = windowStart + utf8PrefixByteLength(mutable, upTo: range.location)
            let endByte = windowStart + utf8PrefixByteLength(mutable, upTo: range.location + range.length)
            finalSels.append(Selection(anchor: startByte, head: endByte))
        }
        guard !finalSels.isEmpty else { return }
        finalSels.sort { $0.range.lowerBound < $1.range.lowerBound }

        await apply([cmd], label: "Move Line", finalSelections: finalSels, ifRevision: rev)
    }

    /// Shared shift rule for a selection range against one swap's edit range: a real intersection
    /// shifts by `by`; a selection merely touching the edit boundary shifts by `touchShift` (or
    /// `by` when not given, matching Move-Up where the two coincide); otherwise unaffected.
    private func shiftedRange(_ sel: NSRange, acrossEdit editRange: NSRange, by: Int, touchShift: Int? = nil) -> NSRange? {
        let intersection = NSIntersectionRange(sel, editRange)
        if intersection.length > 0 {
            return NSRange(location: intersection.location + by, length: intersection.length)
        }
        let touches = sel.location >= editRange.location && sel.location <= editRange.location + editRange.length
        guard touches else { return nil }
        return NSRange(location: sel.location + (touchShift ?? by), length: sel.length)
    }

    // MARK: - Sort Lines Ascending

    private func performSort() async {
        let selections = ctx.editor.selections.items
        let rev = await ctx.buffer.revision
        let bufLen = await ctx.buffer.byteLength
        let lineCount = await ctx.buffer.lineCount
        let primary = selections.first ?? Selection(anchor: 0, head: 0)

        let targetRange: Range<Int> = primary.range.isEmpty
            ? 0 ..< bufLen
            : await fullLineRange(for: primary.range, lineCount: lineCount, bufLen: bufLen)
        guard !targetRange.isEmpty,
              let bytes = try? await ctx.buffer.read(byteRange: targetRange),
              let content = String(bytes: bytes, encoding: .utf8)
        else { return }

        let hasTrailingEnding = content.last?.isNewline == true
        var lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if hasTrailingEnding, lines.last == "" { lines.removeLast() }
        guard lines.count > 1 else { return }

        let ending = String(content.first(where: \.isNewline) ?? "\n")
        let sorted = lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var newContent = sorted.joined(separator: ending)
        if hasTrailingEnding { newContent += ending }
        guard newContent != content else { return }

        let insertedBytes = Array(newContent.utf8)
        let cmd = EditCommand(range: targetRange, removedBytes: bytes, insertedBytes: insertedBytes,
                              timestamp: ContinuousClock.now)
        let selStart = targetRange.lowerBound
        let selEnd = selStart + insertedBytes.count
        await apply([cmd], label: "Sort Lines", finalSelections: [Selection(anchor: selStart, head: selEnd)], ifRevision: rev)
    }

    // MARK: - Delete Duplicate Lines

    private func performDeleteDuplicateLine() async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        let rev = await ctx.buffer.revision
        let bufLen = await ctx.buffer.byteLength
        let lineCount = await ctx.buffer.lineCount
        guard bufLen > 0 else { return }

        let scanRanges: [Range<Int>]
        if selections.allSatisfy({ $0.range.isEmpty }) {
            scanRanges = [0 ..< bufLen]
        } else {
            var rs: [Range<Int>] = []
            for sel in selections {
                rs.append(await fullLineRange(for: sel.range, lineCount: lineCount, bufLen: bufLen))
            }
            scanRanges = rs
        }

        var lineNumbers = Set<Int>()
        for r in scanRanges {
            let startLine = await lineNumber(at: r.lowerBound)
            let endLine = r.isEmpty ? startLine : await lineNumber(at: max(r.lowerBound, r.upperBound - 1))
            if startLine <= endLine { lineNumbers.formUnion(startLine ... endLine) }
        }

        var seen = Set<String>()
        var deletions: [Range<Int>] = []
        for line in lineNumbers.sorted() {
            let full = await fullLineRange(line, lineCount: lineCount, bufLen: bufLen)
            guard let bytes = try? await ctx.buffer.read(byteRange: full),
                  let text = String(bytes: bytes, encoding: .utf8)
            else { continue }
            var content = text
            if content.last?.isNewline == true { content.removeLast() }
            if !seen.insert(content).inserted {
                deletions.append(full)
            }
        }
        guard !deletions.isEmpty else { return }

        var parts: [EditCommand] = []
        for range in deletions {
            let removed = (try? await ctx.buffer.read(byteRange: range)) ?? []
            parts.append(EditCommand(range: range, removedBytes: removed, insertedBytes: [], timestamp: ContinuousClock.now))
        }

        let sels = finalSelections(afterApplying: parts, startingFrom: selections)
        await apply(parts, label: "Delete Duplicate Lines", finalSelections: sels, ifRevision: rev)
    }

    // MARK: - Duplicate Line

    private func performDuplicateLine() async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        let rev = await ctx.buffer.revision
        let lineCount = await ctx.buffer.lineCount
        let bufLen = await ctx.buffer.byteLength

        // Group selections whose full-line ranges touch/overlap, like the legacy port.
        var groupSelections: [[Selection]] = []
        var groupRanges: [Range<Int>] = []
        for sel in selections {
            let full = await fullLineRange(for: sel.range, lineCount: lineCount, bufLen: bufLen)
            if let last = groupRanges.last, full.lowerBound <= last.upperBound {
                groupRanges[groupRanges.count - 1] = last.lowerBound ..< max(last.upperBound, full.upperBound)
                groupSelections[groupSelections.count - 1].append(sel)
            } else {
                groupRanges.append(full)
                groupSelections.append([sel])
            }
        }

        let lineEnding = await inferLineEnding()
        var parts: [EditCommand] = []
        for range in groupRanges {
            guard let bytes = try? await ctx.buffer.read(byteRange: range),
                  var text = String(bytes: bytes, encoding: .utf8)
            else { continue }
            if text.last?.isNewline != true { text.append(lineEnding) }
            let insertPoint = range.lowerBound
            parts.append(EditCommand(range: insertPoint ..< insertPoint, removedBytes: [],
                                     insertedBytes: Array(text.utf8), timestamp: ContinuousClock.now))
        }
        guard !parts.isEmpty else { return }

        let sels = finalSelections(afterApplying: parts, startingFrom: selections)
        await apply(parts, label: "Duplicate Line", finalSelections: sels, ifRevision: rev)
    }

    // MARK: - Delete Line

    private func performDeleteLine() async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        let rev = await ctx.buffer.revision
        let lineCount = await ctx.buffer.lineCount
        let bufLen = await ctx.buffer.byteLength

        let lineRanges = await mergedFullLineRanges(for: selections, lineCount: lineCount, bufLen: bufLen)
        guard !lineRanges.isEmpty else { return }

        var parts: [EditCommand] = []
        for range in lineRanges {
            let removed = (try? await ctx.buffer.read(byteRange: range)) ?? []
            parts.append(EditCommand(range: range, removedBytes: removed, insertedBytes: [], timestamp: ContinuousClock.now))
        }

        // Caret lands where each deleted line used to start, like the legacy port — not at the
        // original (arbitrary) column, since the whole line is gone.
        let caretSelections = lineRanges.map { Selection(anchor: $0.lowerBound, head: $0.lowerBound) }
        let sels = finalSelections(afterApplying: parts, startingFrom: caretSelections)
        await apply(parts, label: "Delete Line", finalSelections: sels, ifRevision: rev)
    }

    // MARK: - Join Lines

    private func performJoinLines() async {
        let selections = ctx.editor.selections.items
        guard !selections.isEmpty else { return }
        let rev = await ctx.buffer.revision

        if selections.contains(where: { !$0.range.isEmpty }) {
            var parts: [EditCommand] = []
            for sel in selections where !sel.range.isEmpty {
                guard let bytes = try? await ctx.buffer.read(byteRange: sel.range),
                      let text = String(bytes: bytes, encoding: .utf8)
                else { continue }
                let joined = text.replacing(#/\s*\R\s*/#, with: " ")
                parts.append(EditCommand(range: sel.range, removedBytes: bytes,
                                         insertedBytes: Array(joined.utf8), timestamp: ContinuousClock.now))
            }
            guard !parts.isEmpty else { return }
            let sels = finalSelections(afterApplying: parts, startingFrom: selections)
            await apply(parts, label: "Join Lines", finalSelections: sels, ifRevision: rev)
        } else {
            let lineCount = await ctx.buffer.lineCount
            let bufLen = await ctx.buffer.byteLength
            var lineStarts: [Int] = []
            for sel in selections {
                let full = await fullLineRange(for: sel.range, lineCount: lineCount, bufLen: bufLen)
                if !lineStarts.contains(full.lowerBound) { lineStarts.append(full.lowerBound) }
            }

            var parts: [EditCommand] = []
            for lineStart in lineStarts {
                guard let matchRange = await findTrailingWhitespaceRun(afterLineStart: lineStart, lineCount: lineCount, bufLen: bufLen)
                else { continue }
                let removed = (try? await ctx.buffer.read(byteRange: matchRange)) ?? []
                parts.append(EditCommand(range: matchRange, removedBytes: removed,
                                         insertedBytes: Array(" ".utf8), timestamp: ContinuousClock.now))
            }
            guard !parts.isEmpty else { return }
            let sels = finalSelections(afterApplying: parts, startingFrom: selections)
            await apply(parts, label: "Join Lines", finalSelections: sels, ifRevision: rev)
        }
    }

    /// Finds the whitespace-run + line-break (+ leading whitespace of the next line) starting at
    /// or after `lineStart`, bounded to a two-line window (the line itself plus the next one) so
    /// this never touches more of the document than the join actually needs.
    private func findTrailingWhitespaceRun(afterLineStart lineStart: Int, lineCount: Int, bufLen: Int) async -> Range<Int>? {
        let line = await lineNumber(at: lineStart)
        let searchEndBound = await fullLineRange(min(line + 1, lineCount), lineCount: lineCount, bufLen: bufLen).upperBound
        let searchEnd = min(bufLen, searchEndBound)
        guard lineStart < searchEnd,
              let bytes = try? await ctx.buffer.read(byteRange: lineStart ..< searchEnd),
              let text = String(bytes: bytes, encoding: .utf8)
        else { return nil }

        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: #"\s*\R\s*"#),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
        else { return nil }

        let absStart = lineStart + utf8PrefixByteLength(ns, upTo: match.range.location)
        let absEnd = lineStart + utf8PrefixByteLength(ns, upTo: match.range.location + match.range.length)
        guard absStart < absEnd else { return nil }
        return absStart ..< absEnd
    }

    // MARK: - Trim Trailing Whitespace

    private func performTrimTrailingWhitespace() async {
        let rev = await ctx.buffer.revision
        let bufLen = await ctx.buffer.byteLength
        guard bufLen > 0,
              let bytes = try? await ctx.buffer.read(byteRange: 0 ..< bufLen),
              let content = String(bytes: bytes, encoding: .utf8)
        else { return }

        let ns = content as NSString
        guard let regex = try? NSRegularExpression(pattern: "[ \\t]++$", options: .anchorsMatchLines) else { return }
        let matches = regex.matches(in: content, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return }

        var parts: [EditCommand] = []
        for match in matches {
            let absStart = utf8PrefixByteLength(ns, upTo: match.range.location)
            let absEnd = utf8PrefixByteLength(ns, upTo: match.range.location + match.range.length)
            guard absStart < absEnd else { continue }
            let removed = Array(ns.substring(with: match.range).utf8)
            parts.append(EditCommand(range: absStart ..< absEnd, removedBytes: removed, insertedBytes: [],
                                     timestamp: ContinuousClock.now))
        }
        guard !parts.isEmpty else { return }

        let selections = ctx.editor.selections.items
        let sels = finalSelections(afterApplying: parts, startingFrom: selections)
        await apply(parts, label: "Trim Trailing Whitespace", finalSelections: sels, ifRevision: rev)
    }
}

#else

@MainActor
public final class LineOpsFeature: AppFeature {
    public init() {}
}

#endif
