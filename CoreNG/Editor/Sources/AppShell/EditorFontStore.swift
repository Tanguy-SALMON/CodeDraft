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
        // `NSFontManager.font(withFamily:traits:weight:size:)` frequently returns nil for real,
        // installed families whose internal weight table has no exact "weight 5" member (the
        // 0-15 NSFontManager weight scale doesn't map 1:1 onto every vendor's naming), silently
        // dropping the pick back to the system font while the menu checkmark still shows the
        // family as "selected". Resolve the family's actual Regular face via
        // `availableMembers(ofFamily:)` and construct the font from its PostScript name instead.
        if let name = regularPostScriptName(ofFamily: family), let f = NSFont(name: name, size: size) {
            return f
        }
        if let f = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return f
        }
        return NSFont(name: family, size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Finds the PostScript name of a family's "Regular" face via `availableMembers(ofFamily:)`.
    /// Each member array is `[postscriptName: String, faceName: String, weight: Int, traits: UInt]`.
    /// Prefers a face with no bold/italic/oblique trait or name hint; falls back to the member
    /// whose weight is numerically closest to 5 (NSFontManager's "regular" weight) when no face
    /// is unambiguously plain. Returns nil only if the family has no members at all (e.g. it was
    /// uninstalled mid-session after being listed).
    private static func regularPostScriptName(ofFamily family: String) -> String? {
        guard let members = NSFontManager.shared.availableMembers(ofFontFamily: family), !members.isEmpty else {
            return nil
        }
        func isPlain(_ member: [Any]) -> Bool {
            guard member.count >= 4, let psName = member[0] as? String else { return false }
            let lower = psName.lowercased()
            if lower.contains("bold") || lower.contains("italic") || lower.contains("oblique") { return false }
            if let traitsRaw = (member[3] as? NSNumber)?.uintValue {
                let mask = NSFontTraitMask(rawValue: traitsRaw)
                if mask.contains(.boldFontMask) || mask.contains(.italicFontMask) { return false }
            }
            return true
        }
        if let plain = members.first(where: isPlain), let psName = plain[0] as? String {
            return psName
        }
        func weight(of member: [Any]) -> Int {
            guard member.count >= 3, let n = member[2] as? NSNumber else { return 5 }
            return n.intValue
        }
        guard let closest = members.min(by: { abs(weight(of: $0) - 5) < abs(weight(of: $1) - 5) }) else {
            return nil
        }
        guard let psName = closest[0] as? String else { return nil }
        return psName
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
