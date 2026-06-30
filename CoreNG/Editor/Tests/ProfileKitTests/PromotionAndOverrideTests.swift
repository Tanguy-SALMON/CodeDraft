import XCTest
import FileKit
@testable import ProfileKit

final class PromotionAndOverrideTests: XCTestCase {

    func fastProfile() -> DocumentProfile {
        DocumentProfile(
            byteCount: 5_000_000, ext: "log", kind: .log,
            avgLineLength: 80, maxLineLength: 100, hasNewlineInHead: true,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
    }

    func scanProfile() -> DocumentProfile {
        DocumentProfile(
            byteCount: 2_000_000_000, ext: "bin", kind: .binary,
            avgLineLength: 0, maxLineLength: 0, hasNewlineInHead: false,
            isWritable: true, isBinary: true, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
    }

    func testEditWorksInFastTier() async throws {
        let buf = DocumentBuffer.empty()
        let p = fastProfile()
        let engine = makeEngine(buffer: buf, profile: p)
        XCTAssertEqual(engine.tier, .fast)

        let bytes: [UInt8] = Array("hello".utf8)
        try await engine.insert(bytes, at: 0)
        let readBack = try await buf.read(byteRange: 0 ..< 5)
        XCTAssertEqual(readBack, bytes)
    }

    func testEditWorksInScanTier() async throws {
        let buf = DocumentBuffer.empty()
        let p = scanProfile()
        let engine = makeEngine(buffer: buf, profile: p)
        XCTAssertEqual(engine.tier, .scan)

        let bytes: [UInt8] = Array("hi".utf8)
        try await engine.insert(bytes, at: 0)
        let readBack = try await buf.read(byteRange: 0 ..< 2)
        XCTAssertEqual(readBack, bytes)
    }

    func testPromotionKeepsSameBuffer() async {
        let buf = DocumentBuffer.empty()
        let p = fastProfile()
        let pol = resolvePolicy(for: p)
        let fastEngine = FastEngine(buffer: buf, policy: pol)
        XCTAssertEqual(fastEngine.tier, .fast)

        let promoted = await fastEngine.promote()
        XCTAssertEqual(promoted.tier, .rich)
        // Same buffer instance
        XCTAssertTrue(promoted.buffer === buf)
    }

    func testForceRichOverride() {
        let buf = DocumentBuffer.empty()
        let p = fastProfile()

        let engine = makeEngine(forcingRich: buf, profile: p)
        XCTAssertEqual(engine.tier, .rich)
        XCTAssertTrue(engine.statusLabel.contains("forced Rich"))
    }

    func testForceRichOnHugeLogReturnsRich() {
        let buf = DocumentBuffer.empty()
        let huge = DocumentProfile(
            byteCount: 1_500_000_000, ext: "log", kind: .log,
            avgLineLength: 80, maxLineLength: 120, hasNewlineInHead: true,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        let engine = makeEngine(forcingRich: buf, profile: huge)
        XCTAssertEqual(engine.tier, .rich)
        XCTAssertTrue(engine.statusLabel.contains("forced Rich"))
    }

    func testScanEnginePromoteReturnsSelf() async {
        let buf = DocumentBuffer.empty()
        let p = scanProfile()
        let pol = resolvePolicy(for: p)
        let scanEngine = ScanEngine(buffer: buf, policy: pol)
        let promoted = await scanEngine.promote()
        XCTAssertEqual(promoted.tier, .scan)
        XCTAssertTrue(promoted.buffer === buf)
    }

    func testRichEnginePromoteReturnsSelf() async {
        let buf = DocumentBuffer.empty()
        let p = DocumentProfile(
            byteCount: 1000, ext: "swift", kind: .code,
            avgLineLength: 80, maxLineLength: 100, hasNewlineInHead: true,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        let pol = resolvePolicy(for: p)
        let richEngine = RichEngine(buffer: buf, policy: pol)
        let promoted = await richEngine.promote()
        XCTAssertEqual(promoted.tier, .rich)
        XCTAssertTrue(promoted.buffer === buf)
    }
}
