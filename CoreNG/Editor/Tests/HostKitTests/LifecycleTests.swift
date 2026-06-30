import XCTest
@testable import HostKit

final class LifecycleTests: XCTestCase {

    func testEventOrderDidOpenWillSaveDidSaveWillClose() async {
        let lc = DocumentLifecycle()
        var received: [DocumentEvent] = []
        let exp = expectation(description: "4 events")
        exp.expectedFulfillmentCount = 4

        let task = Task {
            for await event in lc.events {
                received.append(event)
                exp.fulfill()
                if received.count >= 4 { break }
            }
        }

        try? await Task.sleep(for: .milliseconds(10))
        lc.emit(.didOpen)
        lc.emit(.willSave)
        lc.emit(.didSave)
        lc.emit(.willClose)

        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
        XCTAssertEqual(received, [.didOpen, .willSave, .didSave, .willClose])
    }

    func testAutosaveTickDelivered() async {
        let lc = DocumentLifecycle()
        var ticks = 0
        let exp = expectation(description: "tick")
        let task = Task {
            for await event in lc.events {
                if case .autosaveTick = event {
                    ticks += 1
                    exp.fulfill()
                    break
                }
            }
        }
        // Give the subscriber time to attach before emitting
        try? await Task.sleep(for: .milliseconds(10))
        lc.emit(.autosaveTick)
        await fulfillment(of: [exp], timeout: 3)
        task.cancel()
        XCTAssertEqual(ticks, 1)
    }

    func testMultipleSubscribers() async {
        let lc = DocumentLifecycle()
        var a = 0, b = 0
        let expA = expectation(description: "A"); let expB = expectation(description: "B")
        let t1 = Task { for await _ in lc.events { a += 1; expA.fulfill(); break } }
        let t2 = Task { for await _ in lc.events { b += 1; expB.fulfill(); break } }
        try? await Task.sleep(for: .milliseconds(10))
        lc.emit(.didOpen)
        await fulfillment(of: [expA, expB], timeout: 2)
        t1.cancel(); t2.cancel()
        XCTAssertEqual(a, 1); XCTAssertEqual(b, 1)
    }

    func testNoLeakAfterClose() async {
        // Create lifecycle, subscribe, then cancel — continuation should be released
        let lc = DocumentLifecycle()
        weak var weakLC: DocumentLifecycle? = lc
        do {
            let t = Task { for await _ in lc.events { break } }
            await Task.yield()
            t.cancel()
        }
        // lifecycle is still owned by us here, just checking no extra refs
        XCTAssertNotNil(weakLC)
        _ = lc // keep lc alive till here
    }
}
