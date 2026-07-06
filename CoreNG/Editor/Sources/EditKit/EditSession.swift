import BufferKit

public enum EditSessionError: Error {
    /// The session is locked (file lock) — mutations are rejected at the edit layer.
    case readOnly
}

public final class EditDebouncer {
    private var pending: Range<Int>?
    private var task: Task<Void, Never>?
    public var heavyFollowUp: ((Range<Int>) -> Void)?
    public let idleGap: Duration

    public init(idleGap: Duration = .milliseconds(30)) {
        self.idleGap = idleGap
    }

    public func note(_ r: Range<Int>) {
        pending = pending.map { min($0.lowerBound, r.lowerBound) ..< max($0.upperBound, r.upperBound) } ?? r
        task?.cancel()
        let gap = idleGap
        task = Task { [weak self] in
            try? await Task.sleep(for: gap)
            guard !Task.isCancelled, let self else { return }
            if let r = self.pending {
                // SEAM(PRP-05): incremental re-highlight of changed range
                // SEAM(PRP-07): debounced reflow/wrap recompute
                self.heavyFollowUp?(r)
                self.pending = nil
            }
        }
    }
}

public final class EditSession {
    public let buffer: DocumentBuffer
    public let undo: UndoStack
    public private(set) var selections: SelectionSet
    var selectionDirty = false  // internal so MultiCursor extension can access
    public var onApplied: ((CompoundCommand) -> Void)?
    public let debouncer: EditDebouncer

    /// When true, every mutation entry point throws `EditSessionError.readOnly`. The file-lock
    /// feature sets this so command-driven edits (comment toggle, line ops, snippets,
    /// replace-all…) are blocked at the same depth as typing — `NSTextView.isEditable` only
    /// gates AppKit's own input paths, not programmatic `applyCompound` calls.
    public var isReadOnly = false

    public init(buffer: DocumentBuffer, initialSelections: SelectionSet = SelectionSet([Selection(anchor: 0, head: 0)])) {
        self.buffer = buffer
        self.undo = UndoStack()
        self.selections = initialSelections
        self.debouncer = EditDebouncer()
    }

    // Called by MultiCursor extension and tests
    public func setSelections(_ set: SelectionSet, userInitiated: Bool) {
        selections = set
        if userInitiated { selectionDirty = true }
    }

    // Internal setter for extensions
    func updateSelections(_ set: SelectionSet) {
        selections = set
    }

    public func insertText(_ s: String) async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        let ins = Array(s.utf8)
        let before = selections.items
        var parts: [EditCommand] = []
        let now = ContinuousClock.now
        var coalescable = !selectionDirty

        for sel in selections.items {
            let r = sel.range
            let removed: [UInt8] = r.isEmpty ? [] : (try? await buffer.read(byteRange: r)) ?? []
            if !r.isEmpty { coalescable = false }
            parts.append(EditCommand(range: r, removedBytes: removed, insertedBytes: ins, timestamp: now))
        }

        let after = computeCaretsAfterInsert(parts: parts)
        let cmd = CompoundCommand(parts: parts, label: "Typing",
                                  selectionsBefore: before, selectionsAfter: after,
                                  coalescable: coalescable)
        try await applyCompoundCmd(cmd, to: buffer)
        undo.push(cmd, coalescable: coalescable)
        selections = SelectionSet(after)
        selectionDirty = false
        notifyApplied(cmd)
    }

    public func paste(_ s: String) async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        let ins = Array(s.utf8)
        let before = selections.items
        var parts: [EditCommand] = []
        let now = ContinuousClock.now

        for sel in selections.items {
            let r = sel.range
            let removed: [UInt8] = r.isEmpty ? [] : (try? await buffer.read(byteRange: r)) ?? []
            parts.append(EditCommand(range: r, removedBytes: removed, insertedBytes: ins, timestamp: now))
        }

        let after = computeCaretsAfterInsert(parts: parts)
        let cmd = CompoundCommand(parts: parts, label: "Paste",
                                  selectionsBefore: before, selectionsAfter: after,
                                  coalescable: false)
        try await applyCompoundCmd(cmd, to: buffer)
        undo.push(cmd, coalescable: false)
        selections = SelectionSet(after)
        selectionDirty = false
        notifyApplied(cmd)
    }

    public func deleteBackward() async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        let before = selections.items
        var parts: [EditCommand] = []
        let now = ContinuousClock.now
        var allCarets = true

        for sel in selections.items {
            let r = sel.range
            if r.isEmpty {
                // Pre-fetch window before passing sync closure to Grapheme
                let winSize = 64
                let winLo = max(0, sel.caret - winSize)
                let window: [UInt8] = sel.caret > 0 ? ((try? await buffer.read(byteRange: winLo ..< sel.caret)) ?? []) : []
                let lo = Grapheme.previousStart(before: sel.caret, read: { range in
                    // range is relative to absolute coords; map into window
                    let start = max(range.lowerBound, winLo) - winLo
                    let end = min(range.upperBound, sel.caret) - winLo
                    guard start >= 0, end >= start, end <= window.count else { return [] }
                    return Array(window[start ..< end])
                })
                let range = lo ..< sel.caret
                let removed: [UInt8] = range.isEmpty ? [] : (try? await buffer.read(byteRange: range)) ?? []
                parts.append(EditCommand(range: range, removedBytes: removed, insertedBytes: [], timestamp: now))
            } else {
                allCarets = false
                let removed: [UInt8] = (try? await buffer.read(byteRange: r)) ?? []
                parts.append(EditCommand(range: r, removedBytes: removed, insertedBytes: [], timestamp: now))
            }
        }

        let activeParts = parts.filter { !$0.range.isEmpty }
        guard !activeParts.isEmpty else { return }

        let coalescable = allCarets && !selectionDirty
        let after = computeCaretsAfterDelete(parts: activeParts)
        let label = allCarets ? "Deleting" : "Delete"
        let cmd = CompoundCommand(parts: activeParts, label: label,
                                  selectionsBefore: before, selectionsAfter: after,
                                  coalescable: coalescable)
        try await applyCompoundCmd(cmd, to: buffer)
        undo.push(cmd, coalescable: coalescable)
        selections = SelectionSet(after)
        selectionDirty = false
        notifyApplied(cmd)
    }

    public func deleteForward() async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        let before = selections.items
        var parts: [EditCommand] = []
        let now = ContinuousClock.now
        let bufLen = await buffer.byteLength

        for sel in selections.items {
            let r = sel.range
            if r.isEmpty {
                let winSize = 64
                let winHi = min(bufLen, sel.caret + winSize)
                let window: [UInt8] = sel.caret < bufLen ? ((try? await buffer.read(byteRange: sel.caret ..< winHi)) ?? []) : []
                let hi = Grapheme.nextEnd(after: sel.caret, bufLen: bufLen, read: { range in
                    let start = max(range.lowerBound, sel.caret) - sel.caret
                    let end = min(range.upperBound, winHi) - sel.caret
                    guard start >= 0, end >= start, end <= window.count else { return [] }
                    return Array(window[start ..< end])
                })
                let range = sel.caret ..< hi
                let removed: [UInt8] = range.isEmpty ? [] : (try? await buffer.read(byteRange: range)) ?? []
                parts.append(EditCommand(range: range, removedBytes: removed, insertedBytes: [], timestamp: now))
            } else {
                let removed: [UInt8] = (try? await buffer.read(byteRange: r)) ?? []
                parts.append(EditCommand(range: r, removedBytes: removed, insertedBytes: [], timestamp: now))
            }
        }

        let activeParts = parts.filter { !$0.range.isEmpty }
        guard !activeParts.isEmpty else { return }

        let after = computeCaretsAfterDelete(parts: activeParts)
        let cmd = CompoundCommand(parts: activeParts, label: "Delete",
                                  selectionsBefore: before, selectionsAfter: after,
                                  coalescable: false)
        try await applyCompoundCmd(cmd, to: buffer)
        undo.push(cmd, coalescable: false)
        selections = SelectionSet(after)
        selectionDirty = false
        notifyApplied(cmd)
    }

    public func undoLast() async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        guard let cmd = undo.popUndo() else { return }
        try await undoCompoundCmd(cmd, to: buffer)
        selections = SelectionSet(cmd.selectionsBefore)
        selectionDirty = false
        notifyApplied(cmd)
    }

    public func redoLast() async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        guard let cmd = undo.popRedo() else { return }
        try await applyCompoundCmd(cmd, to: buffer)
        selections = SelectionSet(cmd.selectionsAfter)
        selectionDirty = false
        notifyApplied(cmd)
    }

    // PRP-06/PRP-07 seam: push N pre-built splices as ONE non-coalescable undo step.
    // `ifRevision`: when non-nil, the buffer applies the splices only if it hasn't changed
    // since the caller captured `buffer.revision` — a multi-await feature op passes the
    // revision it read up front so a concurrent edit can't make its ranges splice stale bytes.
    public func applyCompound(_ parts: [EditCommand], label: String, finalSelections: [Selection],
                              ifRevision expectedRevision: UInt64? = nil) async throws {
        guard !isReadOnly else { throw EditSessionError.readOnly }
        let before = selections.items
        let cmd = CompoundCommand(parts: parts, label: label,
                                  selectionsBefore: before, selectionsAfter: finalSelections,
                                  coalescable: false)
        try await applyCompoundCmd(cmd, to: buffer, ifRevision: expectedRevision)
        undo.push(cmd, coalescable: false)
        selections = SelectionSet(finalSelections)
        selectionDirty = false
        notifyApplied(cmd)
    }

    func readBytes(_ range: Range<Int>) async -> [UInt8] {
        (try? await buffer.read(byteRange: range)) ?? []
    }

    private func notifyApplied(_ cmd: CompoundCommand) {
        onApplied?(cmd)
        if let r = changedRange(cmd) { debouncer.note(r) }
    }

    private func changedRange(_ cmd: CompoundCommand) -> Range<Int>? {
        guard let first = cmd.parts.first, let last = cmd.parts.last else { return nil }
        let lo = first.range.lowerBound
        let hi = max(last.range.upperBound, last.insertedRange.upperBound)
        return lo ..< max(lo + 1, hi)
    }

    private func computeCaretsAfterInsert(parts: [EditCommand]) -> [Selection] {
        var out: [Selection] = []
        var cumDelta = 0
        for p in parts {
            let base = p.range.lowerBound + cumDelta
            let newCaret = base + p.insertedBytes.count
            out.append(Selection(anchor: newCaret, head: newCaret))
            cumDelta += p.byteDelta
        }
        return out
    }

    private func computeCaretsAfterDelete(parts: [EditCommand]) -> [Selection] {
        var out: [Selection] = []
        var cumDelta = 0
        for p in parts {
            let newCaret = p.range.lowerBound + cumDelta
            out.append(Selection(anchor: newCaret, head: newCaret))
            cumDelta += p.byteDelta
        }
        return out
    }
}
