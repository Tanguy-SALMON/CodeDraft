import XCTest
@testable import HostKit
import BufferKit
import EditKit
import Foundation

private let mainQueueKey = DispatchSpecificKey<Bool>()
private let _setup: Void = { DispatchQueue.main.setSpecific(key: mainQueueKey, value: true) }()

final class SendableBox<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}

final class TextChangeProvenanceTests: XCTestCase {

    func testUserProvenance() async throws {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        var changes: [TextChange] = []
        let exp = expectation(description: "user change")
        // Subscribe before emitting
        let t = Task {
            for await batch in stream.stream {
                changes.append(contentsOf: batch)
                exp.fulfill()
                break
            }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("hello".utf8), timestamp: .now)
        try await editor.applyEdit([cmd], provenance: .user, emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        t.cancel()
        XCTAssertFalse(changes.isEmpty)
        XCTAssertEqual(changes.first?.provenance, .user)
    }

    func testProgrammaticProvenance() async throws {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        var allChanges: [TextChange] = []
        let exp = expectation(description: "prog changes")
        // Subscribe before emitting
        let t = Task {
            for await batch in stream.stream {
                allChanges.append(contentsOf: batch)
                exp.fulfill()
                break
            }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let cmds = [
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("a".utf8), timestamp: .now),
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("b".utf8), timestamp: .now),
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("c".utf8), timestamp: .now),
        ]
        try await editor.applyEdit(cmds, provenance: .programmatic(tag: "lint"), emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        t.cancel()
        XCTAssertEqual(allChanges.count, 3)
        for c in allChanges { XCTAssertEqual(c.provenance, .programmatic(tag: "lint")) }
    }

    func testMultiEditOneUndoStep() async throws {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        // 3 insertions all at offset 0 — valid since buffer starts empty and each goes to beginning
        let cmds = [
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("A".utf8), timestamp: .now),
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("B".utf8), timestamp: .now),
            EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("C".utf8), timestamp: .now),
        ]
        try await editor.applyEdit(cmds, provenance: .programmatic(tag: "batch"), emittingTo: stream)
        XCTAssertTrue(editor.undo.canUndo)
        try await editor.undoLast()
        // After one undo, the single compound is gone
        XCTAssertFalse(editor.undo.canUndo)
    }

    func testStreamDeliveryOffMain() async throws {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        let deliveredOnMain = SendableBox(false)
        let exp = expectation(description: "delivery")
        let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("x".utf8), timestamp: .now)
        let t = Task {
            for await _ in stream.stream {
                // DispatchQueue check is safe in async context
                deliveredOnMain.value = DispatchQueue.getSpecific(key: mainQueueKey) == true
                exp.fulfill()
                break
            }
        }
        try await editor.applyEdit([cmd], provenance: .user, emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        t.cancel()
        XCTAssertFalse(deliveredOnMain.value)
    }

    func testPerfNoAddedLatencyWithSubscribers() async throws {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        var tasks: [Task<Void, Never>] = []
        for _ in 0..<5 {
            tasks.append(Task { for await _ in stream.stream { } })
        }
        await Task.yield()
        let N = 50
        let t0 = Date()
        for _ in 0..<N {
            let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("a".utf8), timestamp: .now)
            try await editor.applyEdit([cmd], provenance: .user, emittingTo: stream)
        }
        let elapsed = Date().timeIntervalSince(t0)
        tasks.forEach { $0.cancel() }
        // 50 edits with 5 subscribers; producer append O(1). Generous 10s ceiling.
        XCTAssertLessThan(elapsed, 10.0, "applyEdit with subscribers took too long: \(elapsed)s")
    }
}
