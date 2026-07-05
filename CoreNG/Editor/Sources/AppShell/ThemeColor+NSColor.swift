import AppKit
import HighlightKit

extension NSColor {
    /// Bridge a theme's `ThemeColor` (r/g/b/a Doubles) to an `NSColor`. The whole app
    /// converts theme colours this way, so keep it in one place.
    convenience init(_ c: ThemeColor) {
        self.init(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}
