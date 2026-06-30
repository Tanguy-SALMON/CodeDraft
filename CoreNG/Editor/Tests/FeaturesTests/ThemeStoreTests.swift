import XCTest
@testable import Features
import HighlightKit

final class ThemeStoreTests: XCTestCase {

    private let store = ThemeStore.shared

    // MARK: - Variant count

    func testExactly12Variants() {
        XCTAssertEqual(store.variants.count, 12,
                       "ThemeStore must expose all 12 immersive dark variants from PRP-07.")
    }

    // MARK: - Names are unique

    func testVariantNamesAreUnique() {
        let names = store.variants.map(\.name)
        let unique = Set(names)
        XCTAssertEqual(names.count, unique.count, "Each variant must have a unique name.")
    }

    // MARK: - Variant lookup

    func testLookupByName() {
        let found = store.variant(named: "Black Magic Forest — Deep Undergrowth")
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.name, "Black Magic Forest — Deep Undergrowth")
    }

    func testLookupMissingNameReturnsNil() {
        XCTAssertNil(store.variant(named: "Nonexistent Theme"))
    }

    // MARK: - Color roles non-nil for every variant

    func testEveryVariantHasAllColorRoles() {
        for variant in store.variants {
            for token in HighlightToken.allCases {
                let color = variant.theme.colors[token]
                XCTAssertNotNil(color,
                    "Variant '\(variant.name)' is missing color for token .\(token).")
            }
        }
    }

    // MARK: - color(for:) falls back gracefully

    func testColorForTokenFallsBackToOther() {
        // Verify that querying any token on every variant returns a non-zero alpha color.
        for variant in store.variants {
            for token in HighlightToken.allCases {
                let color = variant.theme.color(for: token)
                XCTAssertGreaterThan(color.a, 0,
                    "Variant '\(variant.name)' token .\(token) alpha must be > 0.")
            }
        }
    }

    // MARK: - Color channels in valid range

    func testColorChannelsInRange() {
        for variant in store.variants {
            for (token, color) in variant.theme.colors {
                XCTAssertTrue(color.r >= 0 && color.r <= 1,
                    "Variant '\(variant.name)' token .\(token): red \(color.r) out of range.")
                XCTAssertTrue(color.g >= 0 && color.g <= 1,
                    "Variant '\(variant.name)' token .\(token): green \(color.g) out of range.")
                XCTAssertTrue(color.b >= 0 && color.b <= 1,
                    "Variant '\(variant.name)' token .\(token): blue \(color.b) out of range.")
                XCTAssertTrue(color.a >= 0 && color.a <= 1,
                    "Variant '\(variant.name)' token .\(token): alpha \(color.a) out of range.")
            }
        }
    }

    // MARK: - ThemeColor hex parser

    func testHexParserRed() {
        let c = ThemeColor(hex: "#ff0000")
        XCTAssertEqual(c.r, 1.0, accuracy: 0.01)
        XCTAssertEqual(c.g, 0.0, accuracy: 0.01)
        XCTAssertEqual(c.b, 0.0, accuracy: 0.01)
        XCTAssertEqual(c.a, 1.0, accuracy: 0.01)
    }

    func testHexParserShorthand() {
        let c = ThemeColor(hex: "#0f0")  // 3-char → #00ff00
        XCTAssertEqual(c.r, 0.0, accuracy: 0.01)
        XCTAssertEqual(c.g, 1.0, accuracy: 0.01)
        XCTAssertEqual(c.b, 0.0, accuracy: 0.01)
    }

    func testHexParserWithAlpha() {
        let c = ThemeColor(hex: "#ffffff80")  // 50% white
        XCTAssertEqual(c.r, 1.0, accuracy: 0.01)
        XCTAssertEqual(c.a, 0.50, accuracy: 0.01)
    }

    func testHexParserMalformedFallsBackToBlack() {
        let c = ThemeColor(hex: "not-a-color")
        XCTAssertEqual(c.r, 0.0)
        XCTAssertEqual(c.g, 0.0)
        XCTAssertEqual(c.b, 0.0)
        XCTAssertEqual(c.a, 1.0)
    }

    // MARK: - Spot-check a specific theme's keyword color

    func testBlackMagicDeepUndergrowthKeyword() {
        guard let v = store.variant(named: "Black Magic Forest — Deep Undergrowth") else {
            return XCTFail("Variant not found")
        }
        // Keyword for this theme is #3dde90
        let kw = v.theme.colors[.keyword]
        XCTAssertNotNil(kw)
        if let kw {
            XCTAssertEqual(kw.r, Double(0x3d) / 255.0, accuracy: 0.005)
            XCTAssertEqual(kw.g, Double(0xde) / 255.0, accuracy: 0.005)
            XCTAssertEqual(kw.b, Double(0x90) / 255.0, accuracy: 0.005)
        }
    }

    func testFutureNeonSynthwaveKeyword() {
        guard let v = store.variant(named: "Future Neon — Synthwave") else {
            return XCTFail("Variant not found")
        }
        // Keyword for Synthwave is #ff6ece
        let kw = v.theme.colors[.keyword]
        XCTAssertNotNil(kw)
        if let kw {
            XCTAssertEqual(kw.r, Double(0xff) / 255.0, accuracy: 0.005)
            XCTAssertEqual(kw.g, Double(0x6e) / 255.0, accuracy: 0.005)
            XCTAssertEqual(kw.b, Double(0xce) / 255.0, accuracy: 0.005)
        }
    }

    // MARK: - Group prefixes

    func testGroupNamesPresent() {
        let names = store.variants.map(\.name)
        XCTAssertTrue(names.contains { $0.hasPrefix("Black Magic Forest") })
        XCTAssertTrue(names.contains { $0.hasPrefix("Future Neon") })
        XCTAssertTrue(names.contains { $0.hasPrefix("LSD Harmonic") })
        XCTAssertTrue(names.contains { $0.hasPrefix("Sand and Sun") })
    }
}
