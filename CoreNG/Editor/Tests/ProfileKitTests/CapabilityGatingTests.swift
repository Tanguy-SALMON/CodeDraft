import XCTest
import FileKit
@testable import ProfileKit

final class CapabilityGatingTests: XCTestCase {

    func makeProfile(byteCount: Int = 1024, kind: ContentKind = .code) -> DocumentProfile {
        DocumentProfile(
            byteCount: byteCount, ext: "swift", kind: kind,
            avgLineLength: 80, maxLineLength: 100, hasNewlineInHead: true,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
    }

    func testRichDefaultsContainsMultiCursor() {
        XCTAssertTrue(Capability.richDefaults.contains(.multiCursor))
    }

    func testScanDefaultsDoesNotContainMultiCursor() {
        XCTAssertFalse(Capability.scanDefaults.contains(.multiCursor))
    }

    func testRichSupportsMultiCursor() {
        let p = makeProfile(byteCount: 10_000)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .rich)
        XCTAssertTrue(pol.capabilities.contains(.multiCursor))
    }

    func testFastDoesNotSupportMultiCursor() {
        // 1GB log -> fast tier
        let p = makeProfile(byteCount: 5_000_000, kind: .log)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .fast)
        XCTAssertFalse(pol.capabilities.contains(.multiCursor))
    }

    func testScanSupportsSearchFirst() {
        let p = DocumentProfile(
            byteCount: 1_000_000_000, ext: "log", kind: .plain,
            avgLineLength: 80, maxLineLength: 100, hasNewlineInHead: true,
            isWritable: true, isBinary: false, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .scan)
        XCTAssertTrue(pol.capabilities.contains(.searchFirstUI))
    }

    func testEveryEngineSupportsLineJump() {
        // Rich
        let rich = makeProfile(byteCount: 1000, kind: .code)
        XCTAssertTrue(resolvePolicy(for: rich).capabilities.contains(.lineJump))

        // Fast
        let fast = makeProfile(byteCount: 5_000_000, kind: .log)
        XCTAssertTrue(resolvePolicy(for: fast).capabilities.contains(.lineJump))

        // Scan
        let scan = DocumentProfile(
            byteCount: 2_000_000_000, ext: "bin", kind: .binary,
            avgLineLength: 0, maxLineLength: 0, hasNewlineInHead: false,
            isWritable: true, isBinary: true, encoding: .utf8, lineEnding: .lf,
            isSlowVolume: false, isGrowing: false, isGenerated: false
        )
        XCTAssertTrue(resolvePolicy(for: scan).capabilities.contains(.lineJump))
    }

    func testSupportsDefaultsToContains() {
        // The default implementation of supports(_:) uses capabilities.contains
        let p = makeProfile(byteCount: 1000)
        let pol = resolvePolicy(for: p)
        let engine = RichEngine(buffer: .empty(), policy: pol)
        XCTAssertTrue(engine.supports(.multiCursor))
        XCTAssertFalse(engine.supports(.hexView))
        // Verify it delegates correctly to capabilities.contains
        XCTAssertEqual(engine.supports(.multiCursor), engine.capabilities.contains(.multiCursor))
    }
}
