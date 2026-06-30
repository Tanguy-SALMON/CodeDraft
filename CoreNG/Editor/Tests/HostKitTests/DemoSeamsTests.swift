import XCTest
@testable import HostKit
import BufferKit
import EditKit
import SearchKit
import HighlightKit

// DemoSeamsTests — exercises the non-UI HostKit seams used by DemoAddon.
// Uses HostKit public API only; no AppKit, no AppShell, no engine internals.
final class DemoSeamsTests: XCTestCase {

    // MARK: 1. Command register → query
    @MainActor func testCommandRegisterAndQuery() {
        let reg = CommandRegistry()
        var ran = false
        reg.register([Command(id: "demo.hello", title: "Demo Hello", subtitle: "test cmd", run: { ran = true })])
        let cmd = reg.command(id: "demo.hello")
        XCTAssertNotNil(cmd)
        XCTAssertEqual(cmd?.title, "Demo Hello")
        XCTAssertEqual(cmd?.subtitle, "test cmd")
        cmd?.run()
        XCTAssertTrue(ran)
    }

    @MainActor func testCommandUnregisterRemovesFromAll() {
        let reg = CommandRegistry()
        reg.register([Command(id: "a", title: "A", run: {}), Command(id: "b", title: "B", run: {})])
        XCTAssertEqual(reg.all().count, 2)
        reg.unregister(ids: ["a"])
        XCTAssertNil(reg.command(id: "a"))
        XCTAssertEqual(reg.all().count, 1)
    }

    // MARK: 2. Open route — interceptor chain
    func testOpenRoutePassesThrough() async {
        let router = OpenRouter()
        let url = URL(fileURLWithPath: "/some/file.txt")
        let outcome = await router.route(url)
        if case .openText(let u) = outcome {
            XCTAssertEqual(u, url)
        } else {
            XCTFail("Expected .openText, got \(outcome)")
        }
    }

    func testOpenRouteInterceptorHandles() async {
        let router = OpenRouter()
        router.add(AlwaysHandledInterceptor())
        let outcome = await router.route(URL(fileURLWithPath: "/any.demo"))
        if case .handled = outcome { } else {
            XCTFail("Expected .handled")
        }
    }

    func testOpenRouteInterceptorTransforms() async {
        let router = OpenRouter()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test_\(UUID().uuidString).txt")
        try? "transformed".write(to: tmp, atomically: true, encoding: .utf8)
        router.add(TransformInterceptor(temp: tmp))
        let outcome = await router.route(URL(fileURLWithPath: "/file.demo"))
        if case .openTransformed(let t, let name, _) = outcome {
            XCTAssertEqual(t, tmp)
            XCTAssertEqual(name, "display")
        } else {
            XCTFail("Expected .openTransformed, got \(outcome)")
        }
        try? FileManager.default.removeItem(at: tmp)
    }

    func testInterceptorSkipsNonMatching() async {
        let router = OpenRouter()
        router.add(DemoExtensionInterceptor())
        let url = URL(fileURLWithPath: "/file.txt")
        let outcome = await router.route(url)
        if case .openText(let u) = outcome {
            XCTAssertEqual(u, url)
        } else {
            XCTFail("Expected .openText for non-matching extension")
        }
    }

    // MARK: 3. Lifecycle emit / observe
    func testLifecycleEmitObserve() async {
        let lc = DocumentLifecycle()
        let exp = expectation(description: "didOpen received")
        let events = lc.events  // register continuation before emit (no race)
        let task = Task {
            for await event in events {
                if event == .didOpen { exp.fulfill(); break }
            }
        }
        lc.emit(.didOpen)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
    }

    func testLifecycleMultipleEvents() async {
        let lc = DocumentLifecycle()
        var received: [DocumentEvent] = []
        let exp = expectation(description: "3 events")
        exp.expectedFulfillmentCount = 3
        let events = lc.events  // register continuation before emit (no race)
        let task = Task {
            for await event in events {
                received.append(event)
                exp.fulfill()
                if received.count >= 3 { break }
            }
        }
        lc.emit(.didOpen)
        lc.emit(.willSave)
        lc.emit(.didSave)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
        XCTAssertEqual(received, [.didOpen, .willSave, .didSave])
    }

    func testWillCloseEventEmitted() async {
        let lc = DocumentLifecycle()
        let exp = expectation(description: "willClose")
        let events = lc.events  // register continuation before emit (no race)
        let task = Task {
            for await event in events {
                if event == .willClose { exp.fulfill(); break }
            }
        }
        lc.emit(.willClose)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
    }

    // MARK: 4. Decoration add + shift
    func testDecorationAddAndShift() {
        let store = DecorationStore()
        let tint = ThemeColor(r: 0.4, g: 0.6, b: 1.0, a: 1.0)
        store.add(Decoration(id: "gutter0", range: 0..<1, kind: .gutterMarker(symbolName: "sparkles", tint: tint)))
        let before = store.decorations(in: 0..<10)
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(before.first?.id, "gutter0")

        // Insert 5 bytes before the decoration
        store.applyEdit(editRange: 0..<0, insertedLength: 5)
        let after = store.decorations(in: 0..<20)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.range, 5..<6, "decoration should shift right by 5")
    }

    @MainActor func testDecorationRevert() {
        let store = DecorationStore()
        var reverted = false
        store.add(Decoration(id: "rev", range: 0..<5, kind: .background(tint: ThemeColor(r: 1, g: 0, b: 0)), revert: {
            reverted = true
        }))
        let resolved = store.decorations(in: 0..<10)
        XCTAssertEqual(resolved.count, 1)
        // Simulate click-to-revert
        resolved.first?.revert?()
        XCTAssertTrue(reverted)
    }

    func testDecorationDroppedWhenFullyDeleted() {
        let store = DecorationStore()
        store.add(Decoration(id: "x", range: 5..<10, kind: .background(tint: ThemeColor(r: 0, g: 0, b: 1))))
        store.applyEdit(editRange: 5..<10, insertedLength: 0)
        XCTAssertTrue(store.decorations(in: 0..<100).isEmpty)
    }

    // MARK: 5. Text-change provenance
    func testTextChangeProvenanceUser() async {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        let exp = expectation(description: "user change")
        let task = Task {
            for await batch in stream.stream {
                if let first = batch.first, first.provenance == .user {
                    exp.fulfill(); break
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("hello".utf8), timestamp: .now)
        try? await editor.applyEdit([cmd], provenance: .user, emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
    }

    func testTextChangeProvenanceProgrammatic() async {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        let exp = expectation(description: "programmatic change")
        let task = Task {
            for await batch in stream.stream {
                if let first = batch.first, first.provenance == .programmatic(tag: "demo") {
                    exp.fulfill(); break
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("world".utf8), timestamp: .now)
        try? await editor.applyEdit([cmd], provenance: .programmatic(tag: "demo"), emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
    }

    func testTextChangeStreamDeliversBatch() async {
        let buf = DocumentBuffer.empty()
        let editor = EditSession(buffer: buf)
        let stream = TextChangeStream()
        let exp = expectation(description: "batch received")
        let task = Task {
            for await batch in stream.stream {
                if !batch.isEmpty { exp.fulfill(); break }
            }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let cmd = EditCommand(range: 0..<0, removedBytes: [], insertedBytes: Array("a".utf8), timestamp: .now)
        try? await editor.applyEdit([cmd], provenance: .user, emittingTo: stream)
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
    }
}

// MARK: Test helpers

private struct AlwaysHandledInterceptor: OpenInterceptor {
    func intercept(_ url: URL) async -> OpenOutcome? { .handled }
}

private struct TransformInterceptor: OpenInterceptor {
    let temp: URL
    func intercept(_ url: URL) async -> OpenOutcome? {
        .openTransformed(temp: temp, displayName: "display", syntax: nil)
    }
}

private struct DemoExtensionInterceptor: OpenInterceptor {
    func intercept(_ url: URL) async -> OpenOutcome? {
        guard url.pathExtension == "demo" else { return nil }
        return .handled
    }
}
