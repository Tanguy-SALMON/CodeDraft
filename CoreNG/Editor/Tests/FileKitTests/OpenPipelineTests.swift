import XCTest
@testable import FileKit

final class OpenPipelineTests: XCTestCase {

    private var tmpDir: URL!
    let svc = FileService()

    override func setUp() {
        super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tmpDir)
        super.tearDown()
    }

    private func tmp(_ name: String) -> URL { tmpDir.appendingPathComponent(name) }

    func testOpenUTF8() async throws {
        let url = tmp("utf8.txt")
        let content = "Hello, world!\nLine 2\nLine 3\n"
        try Data(content.utf8).write(to: url)
        let r = try await svc.open(url)
        XCTAssertEqual(r.metadata.encoding, .utf8)
        XCTAssertEqual(r.metadata.lineEnding, .lf)
        XCTAssertFalse(r.metadata.isBinary)
        XCTAssertFalse(r.metadata.isReadOnly)
    }

    func testOpenCRLF() async throws {
        let url = tmp("crlf.txt")
        let bytes: [UInt8] = Array("Line1\r\nLine2\r\nLine3\r\n".utf8)
        try Data(bytes).write(to: url)
        let r = try await svc.open(url)
        XCTAssertEqual(r.metadata.lineEnding, .crlf)
        XCTAssertEqual(r.metadata.encoding, .utf8)
        // buffer should have LF-normalized content
        let bufLen = await r.buffer.byteLength
        let bytes2 = try await r.buffer.read(byteRange: 0..<bufLen)
        XCTAssertFalse(zip(bytes2, bytes2.dropFirst()).contains { $0 == 0x0D && $1 == 0x0A })
    }

    func testOpenEmptyFile() async throws {
        let url = tmp("empty.txt")
        try Data().write(to: url)
        let r = try await svc.open(url)
        XCTAssertEqual(r.metadata.byteCount, 0)
        XCTAssertEqual(r.metadata.encoding, .utf8)
        let len = await r.buffer.byteLength
        XCTAssertEqual(len, 0)
    }

    func testOpenBinaryFile() async throws {
        let url = tmp("binary.bin")
        var bytes = [UInt8](repeating: 0, count: 200)
        for i in 0..<200 { bytes[i] = UInt8(i % 256) }
        // add NUL bytes to trigger binary detection
        bytes[5] = 0x00; bytes[15] = 0x00; bytes[25] = 0x00
        bytes[3] = 0x01; bytes[6] = 0x02; bytes[7] = 0x03
        try Data(bytes).write(to: url)
        let r = try await svc.open(url)  // must NOT throw
        XCTAssertTrue(r.metadata.isBinary)
    }

    func testOpenUTF8WithBOM() async throws {
        let url = tmp("utf8bom.txt")
        var bytes: [UInt8] = [0xEF, 0xBB, 0xBF]
        bytes += Array("Hello BOM\n".utf8)
        try Data(bytes).write(to: url)
        let r = try await svc.open(url)
        XCTAssertEqual(r.metadata.encoding, .utf8BOM)
        XCTAssertTrue(r.metadata.hadBOM)
        // BOM stripped from buffer
        let bufLen = await r.buffer.byteLength
        let content = try await r.buffer.read(byteRange: 0..<bufLen)
        XCTAssertFalse(content.prefix(3) == [0xEF, 0xBB, 0xBF])
    }

    func testNotAFileThrows() async {
        let url = FileManager.default.temporaryDirectory
        do {
            _ = try await svc.open(url)
            XCTFail("expected throw")
        } catch FileKitError.notAFile { }
          catch { XCTFail("wrong error: \(error)") }
    }

    func testOpenWindows1252() async throws {
        let url = tmp("cp1252.txt")
        // 0x93 = Windows-1252 left smart quote
        let bytes: [UInt8] = [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x93, 0x0A]
        try Data(bytes).write(to: url)
        let r = try await svc.open(url)
        XCTAssertEqual(r.metadata.encoding, .windows1252)
    }
}
