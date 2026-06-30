import XCTest
import Foundation
import FileKit
import BufferKit
@testable import ProfileKit

final class ProfilerTests: XCTestCase {

    // MARK: - sniff tests

    func testSniffJSON() {
        XCTAssertEqual(DocumentProfile.sniff(extension: "json", headSample: Array("{\"a\":1}".utf8), isBinary: false), .json)
    }

    func testSniffJSONByContent() {
        XCTAssertEqual(DocumentProfile.sniff(extension: "txt", headSample: Array("[1,2,3]".utf8), isBinary: false), .json)
    }

    func testSniffXML() {
        XCTAssertEqual(DocumentProfile.sniff(extension: "xml", headSample: Array("<?xml version=\"1.0\"?>".utf8), isBinary: false), .xml)
    }

    func testSniffXMLByContent() {
        let head = Array("<?xml version=\"1.0\"?><root/>".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "txt", headSample: head, isBinary: false), .xml)
    }

    func testSniffDiff() {
        let head = Array("diff --git a/foo.swift b/foo.swift\n--- a/foo.swift\n+++ b/foo.swift\n@@ -1,3 +1,4 @@\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "diff", headSample: head, isBinary: false), .diff)
    }

    func testSniffDiffByContent() {
        let head = Array("diff --git a/x b/x\nindex abc..def 100644\n--- a/x\n+++ b/x\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "txt", headSample: head, isBinary: false), .diff)
    }

    func testSniffSQLDump() {
        let head = Array("INSERT INTO users (id, name) VALUES (1, 'Alice');\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "sql", headSample: head, isBinary: false), .sqlDump)
    }

    func testSniffSQLDumpByContent() {
        let head = Array("CREATE TABLE users (\n  id INTEGER PRIMARY KEY\n);\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "txt", headSample: head, isBinary: false), .sqlDump)
    }

    func testSniffCSV() {
        let head = Array("name,age,city\nAlice,30,NYC\nBob,25,LA\nCarol,35,SF\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "csv", headSample: head, isBinary: false), .csv)
    }

    func testSniffLog() {
        let head = Array("2024-01-15 10:23:45 INFO Server started\n2024-01-15 10:23:46 DEBUG Connected\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "log", headSample: head, isBinary: false), .log)
    }

    func testSniffLogByContent() {
        let head = Array("2024-01-15 10:23:45 INFO Server started\n2024-01-15 10:23:46 DEBUG Connected\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "txt", headSample: head, isBinary: false), .log)
    }

    func testSniffCodeByExtension() {
        XCTAssertEqual(DocumentProfile.sniff(extension: "swift", headSample: Array("import Foundation\n".utf8), isBinary: false), .code)
        XCTAssertEqual(DocumentProfile.sniff(extension: "py", headSample: Array("print('hello')\n".utf8), isBinary: false), .code)
        XCTAssertEqual(DocumentProfile.sniff(extension: "rs", headSample: Array("fn main() {}\n".utf8), isBinary: false), .code)
    }

    func testSniffBinary() {
        let head: [UInt8] = [0x00, 0xFF, 0xFE, 0x01, 0x02]
        XCTAssertEqual(DocumentProfile.sniff(extension: "bin", headSample: head, isBinary: true), .binary)
    }

    func testSniffUnknownFallsBackToPlain() {
        let head = Array("hello world\nsome text here\n".utf8)
        XCTAssertEqual(DocumentProfile.sniff(extension: "xyz", headSample: head, isBinary: false), .plain)
    }

    // MARK: - lineShape tests

    func testOneHugeLineDetectedFromHeadSample() {
        // 200KB head with no newlines
        let head = [UInt8](repeating: UInt8(ascii: "a"), count: 200_000)
        let shape = DocumentProfile.lineShape(headSample: head)
        XCTAssertFalse(shape.hasNewline)
        let profile = DocumentProfile(
            byteCount: 200_000, ext: "js", kind: .plain,
            avgLineLength: shape.avg, maxLineLength: shape.max, hasNewlineInHead: shape.hasNewline,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        XCTAssertTrue(profile.isOneHugeLine)
    }

    func testLineShapeWithMultipleLines() {
        let text = "hello\nworld\nfoo\n"
        let head = Array(text.utf8)
        let shape = DocumentProfile.lineShape(headSample: head)
        XCTAssertTrue(shape.hasNewline)
        XCTAssertEqual(shape.max, 5) // "hello" and "world" are 5 chars
        XCTAssertGreaterThan(shape.avg, 0)
    }

    // MARK: - Generated heuristics

    func testGeneratedFileHeuristic() {
        let cases: [(String, Bool)] = [
            ("package-lock.json", true),
            ("yarn.lock", true),
            ("App.min.js", true),
            ("style.min.css", true),
            ("foo.generated.swift", true),
            ("Podfile.lock", true),
            ("normal.swift", false),
            ("main.go", false),
        ]
        for (name, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(name)")
            let result = Profiler.isGenerated(url)
            XCTAssertEqual(result, expected, "isGenerated(\(name)) should be \(expected)")
        }
    }

    func testNodeModulesIsGenerated() {
        let url = URL(fileURLWithPath: "/project/node_modules/lodash/index.js")
        XCTAssertTrue(Profiler.isGenerated(url))
    }

    // MARK: - Profiler is cheap (pure function, no file IO)

    func testProfileIsCheap() {
        // Build a synthetic OpenResult for a 1 GB log file
        let url = URL(fileURLWithPath: "/tmp/huge.log")
        let meta = OpenMetadata(
            url: url, encoding: .utf8, hadBOM: false, lineEnding: .lf,
            isBinary: false, byteCount: 1 << 30, isReadOnly: false,
            confidence: 1.0, modificationDate: nil
        )
        let logHead = Array("2024-01-15 10:23:45 INFO Server started\n".utf8)
        let headData = Data(logHead)
        let buf = DocumentBuffer.empty()
        let (stream, cont) = AsyncStream<OpenProgress>.makeStream()
        cont.finish()
        let result = OpenResult(buffer: buf, metadata: meta, progress: stream, originalData: headData)

        let start = ContinuousClock.now
        let profile = Profiler.profile(open: result)
        let elapsed = ContinuousClock.now - start

        XCTAssertEqual(profile.kind, .log)
        XCTAssertEqual(profile.byteCount, 1 << 30)
        // Must be < 1ms (pure function, no file read)
        XCTAssertLessThan(elapsed, .milliseconds(1))
    }
}
