import XCTest
import Foundation
import BufferKit
@testable import RenderKit

// Tests grapheme-cluster correct navigation using DocumentBuffer.graphemeStep
// These are headless: no window, no runloop, pure logic
final class CaretGraphemeTests: XCTestCase {

    // Helper: create an in-memory buffer with content
    func makeBuffer(_ content: String) async -> DocumentBuffer {
        let buf = DocumentBuffer.empty()
        if !content.isEmpty {
            try? await buf.insert(content, at: 0)
        }
        return buf
    }

    // "a😀é\u{0301}b": 4 visible grapheme clusters
    // bytes: a=1, 😀=4, e=1, \u{0301}=2 (combining acute), b=1 -> total 9 bytes
    // But as a composed string: "a", "😀", "é" (pre-composed or combining), "b"
    // The test: stepping right from 0 must take 4 visible steps to traverse 4 clusters
    func test_grapheme_steps_emoji_and_combining() async throws {
        // Use pre-composed é (U+00E9) to avoid ambiguity with NFD
        let text = "a\u{1F600}\u{00E9}b"  // a, 😀 (U+1F600), é (pre-composed), b
        let buf = await makeBuffer(text)
        let totalLen = await buf.byteLength

        // step forward from 0: should reach 4 different positions before end
        var off = 0
        var positions: [Int] = [off]
        for _ in 0..<4 {
            let next = await buf.graphemeStep(fromByteOffset: off, by: 1)
            XCTAssertGreaterThan(next, off, "grapheme step must advance")
            off = next
            positions.append(off)
        }
        // Should have reached the end after 4 steps
        XCTAssertEqual(off, totalLen, "4 steps should traverse 4 visible chars")
        XCTAssertEqual(positions.count, 5)  // 5 positions: before each of 4 chars + end

        // Verify each step was a valid boundary (no step into the middle of emoji)
        // 😀 is U+1F600, encodes as 4 UTF-8 bytes: F0 9F 98 80
        // step from byte 1 (after 'a') should land on byte 5 (skipping all 4 emoji bytes)
        XCTAssertEqual(positions[1], 1)   // after 'a'
        XCTAssertEqual(positions[2], 1 + 4)  // after 😀 (4 bytes)
    }

    func test_grapheme_step_backward() async throws {
        let text = "hello"
        let buf = await makeBuffer(text)
        let len = await buf.byteLength  // 5

        var off = len
        var count = 0
        while off > 0 {
            let prev = await buf.graphemeStep(fromByteOffset: off, by: -1)
            XCTAssertLessThan(prev, off)
            off = prev
            count += 1
        }
        XCTAssertEqual(count, 5)  // 5 ASCII chars
    }

    func test_grapheme_step_at_start_no_underflow() async throws {
        let buf = await makeBuffer("abc")
        let result = await buf.graphemeStep(fromByteOffset: 0, by: -1)
        XCTAssertEqual(result, 0)  // no underflow past start
    }

    func test_grapheme_step_at_end_no_overflow() async throws {
        let buf = await makeBuffer("abc")
        let len = await buf.byteLength
        let result = await buf.graphemeStep(fromByteOffset: len, by: 1)
        XCTAssertEqual(result, len)  // no overflow past end
    }

    // step by 0 returns same offset
    func test_grapheme_step_zero() async throws {
        let buf = await makeBuffer("abc")
        let result = await buf.graphemeStep(fromByteOffset: 2, by: 0)
        XCTAssertEqual(result, 2)
    }

    func test_grapheme_step_ascii_one_byte_per_step() async throws {
        let buf = await makeBuffer("xyz")
        let len = await buf.byteLength  // 3

        let p1 = await buf.graphemeStep(fromByteOffset: 0, by: 1)
        let p2 = await buf.graphemeStep(fromByteOffset: p1, by: 1)
        let p3 = await buf.graphemeStep(fromByteOffset: p2, by: 1)

        XCTAssertEqual(p1, 1)
        XCTAssertEqual(p2, 2)
        XCTAssertEqual(p3, 3)
    }

    // Test that combining characters (NFD form) are treated as one grapheme
    func test_grapheme_combining_mark_one_step() async throws {
        // e + combining acute = é in NFD: 2 code points, 3 bytes, 1 visible char
        let text = "e\u{0301}"  // NFD é: U+0065 U+0301
        let buf = await makeBuffer(text)
        let len = await buf.byteLength  // 1 + 2 = 3 bytes

        let step = await buf.graphemeStep(fromByteOffset: 0, by: 1)
        // Should skip the whole composed character (3 bytes) in one step
        XCTAssertEqual(step, len, "NFD combining sequence should be one grapheme step")
    }

    // lineColumn round-trip via buffer
    // LineColumn uses 1-based line numbers (line:1 = first line)
    func test_lineColumn_round_trip() async throws {
        let buf = await makeBuffer("line0\nline1\nline2")

        // byte offset 6 is start of "line1" (after "line0\n" = 6 bytes)
        let lc = await buf.lineColumn(atByteOffset: 6)
        XCTAssertEqual(lc.line, 2)  // 1-based: second line = 2
        XCTAssertEqual(lc.column, 0)

        let backOffset = await buf.byteOffset(of: lc)
        XCTAssertEqual(backOffset, 6)
    }

    // lineColumn at offset 0 is line 1, column 0
    func test_lineColumn_at_start() async throws {
        let buf = await makeBuffer("hello\nworld")
        let lc = await buf.lineColumn(atByteOffset: 0)
        XCTAssertEqual(lc.line, 1)
        XCTAssertEqual(lc.column, 0)
    }
}
