import XCTest
@testable import HostKit

final class CommandRegistryTests: XCTestCase {

    @MainActor func testRegisterAndQuery() {
        let reg = CommandRegistry()
        let c1 = Command(id: "a", title: "Alpha", run: {})
        let c2 = Command(id: "b", title: "Beta", run: {})
        let c3 = Command(id: "c", title: "Gamma", run: {})
        reg.register([c1, c2, c3])
        XCTAssertEqual(reg.all().count, 3)
        XCTAssertEqual(reg.command(id: "b")?.title, "Beta")
        XCTAssertNil(reg.command(id: "z"))
    }

    @MainActor func testUnregister() {
        let reg = CommandRegistry()
        reg.register([Command(id: "x", title: "X", run: {}), Command(id: "y", title: "Y", run: {})])
        reg.unregister(ids: ["x"])
        XCTAssertEqual(reg.all().count, 1)
        XCTAssertNil(reg.command(id: "x"))
        XCTAssertNotNil(reg.command(id: "y"))
    }

    @MainActor func testIsEnabledPredicate() {
        let reg = CommandRegistry()
        var enabled = true
        let c = Command(id: "t", title: "T", isEnabled: { enabled }, run: {})
        reg.register([c])
        XCTAssertTrue(reg.command(id: "t")!.isEnabled())
        enabled = false
        XCTAssertFalse(reg.command(id: "t")!.isEnabled())
    }

    @MainActor func testChangesStreamFires() async {
        let reg = CommandRegistry()
        var received = 0
        let exp = expectation(description: "2 firings")
        exp.expectedFulfillmentCount = 2
        let task = Task { @MainActor in
            for await _ in reg.changes {
                received += 1
                exp.fulfill()
                if received >= 2 { break }
            }
        }
        await Task.yield()
        reg.register([Command(id: "a", title: "A", run: {})])
        reg.unregister(ids: ["a"])
        await fulfillment(of: [exp], timeout: 2)
        task.cancel()
        XCTAssertGreaterThanOrEqual(received, 2)
    }

    @MainActor func testCommandHasMetadata() {
        let shortcut = KeyShortcut(key: "k", modifiers: 0)
        let c = Command(id: "m", title: "Meta", subtitle: "sub", symbolName: "bolt.fill", shortcut: shortcut, run: {})
        XCTAssertEqual(c.subtitle, "sub")
        XCTAssertEqual(c.symbolName, "bolt.fill")
        XCTAssertEqual(c.shortcut?.key, "k")
    }
}
