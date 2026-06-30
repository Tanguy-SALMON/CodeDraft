import XCTest
@testable import Features
import HostKit
import HighlightKit

final class ChangeMarkersTests: XCTestCase {

    // MARK: - DecorationStore.applyEdit anchor shift

    func testAnchorsShiftOnInsertBefore() {
        let store = DecorationStore()
        // Add a decoration at range 10..<20
        store.add(Decoration(id: "d1", range: 10..<20, kind: .leftBorder(tint: ThemeColor(r: 0, g: 0, b: 1, a: 1))))
        // Insert 5 bytes at range 0..<0 (before the decoration)
        store.applyEdit(editRange: 0..<0, insertedLength: 5)
        // After the insert, the decoration should be at 15..<25
        let decos = store.decorations(in: 0..<100)
        XCTAssertEqual(decos.count, 1)
        XCTAssertEqual(decos.first?.range, 15..<25, "Decoration anchor should shift by inserted length")
    }

    func testDecorationFullyBeforeEditIsUntouched() {
        let store = DecorationStore()
        store.add(Decoration(id: "d1", range: 0..<5, kind: .leftBorder(tint: ThemeColor(r: 0, g: 0, b: 1, a: 1))))
        store.applyEdit(editRange: 10..<15, insertedLength: 3)
        let decos = store.decorations(in: 0..<100)
        XCTAssertEqual(decos.first?.range, 0..<5, "Decoration before edit should be untouched")
    }

    // MARK: - Three decorations per programmatic change run (pure store test)

    func testThreeDecorationsForOneProgrammaticRun() {
        let store = DecorationStore()
        let insertedRange = 0..<5
        let color = ChangeMarkerTracker.accent

        // Simulate what ChangeMarkerTracker does for a programmatic edit
        store.add(Decoration(id: "cm.reformat.1.gutter", range: insertedRange,
                             kind: .gutterMarker(symbolName: "sparkles", tint: color)))
        store.add(Decoration(id: "cm.reformat.1.inline", range: insertedRange,
                             kind: .inlineRun(style: .highlight(ThemeColor(r: color.r, g: color.g, b: color.b, a: 0.18)))))
        store.add(Decoration(id: "cm.reformat.1.border", range: insertedRange,
                             kind: .leftBorder(tint: color)))

        let decos = store.decorations(in: 0..<100)
        XCTAssertEqual(decos.count, 3, "One programmatic change should produce 3 decorations")

        let kinds = decos.map(\.kind)
        XCTAssertTrue(kinds.contains(where: { if case .gutterMarker = $0 { return true }; return false }),
                      "Should have gutter marker")
        XCTAssertTrue(kinds.contains(where: { if case .inlineRun = $0 { return true }; return false }),
                      "Should have inline run")
        XCTAssertTrue(kinds.contains(where: { if case .leftBorder = $0 { return true }; return false }),
                      "Should have left border")
    }

    // MARK: - Anchor shift correctness after a 3-decoration batch

    func testThreeDecorationsShiftTogetherAfterInsertBefore() {
        let store = DecorationStore()
        let color = ChangeMarkerTracker.accent
        // Simulate a programmatic edit at 10..<20 (10 bytes inserted)
        let insertedRange = 10..<20
        store.add(Decoration(id: "cm.1.gutter", range: insertedRange,
                             kind: .gutterMarker(symbolName: "sparkles", tint: color)))
        store.add(Decoration(id: "cm.1.inline", range: insertedRange,
                             kind: .inlineRun(style: .highlight(ThemeColor(r: color.r, g: color.g, b: color.b, a: 0.18)))))
        store.add(Decoration(id: "cm.1.border", range: insertedRange,
                             kind: .leftBorder(tint: color)))

        // Insert 5 bytes before the decoration
        store.applyEdit(editRange: 0..<0, insertedLength: 5)

        let decos = store.decorations(in: 0..<100)
        XCTAssertEqual(decos.count, 3, "All 3 decorations should survive the shift")
        for deco in decos {
            XCTAssertEqual(deco.range, 15..<25, "Each decoration anchor should shift by 5")
        }
    }

    // MARK: - User edit leaves store clean when highlightsManualEdits = false

    @MainActor
    func testHighlightsManualEditsFalseByDefault() {
        let feature = ChangeMarkersFeature()
        XCTAssertFalse(feature.highlightsManualEdits,
                       "highlightsManualEdits should be false by default")
    }

    // MARK: - Multiple anchors shift independently

    func testMultipleAnchorsShiftIndependently() {
        let store = DecorationStore()
        store.add(Decoration(id: "d1", range: 5..<10, kind: .leftBorder(tint: ThemeColor(r: 1, g: 0, b: 0, a: 1))))
        store.add(Decoration(id: "d2", range: 20..<30, kind: .leftBorder(tint: ThemeColor(r: 0, g: 1, b: 0, a: 1))))

        // Insert 3 bytes at position 0 — both should shift
        store.applyEdit(editRange: 0..<0, insertedLength: 3)

        let decos = store.decorations(in: 0..<100)
        let sorted = decos.sorted { $0.range.lowerBound < $1.range.lowerBound }
        XCTAssertEqual(sorted[0].range, 8..<13, "First decoration should shift by 3")
        XCTAssertEqual(sorted[1].range, 23..<33, "Second decoration should shift by 3")
    }
}
