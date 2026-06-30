public final class UndoStack {
    public static let coalesceWindow: Duration = .milliseconds(600)

    private var undoStack: [CompoundCommand] = []
    private var redoStack: [CompoundCommand] = []
    private var topSealed = false

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func push(_ cmd: CompoundCommand, coalescable: Bool) {
        redoStack.removeAll()
        if coalescable, cmd.coalescable, !topSealed,
           !undoStack.isEmpty,
           undoStack[undoStack.count - 1].coalescable,
           shouldCoalesce(undoStack[undoStack.count - 1], cmd) {
            merge(at: undoStack.count - 1, with: cmd)
        } else {
            undoStack.append(cmd)
        }
        topSealed = cmd.label == "Typing" && cmd.parts.contains { $0.insertedBytes.contains(0x0A) }
    }

    public func popUndo() -> CompoundCommand? {
        guard let cmd = undoStack.popLast() else { return nil }
        redoStack.append(cmd)
        topSealed = false
        return cmd
    }

    public func popRedo() -> CompoundCommand? {
        guard let cmd = redoStack.popLast() else { return nil }
        undoStack.append(cmd)
        topSealed = false
        return cmd
    }

    private func shouldCoalesce(_ prev: CompoundCommand, _ next: CompoundCommand) -> Bool {
        guard prev.label == next.label,
              prev.label == "Typing" || prev.label == "Deleting",
              prev.parts.count == next.parts.count,
              let pLast = prev.parts.last,
              let nFirst = next.parts.first,
              nFirst.timestamp - pLast.timestamp <= Self.coalesceWindow
        else { return false }

        for (a, b) in zip(prev.parts, next.parts) {
            if prev.label == "Typing" {
                if b.range.lowerBound != a.insertedRange.upperBound { return false }
            } else {
                if b.range.upperBound != a.range.lowerBound { return false }
            }
        }
        return true
    }

    private func merge(at idx: Int, with next: CompoundCommand) {
        var top = undoStack[idx]
        for (i, p) in next.parts.enumerated() {
            let existing = top.parts[i]
            if next.label == "Typing" {
                top.parts[i] = EditCommand(
                    range: existing.range,
                    removedBytes: existing.removedBytes,
                    insertedBytes: existing.insertedBytes + p.insertedBytes,
                    timestamp: p.timestamp
                )
            } else {
                top.parts[i] = EditCommand(
                    range: p.range.lowerBound ..< existing.range.upperBound,
                    removedBytes: p.removedBytes + existing.removedBytes,
                    insertedBytes: [],
                    timestamp: p.timestamp
                )
            }
        }
        top.selectionsAfter = next.selectionsAfter
        undoStack[idx] = top
    }
}
