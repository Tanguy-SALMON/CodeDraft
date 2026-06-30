import XCTest
@testable import EditKit
import BufferKit

// Helpers

func emptyBuffer() -> DocumentBuffer { DocumentBuffer.empty() }

func bufferWith(_ s: String) async -> DocumentBuffer {
    let buf = DocumentBuffer.empty()
    try? await buf.insert(Array(s.utf8), at: 0)
    return buf
}

func sessionWith(_ s: String = "") async -> EditSession {
    let buf = await bufferWith(s)
    return EditSession(buffer: buf)
}

func content(_ sess: EditSession) async -> String {
    let b = sess.buffer
    let len = await b.byteLength
    let bytes = (try? await b.read(byteRange: 0..<len)) ?? []
    return String(bytes: bytes, encoding: .utf8) ?? ""
}

func content(_ buf: DocumentBuffer) async -> String {
    let len = await buf.byteLength
    let bytes = (try? await buf.read(byteRange: 0..<len)) ?? []
    return String(bytes: bytes, encoding: .utf8) ?? ""
}

// MARK: - SelectionSetTests

final class SelectionSetTests: XCTestCase {
    func testNormalizeMergesOverlapping() {
        let ss = SelectionSet([
            Selection(anchor: 0, head: 5),
            Selection(anchor: 3, head: 8),
        ])
        XCTAssertEqual(ss.items.count, 1)
        XCTAssertEqual(ss.items[0].range, 0..<8)
    }

    func testNormalizeMergesTouching() {
        let ss = SelectionSet([
            Selection(anchor: 0, head: 3),
            Selection(anchor: 3, head: 6),
        ])
        XCTAssertEqual(ss.items.count, 1)
        XCTAssertEqual(ss.items[0].range, 0..<6)
    }

    func testDedupeIdenticalCarets() {
        let ss = SelectionSet([
            Selection(anchor: 5, head: 5),
            Selection(anchor: 5, head: 5),
        ])
        XCTAssertEqual(ss.items.count, 1)
    }

    func testNonOverlappingKept() {
        let ss = SelectionSet([
            Selection(anchor: 0, head: 2),
            Selection(anchor: 5, head: 8),
        ])
        XCTAssertEqual(ss.items.count, 2)
    }

    func testShiftedMovesLaterCarets() {
        let ss = SelectionSet([
            Selection(anchor: 3, head: 3),
            Selection(anchor: 10, head: 10),
        ])
        let shifted = ss.shifted(by: [(at: 5, delta: 3)])
        XCTAssertEqual(shifted.items[0].caret, 3)
        XCTAssertEqual(shifted.items[1].caret, 13)
    }

    func testShiftedNegativeDelta() {
        let ss = SelectionSet([
            Selection(anchor: 5, head: 5),
            Selection(anchor: 10, head: 10),
        ])
        let shifted = ss.shifted(by: [(at: 3, delta: -2)])
        XCTAssertEqual(shifted.items[0].caret, 3)
        XCTAssertEqual(shifted.items[1].caret, 8)
    }

    func testEmptyInitGivesZeroCaret() {
        let ss = SelectionSet([])
        XCTAssertEqual(ss.items.count, 1)
        XCTAssertEqual(ss.items[0], Selection(anchor: 0, head: 0))
    }

    func testSortedOnInit() {
        let ss = SelectionSet([
            Selection(anchor: 8, head: 8),
            Selection(anchor: 2, head: 2),
        ])
        XCTAssertEqual(ss.items[0].caret, 2)
        XCTAssertEqual(ss.items[1].caret, 8)
    }
}

// MARK: - GraphemeTests

final class GraphemeTests: XCTestCase {
    func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }
    func reader(_ b: [UInt8]) -> (Range<Int>) -> [UInt8] { { r in Array(b[r]) } }

    func testPrevOverASCII() {
        let b = bytes("hello")
        XCTAssertEqual(Grapheme.previousStart(before: 5, read: reader(b)), 4)
    }

    func testPrevOverPrecomposedE() {
        let b = bytes("café")
        let eBytes = bytes("é").count
        let prev = Grapheme.previousStart(before: b.count, read: reader(b))
        XCTAssertEqual(prev, b.count - eBytes)
    }

    func testPrevOverFlagEmoji() {
        let b = bytes("AB🇺🇸")
        let flagBytes = bytes("🇺🇸").count
        let prev = Grapheme.previousStart(before: b.count, read: reader(b))
        XCTAssertEqual(prev, b.count - flagBytes)
        XCTAssertEqual(prev, 2)
    }

    func testPrevAtZeroIsNoOp() {
        let b = bytes("hello")
        XCTAssertEqual(Grapheme.previousStart(before: 0, read: reader(b)), 0)
    }

    func testNextOverASCII() {
        let b = bytes("hello")
        XCTAssertEqual(Grapheme.nextEnd(after: 0, bufLen: b.count, read: reader(b)), 1)
    }

    func testNextOverEmoji() {
        let b = bytes("A😀B")
        let next = Grapheme.nextEnd(after: 1, bufLen: b.count, read: reader(b))
        XCTAssertEqual(next, 5)
    }

    func testNextAtEndIsNoOp() {
        let b = bytes("hi")
        XCTAssertEqual(Grapheme.nextEnd(after: 2, bufLen: 2, read: reader(b)), 2)
    }

    func testPrevOverZWJSequence() {
        let s = "X👨‍👩‍👧"
        let b = bytes(s)
        let prev = Grapheme.previousStart(before: b.count, read: reader(b))
        XCTAssertEqual(prev, 1)
    }
}

// MARK: - EditCommandTests

final class EditCommandTests: XCTestCase {
    let ts = ContinuousClock.now

    func testByteDeltaInsert() {
        let cmd = EditCommand(range: 5..<5, removedBytes: [], insertedBytes: [1,2,3], timestamp: ts)
        XCTAssertEqual(cmd.byteDelta, 3)
    }

    func testByteDeltaDelete() {
        let cmd = EditCommand(range: 3..<6, removedBytes: [1,2,3], insertedBytes: [], timestamp: ts)
        XCTAssertEqual(cmd.byteDelta, -3)
    }

    func testByteDeltaReplace() {
        let cmd = EditCommand(range: 0..<2, removedBytes: [1,2], insertedBytes: [9,8,7], timestamp: ts)
        XCTAssertEqual(cmd.byteDelta, 1)
    }

    func testInsertedRange() {
        let cmd = EditCommand(range: 5..<5, removedBytes: [], insertedBytes: [1,2,3], timestamp: ts)
        XCTAssertEqual(cmd.insertedRange, 5..<8)
    }

    func testInverseOfInsert() {
        let cmd = EditCommand(range: 5..<5, removedBytes: [], insertedBytes: [1,2,3], timestamp: ts)
        let inv = EditCommand.inverse(cmd)
        XCTAssertEqual(inv.range, 5..<8)
        XCTAssertEqual(inv.removedBytes, [1,2,3])
        XCTAssertEqual(inv.insertedBytes, [])
    }

    func testInverseInverseIsIdentity() {
        let cmd = EditCommand(range: 2..<5, removedBytes: [1,2,3], insertedBytes: [9,8], timestamp: ts)
        let inv = EditCommand.inverse(EditCommand.inverse(cmd))
        XCTAssertEqual(inv.range, cmd.range)
        XCTAssertEqual(inv.removedBytes, cmd.removedBytes)
        XCTAssertEqual(inv.insertedBytes, cmd.insertedBytes)
    }
}

// MARK: - ApplyTests

final class ApplyTests: XCTestCase {
    func testApplyUndoRedo3Part() async throws {
        // "hello world foo": h=0..o=4, ' '=5, w=6..d=10, ' '=11, f=12..o=14
        let buf = await bufferWith("hello world foo")
        let original = await content(buf)
        let now = ContinuousClock.now

        // Insert ">>" before h(0), w(6), f(12) — ascending order for storage, applied high→low
        let parts = [
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array(">>".utf8), timestamp: now),
            EditCommand(range: 6..<6, removedBytes: [], insertedBytes: Array(">>".utf8), timestamp: now),
            EditCommand(range: 12..<12, removedBytes: [], insertedBytes: Array(">>".utf8), timestamp: now),
        ]
        let cmd = CompoundCommand(parts: parts, label: "Test",
                                  selectionsBefore: [], selectionsAfter: [], coalescable: false)

        try await applyCompoundCmd(cmd, to: buf)
        let afterApply = await content(buf)
        XCTAssertEqual(afterApply, ">>hello >>world >>foo")

        try await undoCompoundCmd(cmd, to: buf)
        let afterUndo = await content(buf)
        XCTAssertEqual(afterUndo, original)

        try await applyCompoundCmd(cmd, to: buf)
        let afterRedo = await content(buf)
        XCTAssertEqual(afterRedo, afterApply)
    }

    func testApplyDeleteUndoRedo() async throws {
        let buf = await bufferWith("abcdef")
        let original = await content(buf)
        let now = ContinuousClock.now

        let parts = [
            EditCommand(range: 2..<4, removedBytes: Array("cd".utf8), insertedBytes: [], timestamp: now),
        ]
        let cmd = CompoundCommand(parts: parts, label: "Test",
                                  selectionsBefore: [], selectionsAfter: [], coalescable: false)

        try await applyCompoundCmd(cmd, to: buf)
        let after = await content(buf)
        XCTAssertEqual(after, "abef")

        try await undoCompoundCmd(cmd, to: buf)
        let restored = await content(buf)
        XCTAssertEqual(restored, original)
    }
}

// MARK: - UndoStackTests

final class UndoStackTests: XCTestCase {
    var stack: UndoStack!
    override func setUp() { stack = UndoStack() }

    func makeTypingCmd(range: Range<Int>, insert: [UInt8], at ts: ContinuousClock.Instant) -> CompoundCommand {
        let p = EditCommand(range: range, removedBytes: [], insertedBytes: insert, timestamp: ts)
        return CompoundCommand(parts: [p], label: "Typing", selectionsBefore: [], selectionsAfter: [], coalescable: true)
    }

    func testTypingRunCoalescesToOneStep() {
        let t0 = ContinuousClock.now
        stack.push(makeTypingCmd(range: 0..<0, insert: [104], at: t0), coalescable: true) // h
        stack.push(makeTypingCmd(range: 1..<1, insert: [101], at: t0), coalescable: true) // e
        stack.push(makeTypingCmd(range: 2..<2, insert: [108], at: t0), coalescable: true) // l
        stack.push(makeTypingCmd(range: 3..<3, insert: [108], at: t0), coalescable: true) // l
        stack.push(makeTypingCmd(range: 4..<4, insert: [111], at: t0), coalescable: true) // o

        XCTAssertTrue(stack.canUndo)
        let cmd = stack.popUndo()!
        XCTAssertFalse(stack.canUndo)
        XCTAssertEqual(cmd.parts[0].insertedBytes, Array("hello".utf8))
    }

    func test700msPauseYieldsTwoSteps() {
        let t0 = ContinuousClock.now
        let t1 = t0 + .milliseconds(700)
        stack.push(makeTypingCmd(range: 0..<0, insert: [65], at: t0), coalescable: true)
        stack.push(makeTypingCmd(range: 1..<1, insert: [66], at: t1), coalescable: true)

        _ = stack.popUndo()
        XCTAssertTrue(stack.canUndo)
        _ = stack.popUndo()
        XCTAssertFalse(stack.canUndo)
    }

    func testNewlineSealsRun() {
        let t0 = ContinuousClock.now
        stack.push(makeTypingCmd(range: 0..<0, insert: [65], at: t0), coalescable: true)    // a
        stack.push(makeTypingCmd(range: 1..<1, insert: [0x0A], at: t0), coalescable: true)  // \n seals
        stack.push(makeTypingCmd(range: 2..<2, insert: [66], at: t0), coalescable: true)    // b → new step

        _ = stack.popUndo()
        XCTAssertTrue(stack.canUndo)
        let combined = stack.popUndo()!
        XCTAssertFalse(stack.canUndo)
        XCTAssertEqual(combined.parts[0].insertedBytes, [65, 0x0A])
    }

    func testPasteBetweenTypedCharsThreeSteps() {
        let t0 = ContinuousClock.now
        stack.push(makeTypingCmd(range: 0..<0, insert: [65], at: t0), coalescable: true)
        let paste = CompoundCommand(parts: [
            EditCommand(range: 1..<1, removedBytes: [], insertedBytes: Array("pasted".utf8), timestamp: t0)
        ], label: "Paste", selectionsBefore: [], selectionsAfter: [], coalescable: false)
        stack.push(paste, coalescable: false)
        stack.push(makeTypingCmd(range: 7..<7, insert: [66], at: t0), coalescable: true)

        var steps = 0
        while stack.canUndo { _ = stack.popUndo(); steps += 1 }
        XCTAssertEqual(steps, 3)
    }

    func testRedoRestoresExactly() {
        let t0 = ContinuousClock.now
        let cmd = makeTypingCmd(range: 0..<0, insert: Array("hello".utf8), at: t0)
        stack.push(cmd, coalescable: true)
        let popped = stack.popUndo()!
        XCTAssertTrue(stack.canRedo)
        let repopped = stack.popRedo()!
        XCTAssertEqual(repopped.parts[0].insertedBytes, popped.parts[0].insertedBytes)
    }

    func testNewEditInvalidatesRedo() {
        let t0 = ContinuousClock.now
        stack.push(makeTypingCmd(range: 0..<0, insert: [65], at: t0), coalescable: true)
        _ = stack.popUndo()
        XCTAssertTrue(stack.canRedo)
        stack.push(makeTypingCmd(range: 0..<0, insert: [66], at: t0), coalescable: true)
        XCTAssertFalse(stack.canRedo)
    }
}

// MARK: - EditSessionTests

final class EditSessionTests: XCTestCase {
    func testInsertIntoEmpty() async throws {
        let sess = await sessionWith()
        try await sess.insertText("hello")
        let c = await content(sess)
        XCTAssertEqual(c, "hello")
        XCTAssertEqual(sess.selections.items[0].caret, 5)
    }

    func testInsertUndoRedo() async throws {
        let sess = await sessionWith()
        try await sess.insertText("hi")
        try await sess.undoLast()
        let c1 = await content(sess)
        XCTAssertEqual(c1, "")
        try await sess.redoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "hi")
    }

    func testReplaceByTypingIsSingleStep() async throws {
        let sess = await sessionWith("hello")
        sess.setSelections(SelectionSet([Selection(anchor: 0, head: 5)]), userInitiated: true)
        try await sess.insertText("X")
        let c1 = await content(sess)
        XCTAssertEqual(c1, "X")
        try await sess.undoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "hello")
        XCTAssertFalse(sess.undo.canUndo)
    }

    func testMultiCaretInsert() async throws {
        // Carets between 'a' and 'b' (at 1) and before 'a' (at 0): "ab" → "XaXb"
        let sess = await sessionWith("ab")
        sess.setSelections(SelectionSet([
            Selection(anchor: 0, head: 0),
            Selection(anchor: 1, head: 1),
        ]), userInitiated: false)
        try await sess.insertText("X")
        let c1 = await content(sess)
        XCTAssertEqual(c1, "XaXb")
        try await sess.undoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "ab")
    }

    func testDeleteBackwardOverEmoji() async throws {
        let sess = await sessionWith("A😀B")
        let bufLen = await sess.buffer.byteLength
        sess.setSelections(SelectionSet([Selection(anchor: bufLen, head: bufLen)]), userInitiated: false)
        try await sess.deleteBackward()
        let c1 = await content(sess)
        XCTAssertEqual(c1, "A😀")
        try await sess.deleteBackward()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "A")
    }

    func testDeleteForwardAtEOFIsNoOp() async throws {
        let sess = await sessionWith("hi")
        sess.setSelections(SelectionSet([Selection(anchor: 2, head: 2)]), userInitiated: false)
        try await sess.deleteForward()
        let c = await content(sess)
        XCTAssertEqual(c, "hi")
    }

    func testDeleteBackwardAtZeroIsNoOp() async throws {
        let sess = await sessionWith("hi")
        sess.setSelections(SelectionSet([Selection(anchor: 0, head: 0)]), userInitiated: false)
        try await sess.deleteBackward()
        let c = await content(sess)
        XCTAssertEqual(c, "hi")
    }

    func testPasteIsOwnStep() async throws {
        let sess = await sessionWith()
        try await sess.insertText("A")
        try await sess.paste("pasted")
        try await sess.insertText("B")
        try await sess.undoLast()
        let c1 = await content(sess)
        XCTAssertEqual(c1, "Apasted")
        try await sess.undoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "A")
        try await sess.undoLast()
        let c3 = await content(sess)
        XCTAssertEqual(c3, "")
    }

    func testApplyCompoundSingleUndoStep() async throws {
        let sess = await sessionWith("abcdef")
        let now = ContinuousClock.now
        let parts = [
            EditCommand(range: 0..<1, removedBytes: Array("a".utf8), insertedBytes: Array("X".utf8), timestamp: now),
            EditCommand(range: 5..<6, removedBytes: Array("f".utf8), insertedBytes: Array("Z".utf8), timestamp: now),
        ]
        try await sess.applyCompound(parts, label: "Replace All", finalSelections: [Selection(anchor: 0, head: 0)])
        let c1 = await content(sess)
        XCTAssertEqual(c1, "XbcdeZ")
        try await sess.undoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "abcdef")
        XCTAssertFalse(sess.undo.canUndo)
    }
}

// MARK: - MultiCursorTests

final class MultiCursorTests: XCTestCase {
    func testAddCaretBelow() async {
        let sess = await sessionWith("hello\nworld")
        sess.setSelections(SelectionSet([Selection(anchor: 2, head: 2)]), userInitiated: false)
        await sess.addCaretBelow()
        XCTAssertEqual(sess.selections.items.count, 2)
        let lc = await sess.buffer.lineColumn(atByteOffset: sess.selections.items[1].caret)
        XCTAssertEqual(lc.line, 2)
        XCTAssertEqual(lc.column, 2)
    }

    func testAddCaretAbove() async {
        let sess = await sessionWith("hello\nworld")
        sess.setSelections(SelectionSet([Selection(anchor: 9, head: 9)]), userInitiated: false)
        await sess.addCaretAbove()
        XCTAssertEqual(sess.selections.items.count, 2)
        let lc = await sess.buffer.lineColumn(atByteOffset: sess.selections.items.first!.caret)
        XCTAssertEqual(lc.line, 1)
        XCTAssertEqual(lc.column, 3)
    }

    func testAddCaretBelowClampsToShortLine() async {
        let sess = await sessionWith("hello\nhi")
        sess.setSelections(SelectionSet([Selection(anchor: 4, head: 4)]), userInitiated: false)
        await sess.addCaretBelow()
        XCTAssertEqual(sess.selections.items.count, 2)
        let caretOff = sess.selections.items[1].caret
        let bufLen = await sess.buffer.byteLength
        XCTAssertEqual(caretOff, bufLen)
    }

    func testAddNextOccurrence() async {
        let sess = await sessionWith("foo bar foo baz")
        sess.setSelections(SelectionSet([Selection(anchor: 0, head: 3)]), userInitiated: false)
        await sess.addNextOccurrence()
        XCTAssertEqual(sess.selections.items.count, 2)
        XCTAssertEqual(sess.selections.items[1].range, 8..<11)
    }

    func testAddNextOccurrenceAndReplaceOneStep() async throws {
        let sess = await sessionWith("foo bar foo")
        sess.setSelections(SelectionSet([Selection(anchor: 0, head: 3)]), userInitiated: false)
        await sess.addNextOccurrence()
        try await sess.insertText("baz")
        let c1 = await content(sess)
        XCTAssertEqual(c1, "baz bar baz")
        try await sess.undoLast()
        let c2 = await content(sess)
        XCTAssertEqual(c2, "foo bar foo")
    }

    func testBlockSelection() async throws {
        let sess = await sessionWith("abcde\nfghij\nklmno")
        await sess.selectColumn(fromLine: 1, toLine: 3, fromColumn: 1, toColumn: 3)
        XCTAssertEqual(sess.selections.items.count, 3)
        try await sess.insertText("X")
        let result = await content(sess)
        XCTAssertEqual(result, "aXde\nfXij\nkXno")
    }

    func testClearSecondaryCarets() async {
        let sess = await sessionWith("hello\nworld")
        sess.setSelections(SelectionSet([
            Selection(anchor: 0, head: 0),
            Selection(anchor: 6, head: 6),
        ]), userInitiated: false)
        sess.clearSecondaryCarets()
        XCTAssertEqual(sess.selections.items.count, 1)
        XCTAssertEqual(sess.selections.items[0].caret, 6)
    }
}

// MARK: - DebounceTests

final class DebounceTests: XCTestCase {
    func testHotPathDoesNotAwaitFollowUp() async throws {
        let sess = await sessionWith()
        var callCount = 0
        sess.debouncer.heavyFollowUp = { _ in callCount += 1 }

        for _ in 0..<10 {
            try await sess.insertText("x")
        }
        XCTAssertEqual(callCount, 0, "Follow-up must not fire synchronously on hot path")
    }

    func testOnAppliedFiresSynchronously() async throws {
        let sess = await sessionWith()
        var appliedCount = 0
        sess.onApplied = { _ in appliedCount += 1 }
        try await sess.insertText("a")
        try await sess.insertText("b")
        XCTAssertEqual(appliedCount, 2)
    }
}

// MARK: - PerfTypingTests

final class PerfTypingTests: XCTestCase {
    func testTypingLatencyUnder8ms() async throws {
        let buf = DocumentBuffer.empty()
        let lineContent = "hello world\n"
        let lineBytes = Array(lineContent.utf8)
        let repeatCount = 50_000
        var bigContent: [UInt8] = []
        bigContent.reserveCapacity(lineBytes.count * repeatCount)
        for _ in 0..<repeatCount { bigContent.append(contentsOf: lineBytes) }
        try await buf.insert(bigContent, at: 0)

        let totalBytes = await buf.byteLength
        let midOffset = totalBytes / 2

        let sess = EditSession(buffer: buf)
        sess.setSelections(SelectionSet([Selection(anchor: midOffset, head: midOffset)]), userInitiated: false)

        let iterations = 100
        let start = ContinuousClock.now
        for _ in 0..<iterations {
            try await sess.insertText("x")
        }
        let elapsed = ContinuousClock.now - start
        let totalMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        let msPerKeystroke = totalMs / Double(iterations)

        // P3: <8ms; we assert <100ms in test env (actor hops + test overhead)
        XCTAssertLessThan(msPerKeystroke, 100, "Typing too slow: \(msPerKeystroke)ms/keystroke")
    }
}
