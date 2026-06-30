import XCTest
@testable import Features

final class EditorGridTests: XCTestCase {

    // MARK: - GridMetrics

    func testGridMetricsCustomSpacing() {
        let metrics = GridMetrics(horizontalSpacing: 8, verticalSpacing: 17)
        XCTAssertEqual(metrics.horizontalSpacing, 8)
        XCTAssertEqual(metrics.verticalSpacing, 17)
    }

    func testGridMetricsFromFontSizePositive() {
        let metrics = GridMetrics(fontSize: 13)
        XCTAssertGreaterThan(metrics.horizontalSpacing, 0, "Horizontal spacing must be positive")
        XCTAssertGreaterThan(metrics.verticalSpacing, 0, "Vertical spacing must be positive")
    }

    func testGridMetricsDefaultInit() {
        let metrics = GridMetrics()
        XCTAssertGreaterThan(metrics.horizontalSpacing, 0)
        XCTAssertGreaterThan(metrics.verticalSpacing, 0)
    }

    func testGridMetricsSmallerFontHasSmallerSpacing() {
        let small = GridMetrics(fontSize: 10)
        let large = GridMetrics(fontSize: 20)
        XCTAssertLessThan(small.horizontalSpacing, large.horizontalSpacing,
                          "Smaller font size should give smaller horizontal spacing")
        XCTAssertLessThan(small.verticalSpacing, large.verticalSpacing,
                          "Smaller font size should give smaller vertical spacing")
    }

    func testGridMetricsSpacingProportionalToFontSize() {
        let m1 = GridMetrics(fontSize: 13)
        let m2 = GridMetrics(fontSize: 26)
        // 2x font size should give ~2x spacing (within 10% tolerance)
        let hRatio = m2.horizontalSpacing / m1.horizontalSpacing
        let vRatio = m2.verticalSpacing / m1.verticalSpacing
        XCTAssertGreaterThan(hRatio, 1.8, "2x font size should give ~2x horizontal spacing")
        XCTAssertGreaterThan(vRatio, 1.8, "2x font size should give ~2x vertical spacing")
    }

    // MARK: - Grid toggle state

    @MainActor
    func testEditorGridFeatureInit() {
        let feature = EditorGridFeature()
        // Feature initializes without error
        XCTAssertNotNil(feature)
    }
}
