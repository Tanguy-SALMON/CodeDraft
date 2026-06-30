import AppKit

enum EditorFontStore {
    private static let familyKey = "EditorFontFamily"
    private static let sizeKey = "EditorFontSize"
    static let sfMono = "SF Mono"

    static func currentFamily() -> String {
        UserDefaults.standard.string(forKey: familyKey) ?? sfMono
    }

    static func currentSize() -> CGFloat {
        let s = UserDefaults.standard.double(forKey: sizeKey)
        return s > 0 ? s : 13
    }

    static func current() -> NSFont {
        font(family: currentFamily(), size: currentSize())
    }

    static func font(family: String, size: CGFloat) -> NSFont {
        if family == sfMono {
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        if let f = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return f
        }
        return NSFont(name: family, size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func setFamily(_ family: String) {
        UserDefaults.standard.set(family, forKey: familyKey)
    }

    static func setSize(_ size: CGFloat) {
        UserDefaults.standard.set(Double(max(7, min(48, size))), forKey: sizeKey)
    }

    // SF Mono first, then every installed fixed-pitch family, sorted.
    static func monospacedFamilies() -> [String] {
        let fm = NSFontManager.shared
        var fams: [String] = []
        for fam in fm.availableFontFamilies {
            guard fam != sfMono else { continue }
            if let f = fm.font(withFamily: fam, traits: [], weight: 5, size: 12), f.isFixedPitch {
                fams.append(fam)
            }
        }
        return [sfMono] + fams.sorted()
    }
}
