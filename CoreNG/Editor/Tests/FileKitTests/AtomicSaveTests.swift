import XCTest
@testable import FileKit

final class AtomicSaveTests: XCTestCase {

    private var tmpDir: URL!
    let svc = FileService()

    override func setUp() {
        super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        // restore write perms before cleanup
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil) {
            for f in files { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.path) }
        }
        try? fm.removeItem(at: tmpDir)
        super.tearDown()
    }

    private func tmp(_ name: String) -> URL { tmpDir.appendingPathComponent(name) }

    func testRoundTripCRLFByteIdentical() async throws {
        let url = tmp("crlf.txt")
        let original = Data("Line1\r\nLine2\r\nLine3\r\n".utf8)
        try original.write(to: url)

        let r = try await svc.open(url)
        try await svc.save(result: r, to: url)

        let saved = try Data(contentsOf: url)
        XCTAssertEqual(saved, original, "CRLF round-trip must be byte-identical")
    }

    func testRoundTripUTF8LFByteIdentical() async throws {
        let url = tmp("lf.txt")
        let original = Data("Hello\nWorld\n".utf8)
        try original.write(to: url)

        let r = try await svc.open(url)
        try await svc.save(result: r, to: url)

        let saved = try Data(contentsOf: url)
        XCTAssertEqual(saved, original)
    }

    func testNoLeftoverTmpOnSuccess() async throws {
        let url = tmp("clean.txt")
        try Data("test\n".utf8).write(to: url)
        let r = try await svc.open(url)
        try await svc.save(result: r, to: url)

        let dir = url.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.filter { $0.hasSuffix(".tmp") }.isEmpty)
    }

    func testReadOnlyThrows() async throws {
        let url = tmp("readonly.txt")
        try Data("test\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o444)], ofItemAtPath: url.path)

        do {
            try AtomicWriter.write(Data("changed".utf8), to: url)
            XCTFail("expected readOnly error")
        } catch FileKitError.readOnly { }
          catch { XCTFail("wrong error: \(error)") }
    }

    func testLossyEncodingRefused() async throws {
        let url = tmp("latin1.txt")
        // Create a Latin-1 file
        let bytes: [UInt8] = [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x0A]  // "Hello\n" ASCII
        try Data(bytes).write(to: url)

        var r = try await svc.open(url)
        // Force encoding to Latin-1 so save tries to encode in Latin-1
        r.metadata.encoding = .isoLatin1

        // Insert emoji into buffer (can't be encoded in Latin-1)
        try await r.buffer.insert("🎉", at: await r.buffer.byteLength)

        do {
            _ = try await FileSaver.encodedBytesForSave(
                buffer: r.buffer, metadata: r.metadata, overrideEncoding: .isoLatin1)
            XCTFail("expected lossyEncodingRefused")
        } catch FileKitError.lossyEncodingRefused { }
          catch { XCTFail("wrong error: \(error)") }
    }

    func testSave100MBMeetsP11() async throws {
        // P11: 100 MB atomic save < 500 ms
        let url = tmp("big.txt")
        let chunk = Data(repeating: 0x41, count: 1024 * 1024)  // 1 MB of 'A'
        var big = Data()
        big.reserveCapacity(100 * 1024 * 1024)
        for _ in 0..<100 { big.append(chunk) }
        try big.write(to: url)

        let start = Date()
        try AtomicWriter.write(big, to: url)
        let elapsed = Date().timeIntervalSince(start) * 1000
        print("P11 atomic save 100MB: \(Int(elapsed))ms")
        XCTAssertLessThan(elapsed, 500, "P11: 100MB save must be < 500ms")
    }
}
