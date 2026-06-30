import XCTest
@testable import FileKit

final class EncodingDetectorTests: XCTestCase {

    private func detect(bom bytes: [UInt8]) -> DetectedEncoding? {
        bytes.withUnsafeBytes { EncodingDetector.bom(in: $0) }
    }

    private func detectH(bytes: [UInt8]) -> DetectedEncoding {
        bytes.withUnsafeBytes { EncodingDetector.heuristic(sample: $0) }
    }

    func testBOMutf8() {
        let d = detect(bom: [0xEF, 0xBB, 0xBF, 0x41])!
        XCTAssertEqual(d.encoding, .utf8BOM)
        XCTAssertEqual(d.bomLength, 3)
        XCTAssertFalse(d.isBinary)
    }

    func testBOMutf16LE() {
        let d = detect(bom: [0xFF, 0xFE, 0x41, 0x00])!
        XCTAssertEqual(d.encoding, .utf16LE)
        XCTAssertEqual(d.bomLength, 2)
    }

    func testBOMutf16BE() {
        let d = detect(bom: [0xFE, 0xFF, 0x00, 0x41])!
        XCTAssertEqual(d.encoding, .utf16BE)
        XCTAssertEqual(d.bomLength, 2)
    }

    func testBOMutf32LE_not16LE() {
        // FF FE 00 00 must be UTF-32 LE, not UTF-16 LE
        let d = detect(bom: [0xFF, 0xFE, 0x00, 0x00])!
        XCTAssertEqual(d.encoding, .utf32LE)
        XCTAssertEqual(d.bomLength, 4)
    }

    func testBOMutf32BE() {
        let d = detect(bom: [0x00, 0x00, 0xFE, 0xFF])!
        XCTAssertEqual(d.encoding, .utf32BE)
        XCTAssertEqual(d.bomLength, 4)
    }

    func testNoBOM() {
        XCTAssertNil(detect(bom: [0x41, 0x42, 0x43]))
    }

    func testHeuristicUTF8() {
        // "é" in UTF-8 = C3 A9
        let bytes: [UInt8] = [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x20, 0xC3, 0xA9]
        let d = detectH(bytes: bytes)
        XCTAssertEqual(d.encoding, .utf8)
        XCTAssertFalse(d.isBinary)
    }

    func testHeuristicPureASCII() {
        let bytes = Array("Hello world".utf8)
        let d = detectH(bytes: bytes)
        XCTAssertEqual(d.encoding, .utf8)
    }

    func testHeuristicUTF16LE() {
        // "AB" in UTF-16 LE = 41 00 42 00
        let bytes: [UInt8] = [0x41, 0x00, 0x42, 0x00, 0x43, 0x00, 0x44, 0x00,
                               0x45, 0x00, 0x46, 0x00, 0x47, 0x00, 0x48, 0x00]
        let d = detectH(bytes: bytes)
        XCTAssertEqual(d.encoding, .utf16LE)
    }

    func testHeuristicUTF16BE() {
        // "AB" in UTF-16 BE = 00 41 00 42
        let bytes: [UInt8] = [0x00, 0x41, 0x00, 0x42, 0x00, 0x43, 0x00, 0x44,
                               0x00, 0x45, 0x00, 0x46, 0x00, 0x47, 0x00, 0x48]
        let d = detectH(bytes: bytes)
        XCTAssertEqual(d.encoding, .utf16BE)
    }

    func testHeuristicWindows1252() {
        // 0x93 = Windows-1252 left double quotation mark
        let bytes: [UInt8] = [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x93, 0x77, 0x6F, 0x72, 0x6C, 0x64]
        let d = detectH(bytes: bytes)
        XCTAssertEqual(d.encoding, .windows1252)
        XCTAssertFalse(d.isBinary)
    }

    func testHeuristicBinary() {
        // random bytes with NULs -> isBinary
        var bytes = [UInt8](repeating: 0, count: 100)
        for i in 0..<100 { bytes[i] = UInt8(i % 256) }
        bytes[10] = 0x00; bytes[20] = 0x00; bytes[30] = 0x00; bytes[40] = 0x00
        bytes[50] = 0x01; bytes[60] = 0x02
        let d = detectH(bytes: bytes)
        XCTAssertTrue(d.isBinary)
        XCTAssertEqual(d.encoding, .isoLatin1)
    }
}
