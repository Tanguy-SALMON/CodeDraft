#if canImport(AppKit)
import XCTest
import AppKit
@testable import Features

/// Pure keymap logic for the chat input — the #30 Return rule (send vs. newline) tested without
/// an NSTextView or a running app.
final class ChatKeymapTests: XCTestCase {

    func testReturnKeyCodesRecognised() {
        XCTAssertTrue(ChatKeymap.isReturnKey(36))   // Return
        XCTAssertTrue(ChatKeymap.isReturnKey(76))   // keypad Enter
        XCTAssertFalse(ChatKeymap.isReturnKey(48))  // Tab
        XCTAssertFalse(ChatKeymap.isReturnKey(0))
    }

    func testPlainReturnSends() {
        XCTAssertEqual(ChatKeymap.returnIntent(flags: []), .submit)
    }

    func testCommandReturnSends() {
        XCTAssertEqual(ChatKeymap.returnIntent(flags: .command), .submit)
    }

    func testShiftReturnInsertsNewline() {
        XCTAssertEqual(ChatKeymap.returnIntent(flags: .shift), .newline)
    }

    func testOptionReturnInsertsNewline() {
        XCTAssertEqual(ChatKeymap.returnIntent(flags: .option), .newline)
    }

    func testControlReturnPassesThrough() {
        XCTAssertEqual(ChatKeymap.returnIntent(flags: .control), .passthrough)
    }

    func testShiftPlusCommandStillInsertsNewline() {
        // ⇧ present → newline wins even alongside ⌘ (shift/option short-circuits to newline).
        XCTAssertEqual(ChatKeymap.returnIntent(flags: [.shift, .command]), .newline)
    }
}
#endif
