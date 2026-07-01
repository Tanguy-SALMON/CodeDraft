/// RGBA colour value for use in a Theme.
/// All channels are in the range 0…1.
/// No dependency on AppKit or any UI framework.
public struct ThemeColor: Sendable, Equatable {
    public let r, g, b, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }
}

/// A mapping from HighlightToken to ThemeColor.
public struct Theme: Sendable, Equatable {
    public var colors: [HighlightToken: ThemeColor]
    public var background: ThemeColor?  // editor + window background
    public var accent: ThemeColor?      // control accent override
    public var caret: ThemeColor?       // insertion-point (caret) colour

    public init(colors: [HighlightToken: ThemeColor],
                background: ThemeColor? = nil,
                accent: ThemeColor? = nil,
                caret: ThemeColor? = nil) {
        self.colors = colors
        self.background = background
        self.accent = accent
        self.caret = caret
    }

    /// Look up the colour for a token; falls back to `.other`.
    public func color(for t: HighlightToken) -> ThemeColor {
        colors[t] ?? colors[.other] ?? ThemeColor(r: 0, g: 0, b: 0)
    }

    /// The insertion-point colour: an explicit `caret`, else the `accent`, else the (always
    /// vivid) keyword colour — so the caret is guaranteed to be a vibrant, theme-derived hue
    /// rather than the dull system default.
    public var caretColor: ThemeColor {
        caret ?? accent ?? color(for: .keyword)
    }

    // MARK: — Built-in themes

    /// A light-background theme inspired by Xcode's default light theme.
    public static let defaultLight: Theme = Theme(colors: [
        .keyword:     ThemeColor(r: 0.64, g: 0.00, b: 0.55),   // purple
        .string:      ThemeColor(r: 0.77, g: 0.10, b: 0.09),   // red-ish
        .comment:     ThemeColor(r: 0.25, g: 0.50, b: 0.25),   // green
        .number:      ThemeColor(r: 0.11, g: 0.20, b: 0.80),   // blue
        .type:        ThemeColor(r: 0.11, g: 0.44, b: 0.55),   // teal
        .function:    ThemeColor(r: 0.12, g: 0.39, b: 0.75),   // blue-ish
        .variable:    ThemeColor(r: 0.25, g: 0.25, b: 0.25),   // dark grey
        .operator:    ThemeColor(r: 0.00, g: 0.00, b: 0.00),   // black
        .punctuation: ThemeColor(r: 0.20, g: 0.20, b: 0.20),   // near-black
        .constant:    ThemeColor(r: 0.40, g: 0.20, b: 0.60),   // violet
        .other:       ThemeColor(r: 0.00, g: 0.00, b: 0.00),   // black
    ], caret: ThemeColor(r: 0.78, g: 0.12, b: 0.88))           // vibrant magenta-purple (#C71FE0)

    /// A dark-background theme inspired by Xcode's default dark theme.
    public static let defaultDark: Theme = Theme(colors: [
        .keyword:     ThemeColor(r: 0.96, g: 0.45, b: 0.89),   // pink
        .string:      ThemeColor(r: 0.99, g: 0.53, b: 0.43),   // salmon
        .comment:     ThemeColor(r: 0.42, g: 0.64, b: 0.42),   // muted green
        .number:      ThemeColor(r: 0.45, g: 0.70, b: 0.99),   // light blue
        .type:        ThemeColor(r: 0.42, g: 0.85, b: 0.85),   // cyan
        .function:    ThemeColor(r: 0.40, g: 0.68, b: 0.99),   // sky blue
        .variable:    ThemeColor(r: 0.85, g: 0.85, b: 0.85),   // light grey
        .operator:    ThemeColor(r: 1.00, g: 1.00, b: 1.00),   // white
        .punctuation: ThemeColor(r: 0.80, g: 0.80, b: 0.80),   // grey
        .constant:    ThemeColor(r: 0.78, g: 0.60, b: 0.99),   // lavender
        .other:       ThemeColor(r: 0.95, g: 0.95, b: 0.95),   // near-white
    ], caret: ThemeColor(r: 0.36, g: 0.91, b: 1.00))           // vibrant cyan (#5CE8FF)
}
