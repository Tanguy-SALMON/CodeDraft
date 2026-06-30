import XCTest
@testable import FileKit

final class LineEndingTests: XCTestCase {

    private func det(_ bytes: [UInt8]) -> LineEnding {
        bytes.withUnsafeBytes { LineEnding.detect(in: $0) }
    }

    func testDetectLF() {
        XCTAssertEqual(det([0x41, 0x0A, 0x42, 0x0A]), .lf)
    }

    func testDetectCRLF() {
        XCTAssertEqual(det([0x41, 0x0D, 0x0A, 0x42, 0x0D, 0x0A]), .crlf)
    }

    func testDetectCR() {
        XCTAssertEqual(det([0x41, 0x0D, 0x42, 0x0D]), .cr)
    }

    func testDetectNone() {
        XCTAssertEqual(det([0x41, 0x42, 0x43]), .lf)
    }

    func testDetectMixedMajorityCRLF() {
        // 3 CRLF, 1 LF -> crlf
        let bytes: [UInt8] = [0x41, 0x0D, 0x0A, 0x42, 0x0D, 0x0A, 0x43, 0x0D, 0x0A, 0x44, 0x0A]
        XCTAssertEqual(det(bytes), .crlf)
    }

    func testNormalizeToLFFromCRLF() {
        let crlf = Data([0x41, 0x0D, 0x0A, 0x42, 0x0D, 0x0A])
        let result = LineEnding.normalizeToLF(crlf)
        XCTAssertEqual(result, Data([0x41, 0x0A, 0x42, 0x0A]))
    }

    func testNormalizeToLFFromCR() {
        let cr = Data([0x41, 0x0D, 0x42, 0x0D])
        let result = LineEnding.normalizeToLF(cr)
        XCTAssertEqual(result, Data([0x41, 0x0A, 0x42, 0x0A]))
    }

    func testNormalizeToLFIdentity() {
        let lf = Data([0x41, 0x0A, 0x42, 0x0A])
        let result = LineEnding.normalizeToLF(lf)
        XCTAssertEqual(result, lf)
    }

    func testRoundTripCRLF() {
        let original = Data([0x41, 0x0D, 0x0A, 0x42, 0x0D, 0x0A, 0x43])
        let normalized = LineEnding.normalizeToLF(original)
        let restored = LineEnding.restore(normalized, to: .crlf)
        XCTAssertEqual(restored, original)
    }

    func testRoundTripCR() {
        let original = Data([0x41, 0x0D, 0x42, 0x0D, 0x43])
        let normalized = LineEnding.normalizeToLF(original)
        let restored = LineEnding.restore(normalized, to: .cr)
        XCTAssertEqual(restored, original)
    }

    func testRestoreLFIsIdentity() {
        let data = Data([0x41, 0x0A, 0x42, 0x0A])
        let result = LineEnding.restore(data, to: .lf)
        // must be same Data reference (identity fast path)
        XCTAssertEqual(result, data)
    }

    func testLineEndingBytes() {
        XCTAssertEqual(LineEnding.lf.bytes, [0x0A])
        XCTAssertEqual(LineEnding.crlf.bytes, [0x0D, 0x0A])
        XCTAssertEqual(LineEnding.cr.bytes, [0x0D])
    }
}
