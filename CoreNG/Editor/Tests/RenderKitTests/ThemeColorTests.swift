import XCTest
import AppKit
import HighlightKit
@testable import RenderKit

// Helper: convert ThemeColor to NSColor (the mapping RenderKit uses internally)
private func nsColor(from tc: ThemeColor) -> NSColor {
    NSColor(calibratedRed: CGFloat(tc.r), green: CGFloat(tc.g), blue: CGFloat(tc.b), alpha: CGFloat(tc.a))
}

final class ThemeColorTests: XCTestCase {

    func test_themeColor_to_nscolor_channels_preserved() {
        let tc = ThemeColor(r: 0.5, g: 0.25, b: 0.75, a: 1.0)
        let c = nsColor(from: tc)
        var r: CGFloat = 0; var g: CGFloat = 0; var b: CGFloat = 0; var a: CGFloat = 0
        c.usingColorSpace(.genericRGB)?.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 0.5, accuracy: 0.01)
        XCTAssertEqual(g, 0.25, accuracy: 0.01)
        XCTAssertEqual(b, 0.75, accuracy: 0.01)
        XCTAssertEqual(a, 1.0, accuracy: 0.01)
    }

    func test_themeColor_black() {
        let tc = ThemeColor(r: 0, g: 0, b: 0, a: 1)
        let c = nsColor(from: tc)
        var r: CGFloat = 0; var g: CGFloat = 0; var b: CGFloat = 0
        c.usingColorSpace(.genericRGB)?.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0, accuracy: 0.001)
        XCTAssertEqual(g, 0, accuracy: 0.001)
        XCTAssertEqual(b, 0, accuracy: 0.001)
    }

    func test_themeColor_white() {
        let tc = ThemeColor(r: 1, g: 1, b: 1, a: 1)
        let c = nsColor(from: tc)
        var r: CGFloat = 0; var g: CGFloat = 0; var b: CGFloat = 0
        c.usingColorSpace(.genericRGB)?.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 1, accuracy: 0.001)
        XCTAssertEqual(g, 1, accuracy: 0.001)
        XCTAssertEqual(b, 1, accuracy: 0.001)
    }

    func test_themeColor_alpha_transparency() {
        let tc = ThemeColor(r: 1, g: 0, b: 0, a: 0.5)
        let c = nsColor(from: tc)
        var a: CGFloat = 0
        c.usingColorSpace(.genericRGB)?.getRed(nil, green: nil, blue: nil, alpha: &a)
        XCTAssertEqual(a, 0.5, accuracy: 0.01)
    }

    func test_theme_default_light_has_all_tokens() {
        let theme = Theme.defaultLight
        for token in HighlightToken.allCases {
            // Should not crash / should have a color
            let tc = theme.color(for: token)
            // all values should be 0-1
            XCTAssertGreaterThanOrEqual(tc.r, 0)
            XCTAssertLessThanOrEqual(tc.r, 1)
        }
    }

    func test_theme_color_for_fallback() {
        // A theme with only .other defined
        let theme = Theme(colors: [.other: ThemeColor(r: 0.1, g: 0.2, b: 0.3)])
        let tc = theme.color(for: .keyword)  // .keyword not defined, falls back to .other
        XCTAssertEqual(tc.r, 0.1, accuracy: 0.001)
        XCTAssertEqual(tc.g, 0.2, accuracy: 0.001)
        XCTAssertEqual(tc.b, 0.3, accuracy: 0.001)
    }
}
