import XCTest
import FileKit
@testable import ProfileKit

final class PolicyResolverTests: XCTestCase {

    func makeProfile(
        byteCount: Int = 1024,
        ext: String = "swift",
        kind: ContentKind = .code,
        avgLineLength: Int = 80,
        maxLineLength: Int = 100,
        hasNewlineInHead: Bool = true,
        isWritable: Bool = true,
        isBinary: Bool = false,
        lineEnding: LineEnding = .lf,
        isSlowVolume: Bool = false,
        isGrowing: Bool = false,
        isGenerated: Bool = false
    ) -> DocumentProfile {
        DocumentProfile(
            byteCount: byteCount, ext: ext, kind: kind,
            avgLineLength: avgLineLength, maxLineLength: maxLineLength,
            hasNewlineInHead: hasNewlineInHead, isWritable: isWritable,
            isBinary: isBinary, encoding: .utf8, lineEnding: lineEnding,
            isSlowVolume: isSlowVolume, isGrowing: isGrowing, isGenerated: isGenerated
        )
    }

    // MARK: - Situations table

    func testCodeSmallIsRichFullHighlight() {
        let p = makeProfile(byteCount: 10_000, kind: .code)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .rich)
        XCTAssertEqual(pol.highlight, .full)
        XCTAssertTrue(pol.capabilities.contains(.multiCursor))
        XCTAssertTrue(pol.capabilities.contains(.syntaxHighlight))
        XCTAssertEqual(pol.viewMode, .text)
    }

    func testMinifiedBlobIsScanCharBudget() {
        // No newlines in head sample = pathological one-huge-line
        let p = makeProfile(byteCount: 500_000, kind: .plain, maxLineLength: 500_000, hasNewlineInHead: false)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .scan)
        XCTAssertNotNil(pol.render.charBudgetPerFrame)
        XCTAssertTrue(pol.statusLabel.contains("Scan mode"))
    }

    func testLogIsFastTailLevelColoring() {
        let p = makeProfile(byteCount: 5_000_000, kind: .log)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .fast)
        XCTAssertTrue(pol.capabilities.contains(.tailFollow))
        XCTAssertTrue(pol.capabilities.contains(.levelColoring))
        XCTAssertEqual(pol.highlight, .levelColoring)
    }

    func testCSVGetsColumnView() {
        let p = makeProfile(byteCount: 10_000, kind: .csv)
        let pol = resolvePolicy(for: p)
        XCTAssertTrue(pol.capabilities.contains(.columnView))
        XCTAssertTrue(pol.statusLabel.contains("Column view"))
    }

    func testJSONGetsFoldingValidate() {
        let p = makeProfile(byteCount: 10_000, kind: .json)
        let pol = resolvePolicy(for: p)
        XCTAssertTrue(pol.capabilities.contains(.folding))
        XCTAssertTrue(pol.capabilities.contains(.validate))
        XCTAssertTrue(pol.statusLabel.contains("Folding"))
    }

    func testXMLGetsFoldingValidate() {
        let p = makeProfile(byteCount: 10_000, kind: .xml)
        let pol = resolvePolicy(for: p)
        XCTAssertTrue(pol.capabilities.contains(.folding))
        XCTAssertTrue(pol.capabilities.contains(.validate))
    }

    func testSQLDumpIsFastStatementNav() {
        // Forced to fast regardless of size — see the comment on the .sqlDump case in
        // Policy.swift.refine: rich tier's open path does an unbounded full-file read that
        // silently fails to produce a window on large files (confirmed empirically).
        let p = makeProfile(byteCount: 10_000, kind: .sqlDump)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .fast)
        XCTAssertTrue(pol.capabilities.contains(.statementNav))
        XCTAssertTrue(pol.statusLabel.contains("SQL dump"))
    }

    func testDiffGetsHunkColoring() {
        let p = makeProfile(byteCount: 10_000, kind: .diff)
        let pol = resolvePolicy(for: p)
        XCTAssertTrue(pol.capabilities.contains(.hunkColoring))
        XCTAssertEqual(pol.highlight, .hunkColoring)
        XCTAssertTrue(pol.statusLabel.contains("Diff"))
    }

    func testBinaryIsScanHex() {
        let p = makeProfile(byteCount: 10_000, kind: .binary, isBinary: true)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.tier, .scan)
        XCTAssertEqual(pol.viewMode, .hex)
        XCTAssertTrue(pol.capabilities.contains(.hexView))
        XCTAssertEqual(pol.highlight, .none)
        XCTAssertTrue(pol.statusLabel.contains("Binary"))
    }

    func testReadOnlyDropsEditChrome() {
        let p = makeProfile(byteCount: 10_000, kind: .code, isWritable: false)
        let pol = resolvePolicy(for: p)
        XCTAssertFalse(pol.capabilities.contains(.editChrome))
        XCTAssertFalse(pol.capabilities.contains(.multiCursor))
        XCTAssertTrue(pol.statusLabel.contains("Read-only"))
    }

    func testSlowVolumeAsyncFlag() {
        let p = makeProfile(byteCount: 10_000, kind: .code, isSlowVolume: true)
        let pol = resolvePolicy(for: p)
        XCTAssertTrue(pol.statusLabel.contains("slow volume"))
    }

    func testGrowingLogIsFollow() {
        let p = makeProfile(byteCount: 5_000_000, kind: .log, isGrowing: true)
        let pol = resolvePolicy(for: p)
        XCTAssertEqual(pol.viewMode, .follow)
        XCTAssertTrue(pol.capabilities.contains(.tailFollow))
        XCTAssertTrue(pol.statusLabel.contains("tailing") || pol.statusLabel.contains("follow"))
    }

    func testGeneratedIsReadMostly() {
        let p = makeProfile(byteCount: 10_000, kind: .plain, isGenerated: true)
        let pol = resolvePolicy(for: p)
        XCTAssertFalse(pol.capabilities.contains(.editChrome))
        XCTAssertTrue(pol.statusLabel.contains("Generated"))
    }

    // MARK: - Threshold tests

    func testThresholds() {
        // < 50 MB code -> Rich
        let small = makeProfile(byteCount: 10_000_000, kind: .code)
        XCTAssertEqual(resolvePolicy(for: small).tier, .rich)

        // 50 MB - 1 GB plain -> Fast
        let mid = makeProfile(byteCount: 50_000_000, kind: .plain)
        XCTAssertEqual(resolvePolicy(for: mid).tier, .fast)

        // >= 1 GB -> Scan
        let huge = makeProfile(byteCount: 1_000_000_000, kind: .plain)
        XCTAssertEqual(resolvePolicy(for: huge).tier, .scan)
    }

    // MARK: - No power / line-ending branching

    func testNoPowerOrLineEndingBranch() {
        // Two profiles identical except lineEnding -> same policy
        let p1 = makeProfile(byteCount: 10_000, kind: .code, lineEnding: .lf)
        let p2 = makeProfile(byteCount: 10_000, kind: .code, lineEnding: .crlf)
        let pol1 = resolvePolicy(for: p1)
        let pol2 = resolvePolicy(for: p2)
        XCTAssertEqual(pol1.tier, pol2.tier)
        XCTAssertEqual(pol1.capabilities, pol2.capabilities)
        XCTAssertEqual(pol1.viewMode, pol2.viewMode)
        XCTAssertEqual(pol1.highlight, pol2.highlight)
    }
}
