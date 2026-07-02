import XCTest
@testable import ProfileKit

// SurfaceRouter lives in AppShell (executableTarget, not importable in tests).
// We test the tier→kind mapping rule directly via ProfileKit types,
// mirroring SurfaceRouter.kind(for:) which is: .rich→rich, .fast/.scan→viewport.

private func routeKind(for policy: Policy) -> String {
    switch policy.tier {
    case .rich: return "rich"
    case .fast, .scan: return "viewport"
    }
}

private func makePolicy(tier: EngineTier) -> Policy {
    Policy(
        tier: tier,
        capabilities: .richDefaults,
        viewMode: .text,
        render: RenderPolicy(softWrap: true, showInvisibles: false),
        highlight: .full,
        statusLabel: ""
    )
}

final class SurfaceRouterTests: XCTestCase {
    func testRichTierMapsToRich() {
        XCTAssertEqual(routeKind(for: makePolicy(tier: .rich)), "rich")
    }

    func testFastTierMapsToViewport() {
        XCTAssertEqual(routeKind(for: makePolicy(tier: .fast)), "viewport")
    }

    func testScanTierMapsToViewport() {
        XCTAssertEqual(routeKind(for: makePolicy(tier: .scan)), "viewport")
    }

    func testSmallFilePolicyIsRich() {
        let profile = DocumentProfile(
            byteCount: 1_000,
            ext: "swift",
            kind: .code,
            avgLineLength: 40,
            maxLineLength: 120,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        let pol = resolvePolicy(for: profile)
        XCTAssertEqual(pol.tier, .rich)
        XCTAssertEqual(routeKind(for: pol), "rich")
    }

    func testLargeFilePolicyIsViewport() {
        let profile = DocumentProfile(
            byteCount: 200_000_000,
            ext: "log",
            kind: .log,
            avgLineLength: 120,
            maxLineLength: 300,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        let pol = resolvePolicy(for: profile)
        XCTAssertNotEqual(pol.tier, .rich)
        XCTAssertEqual(routeKind(for: pol), "viewport")
    }

    func testGigabyteFilePolicyScan() {
        let profile = DocumentProfile(
            byteCount: 1_500_000_000,
            ext: "txt",
            kind: .plain,
            avgLineLength: 80,
            maxLineLength: 200,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        let pol = resolvePolicy(for: profile)
        XCTAssertEqual(pol.tier, .scan)
        XCTAssertEqual(routeKind(for: pol), "viewport")
    }

    func testRichFastBoundary() {
        // Files at/above 50MB → fast (viewport); below → rich.
        // Use a wide avgLineLength (~400) so neither fixture trips the *separate* line-count
        // route (estimatedLines = byteCount/avgLineLength ≥ 200_000 → fast): this test is about
        // the 50MB *byte* boundary in isolation. 49_999_999/400 ≈ 125k lines, well under 200k.
        let below = DocumentProfile(
            byteCount: 49_999_999,
            ext: "txt",
            kind: .plain,
            avgLineLength: 400,
            maxLineLength: 800,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        XCTAssertEqual(resolvePolicy(for: below).tier, .rich)
        XCTAssertEqual(routeKind(for: resolvePolicy(for: below)), "rich")

        let above = DocumentProfile(
            byteCount: 50_000_000,
            ext: "txt",
            kind: .plain,
            avgLineLength: 400,
            maxLineLength: 800,
            hasNewlineInHead: true,
            isWritable: true,
            isBinary: false,
            encoding: .utf8,
            lineEnding: .lf,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: false
        )
        XCTAssertEqual(resolvePolicy(for: above).tier, .fast)
        XCTAssertEqual(routeKind(for: resolvePolicy(for: above)), "viewport")
    }
}
