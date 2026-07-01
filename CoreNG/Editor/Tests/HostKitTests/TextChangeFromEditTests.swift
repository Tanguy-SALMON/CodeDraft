import XCTest
@testable import HostKit

/// P00 fast-follow — precise per-edit byte metrics. Locks the UTF-16 `editedRange` → UTF-8
/// byte-offset conversion that turns an AppKit character edit into an exact `TextChange`.
/// Getting this wrong is what makes PasteToDraft (which does byte arithmetic over the batch)
/// misfire, and what would mis-anchor decorations.
final class TextChangeFromEditTests: XCTestCase {

    func testInsertIntoEmpty() {
        // "" → "hello": the whole 5 chars are new; nothing existed before.
        let (c, newLen) = TextChange.fromEditedRange(newText: "hello", editedLocation: 0, editedLength: 5, previousByteLength: 0)
        XCTAssertEqual(c.range, 0..<0)
        XCTAssertEqual(c.insertedLength, 5)
        XCTAssertEqual(newLen, 5)
        XCTAssertEqual(c.provenance, .user)
    }

    func testAppendSingleChar() {
        // "hell" → "hello": one char at offset 4.
        let (c, newLen) = TextChange.fromEditedRange(newText: "hello", editedLocation: 4, editedLength: 1, previousByteLength: 4)
        XCTAssertEqual(c.range, 4..<4)
        XCTAssertEqual(c.insertedLength, 1)
        XCTAssertEqual(newLen, 5)
    }

    func testDeleteRange() {
        // "hello" → "ho": deleted "ell" (3 bytes) at offset 1; nothing new in the edited range.
        let (c, newLen) = TextChange.fromEditedRange(newText: "ho", editedLocation: 1, editedLength: 0, previousByteLength: 5)
        XCTAssertEqual(c.range, 1..<4, "3 bytes removed starting at offset 1")
        XCTAssertEqual(c.insertedLength, 0)
        XCTAssertEqual(newLen, 2)
    }

    func testReplaceRange() {
        // "hello" → "help!": replaced "lo" with "p!" at offset 3 (2 removed, 2 inserted).
        let (c, newLen) = TextChange.fromEditedRange(newText: "help!", editedLocation: 3, editedLength: 2, previousByteLength: 5)
        XCTAssertEqual(c.range, 3..<5)
        XCTAssertEqual(c.insertedLength, 2)
        XCTAssertEqual(newLen, 5)
    }

    func testMultibyteInsert() {
        // Insert 🌍 (4 UTF-8 bytes, 2 UTF-16 units) after "hi ": new = "hi 🌍".
        let (c, newLen) = TextChange.fromEditedRange(newText: "hi 🌍", editedLocation: 3, editedLength: 2, previousByteLength: 3)
        XCTAssertEqual(c.range, 3..<3, "3 ASCII bytes precede the emoji; nothing removed")
        XCTAssertEqual(c.insertedLength, 4, "🌍 is 4 UTF-8 bytes")
        XCTAssertEqual(newLen, 7)
    }

    func testMultibytePrefixOffsets() {
        // "🌍ab" → "🌍aXb": insert "X" at UTF-16 offset 3 (emoji=2 units + "a"=1).
        // Byte offset must count 🌍 as 4 bytes: 4 + 1 = 5.
        let (c, newLen) = TextChange.fromEditedRange(newText: "🌍aXb", editedLocation: 3, editedLength: 1, previousByteLength: 6)
        XCTAssertEqual(c.range, 5..<5)
        XCTAssertEqual(c.insertedLength, 1)
        XCTAssertEqual(newLen, 7)
    }

    func testBatchDeltaReconstructsPrePasteLength() {
        // The invariant PasteToDraft relies on: currentLen − Σinserted + Σremoved == oldLen.
        // Simulate typing "ab" then deleting "a" from "xy" (old len 2).
        var prev = 2
        let (c1, l1) = TextChange.fromEditedRange(newText: "xyab", editedLocation: 2, editedLength: 2, previousByteLength: prev)
        prev = l1
        let (c2, l2) = TextChange.fromEditedRange(newText: "yab", editedLocation: 0, editedLength: 0, previousByteLength: prev)
        let current = l2
        let reconstructed = current - (c1.insertedLength + c2.insertedLength)
                                    + (c1.range.count + c2.range.count)
        XCTAssertEqual(reconstructed, 2, "batch delta must reconstruct the original length")
    }
}
