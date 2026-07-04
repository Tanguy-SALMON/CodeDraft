import Foundation
import HighlightKit

// MARK: - ThemeVariant

/// Metadata for a named immersive dark theme variant ported from the legacy CodeDraft .cottheme files.
/// Colors are sourced directly from the 12 cottheme JSON files in CodeDraft/Resources/Themes/.
public struct ThemeVariant: Sendable, Equatable {
    public let name: String
    public let theme: Theme

    public init(name: String, theme: Theme) {
        self.name = name
        self.theme = theme
    }
}

// MARK: - ThemeStore

/// Hosts all 12 immersive dark theme variants ported from the legacy .cottheme files.
/// Each variant is converted in-code to a `HighlightKit.Theme` using the color roles:
///   keywords → .keyword   strings → .string    comments → .comment
///   numbers  → .number    types   → .type       variables → .variable
///   text     → .other     (operator/function/punctuation/constant inherit from text or keyword)
///
/// No .cottheme files are bundled in CoreNG — variants are defined purely in Swift.
public struct ThemeStore {
    public static let shared = ThemeStore()

    /// All 12 immersive dark variants, in the same order as the legacy app's PRP-07 sheet.
    public let variants: [ThemeVariant] = [
        // Black Magic Forest
        ThemeVariant(name: "Black Magic Forest — Deep Undergrowth", theme: .make(
            keyword:     ThemeColor(hex: "#3dde90"),
            string:      ThemeColor(hex: "#78c48a"),
            comment:     ThemeColor(hex: "#506858"),
            number:      ThemeColor(hex: "#ffd060"),
            type:        ThemeColor(hex: "#5dffd8"),
            variable:    ThemeColor(hex: "#70c4be"),
            other:       ThemeColor(hex: "#b8ccb8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#3dde90")
        )),
        ThemeVariant(name: "Black Magic Forest — Moonlight", theme: .make(
            keyword:     ThemeColor(hex: "#6dff6d"),
            string:      ThemeColor(hex: "#7dba90"),
            comment:     ThemeColor(hex: "#507868"),
            number:      ThemeColor(hex: "#ffe080"),
            type:        ThemeColor(hex: "#a0ffd4"),
            variable:    ThemeColor(hex: "#4ad4b8"),
            other:       ThemeColor(hex: "#c8dcba"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#6dff6d")
        )),
        ThemeVariant(name: "Black Magic Forest — Witch Hour", theme: .make(
            keyword:     ThemeColor(hex: "#94ff60"),
            string:      ThemeColor(hex: "#a8ff80"),
            comment:     ThemeColor(hex: "#60587A"),
            number:      ThemeColor(hex: "#ff9cc0"),
            type:        ThemeColor(hex: "#60e8ff"),
            variable:    ThemeColor(hex: "#64ffc8"),
            other:       ThemeColor(hex: "#d8cce8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#94ff60")
        )),
        // Future Neon
        ThemeVariant(name: "Future Neon — Deep City", theme: .make(
            keyword:     ThemeColor(hex: "#41c9ff"),
            string:      ThemeColor(hex: "#63f57a"),
            comment:     ThemeColor(hex: "#506080"),
            number:      ThemeColor(hex: "#ff7b52"),
            type:        ThemeColor(hex: "#ff5ab8"),
            variable:    ThemeColor(hex: "#29efd0"),
            other:       ThemeColor(hex: "#b8c8e8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#41c9ff")
        )),
        ThemeVariant(name: "Future Neon — Midnight", theme: .make(
            keyword:     ThemeColor(hex: "#00d4ff"),
            string:      ThemeColor(hex: "#39d353"),
            comment:     ThemeColor(hex: "#525575"),
            number:      ThemeColor(hex: "#ffe000"),
            type:        ThemeColor(hex: "#ff2b96"),
            variable:    ThemeColor(hex: "#00ffcb"),
            other:       ThemeColor(hex: "#e8e8f4"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#00d4ff")
        )),
        ThemeVariant(name: "Future Neon — Synthwave", theme: .make(
            keyword:     ThemeColor(hex: "#ff6ece"),
            string:      ThemeColor(hex: "#ccff00"),
            comment:     ThemeColor(hex: "#605080"),
            number:      ThemeColor(hex: "#ffff00"),
            type:        ThemeColor(hex: "#01cdfe"),
            variable:    ThemeColor(hex: "#05ffa1"),
            other:       ThemeColor(hex: "#e0d0ff"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#ff6ece")
        )),
        // LSD Harmonic
        ThemeVariant(name: "LSD Harmonic — Aurora", theme: .make(
            keyword:     ThemeColor(hex: "#5dd8a8"),
            string:      ThemeColor(hex: "#58d8f8"),
            comment:     ThemeColor(hex: "#4A7888"),
            number:      ThemeColor(hex: "#f86898"),
            type:        ThemeColor(hex: "#d060f8"),
            variable:    ThemeColor(hex: "#f0e068"),
            other:       ThemeColor(hex: "#e4f2f8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#5dd8a8")
        )),
        ThemeVariant(name: "LSD Harmonic — Chromatic", theme: .make(
            keyword:     ThemeColor(hex: "#ff5088"),
            string:      ThemeColor(hex: "#48ff80"),
            comment:     ThemeColor(hex: "#5C4A70"),
            number:      ThemeColor(hex: "#28d8ff"),
            type:        ThemeColor(hex: "#ff9828"),
            variable:    ThemeColor(hex: "#ff7848"),
            other:       ThemeColor(hex: "#f8f2ff"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#ff5088")
        )),
        ThemeVariant(name: "LSD Harmonic — Prismatic", theme: .make(
            keyword:     ThemeColor(hex: "#ff66b3"),
            string:      ThemeColor(hex: "#50e878"),
            comment:     ThemeColor(hex: "#4C4880"),
            number:      ThemeColor(hex: "#30d8f0"),
            type:        ThemeColor(hex: "#ff8833"),
            variable:    ThemeColor(hex: "#66aaff"),
            other:       ThemeColor(hex: "#f4f0ff"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#ff66b3")
        )),
        // Sand and Sun
        ThemeVariant(name: "Sand and Sun — Coastal Citrus", theme: .make(
            keyword:     ThemeColor(hex: "#e8d040"),
            string:      ThemeColor(hex: "#70d890"),
            comment:     ThemeColor(hex: "#585E50"),
            number:      ThemeColor(hex: "#f07840"),
            type:        ThemeColor(hex: "#40c8d0"),
            variable:    ThemeColor(hex: "#a8c870"),
            other:       ThemeColor(hex: "#dce8d8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#e8d040")
        )),
        ThemeVariant(name: "Sand and Sun — Dusk Dunes", theme: .make(
            keyword:     ThemeColor(hex: "#f0c030"),
            string:      ThemeColor(hex: "#9ab870"),
            comment:     ThemeColor(hex: "#685848"),
            number:      ThemeColor(hex: "#e05858"),
            type:        ThemeColor(hex: "#d06890"),
            variable:    ThemeColor(hex: "#c8a060"),
            other:       ThemeColor(hex: "#e0c8a8"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#f0c030")
        )),
        ThemeVariant(name: "Sand and Sun — Scorched Earth", theme: .make(
            keyword:     ThemeColor(hex: "#f5d020"),
            string:      ThemeColor(hex: "#c4925a"),
            comment:     ThemeColor(hex: "#706050"),
            number:      ThemeColor(hex: "#e85830"),
            type:        ThemeColor(hex: "#e07830"),
            variable:    ThemeColor(hex: "#c8b878"),
            other:       ThemeColor(hex: "#e8d8b0"),
            background:  ThemeColor(hex: "#1a1a1a"),
            accent:      ThemeColor(hex: "#f5d020")
        )),
    ]

    /// Look up a variant by exact name (case-sensitive, matching .cottheme file stem).
    public func variant(named name: String) -> ThemeVariant? {
        variants.first { $0.name == name }
    }
}

// MARK: - Theme convenience builder

private extension Theme {
    /// Build a `Theme` from the six cottheme color roles.
    /// function/operator/punctuation/constant are derived from keyword/variable
    /// since the legacy format doesn't expose them directly.
    static func make(
        keyword: ThemeColor,
        string: ThemeColor,
        comment: ThemeColor,
        number: ThemeColor,
        type: ThemeColor,
        variable: ThemeColor,
        other: ThemeColor,
        background: ThemeColor? = nil,
        accent: ThemeColor? = nil,
        caret: ThemeColor? = nil
    ) -> Theme {
        Theme(colors: [
            .keyword:     keyword,
            .string:      string,
            .comment:     comment,
            .number:      number,
            .type:        `type`,
            .variable:    variable,
            .function:    keyword,      // inherit keyword tint — closest legacy match
            .operator:    other,
            .punctuation: other,
            .constant:    number,       // numbers and constants share the same role in cottheme
            .other:       other,
        ], background: background, accent: accent, caret: caret)
    }
}

// MARK: - ThemeColor hex initialiser

extension ThemeColor {
    /// Parses a CSS hex string (#RGB, #RRGGBB, or #RRGGBBAA).
    /// Falls back to black on malformed input (shouldn't occur with hard-coded values).
    init(hex: String) {
        var h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        // Expand 3-char shorthand
        if h.count == 3 {
            h = h.flatMap { String(repeating: $0, count: 2) }.joined()
        }
        guard h.count >= 6, let value = UInt32(h.prefix(6), radix: 16) else {
            self.init(r: 0, g: 0, b: 0, a: 1); return
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8)  & 0xFF) / 255.0
        let b = Double( value        & 0xFF) / 255.0
        let a: Double
        if h.count >= 8, let alpha = UInt8(h.dropFirst(6).prefix(2), radix: 16) {
            a = Double(alpha) / 255.0
        } else {
            a = 1.0
        }
        self.init(r: r, g: g, b: b, a: a)
    }
}
