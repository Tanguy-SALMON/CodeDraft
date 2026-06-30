import XCTest
@testable import HostKit
import HighlightKit

final class DecorationStoreTests: XCTestCase {

    func makeDec(id: String, range: Range<Int>) -> Decoration {
        Decoration(id: id, range: range, kind: .background(tint: ThemeColor(r: 1, g: 0, b: 0)))
    }

    func testAddAndQuery() {
        let store = DecorationStore()
        store.add(makeDec(id: "a", range: 10..<20))
        store.add(makeDec(id: "b", range: 30..<40))
        let visible = store.decorations(in: 5..<35)
        let ids = visible.map { $0.id }.sorted()
        XCTAssertEqual(ids, ["a", "b"])
    }

    func testVisibleRangeExclusion() {
        let store = DecorationStore()
        store.add(makeDec(id: "far", range: 100..<200))
        store.add(makeDec(id: "near", range: 5..<15))
        let visible = store.decorations(in: 0..<20)
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.id, "near")
    }

    func testRemove() {
        let store = DecorationStore()
        store.add(makeDec(id: "x", range: 0..<10))
        store.remove(id: "x")
        XCTAssertTrue(store.decorations(in: 0..<100).isEmpty)
    }

    func testReplace() {
        let store = DecorationStore()
        store.add(makeDec(id: "r", range: 0..<10))
        store.replace(makeDec(id: "r", range: 50..<60))
        let all = store.decorations(in: 0..<100)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.range, 50..<60)
    }

    func testAnchorShiftAfterInsertBefore() {
        let store = DecorationStore()
        store.add(makeDec(id: "d", range: 10..<20))
        // insert 5 bytes at offset 3 (before decoration)
        store.applyEdit(editRange: 3..<3, insertedLength: 5)
        let res = store.decorations(in: 0..<100)
        XCTAssertEqual(res.first?.range, 15..<25)
    }

    func testAnchorUnchangedAfterInsertAfter() {
        let store = DecorationStore()
        store.add(makeDec(id: "d", range: 5..<10))
        // insert 3 bytes at offset 20 (after decoration)
        store.applyEdit(editRange: 20..<20, insertedLength: 3)
        let res = store.decorations(in: 0..<50)
        XCTAssertEqual(res.first?.range, 5..<10)
    }

    func testDeleteThroughDropsDecoration() {
        let store = DecorationStore()
        store.add(makeDec(id: "gone", range: 5..<10))
        // delete 5..<10 entirely
        store.applyEdit(editRange: 5..<10, insertedLength: 0)
        XCTAssertTrue(store.decorations(in: 0..<100).isEmpty)
    }

    func testDeleteBeforeShifts() {
        let store = DecorationStore()
        store.add(makeDec(id: "d", range: 20..<30))
        // delete 5 bytes starting at 0
        store.applyEdit(editRange: 0..<5, insertedLength: 0)
        let res = store.decorations(in: 0..<100)
        XCTAssertEqual(res.first?.range, 15..<25)
    }

    func testInvalidationStreamFires() async {
        let store = DecorationStore()
        let exp = expectation(description: "invalidation")
        // Build the stream synchronously BEFORE emitting so the continuation is
        // registered; AsyncStream's default unbounded buffer then holds the value
        // until the consumer Task iterates (no registration race).
        let stream = store.invalidations
        let t = Task {
            for await _ in stream { exp.fulfill(); break }
        }
        store.add(makeDec(id: "z", range: 0..<1))
        await fulfillment(of: [exp], timeout: 2)
        t.cancel()
    }

    func testPerfThousandDecorationsVisibleQuery() {
        let store = DecorationStore()
        for i in 0..<1000 {
            store.add(makeDec(id: "d\(i)", range: (i * 10)..<(i * 10 + 5)))
        }
        // visible range covers ~10 decorations
        let t0 = ContinuousClock.now
        for _ in 0..<1000 {
            _ = store.decorations(in: 100..<200)
        }
        let elapsed = ContinuousClock.now - t0
        let ns = Double(elapsed.components.attoseconds) * 1e-9 + Double(elapsed.components.seconds) * 1e9
        // 1000 queries over a 1k-item store should be well under 1 second
        XCTAssertLessThan(ns, 1_000_000_000)
    }
}
