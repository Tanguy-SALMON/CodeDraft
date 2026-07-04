import AppKit
import SwiftUI

/// Single source of truth for the CodeDraft brand mark (the open "C" + dot-matrix logo) shown
/// inside the app — the About panel, the Settings ▸ About tab, and anywhere else it reads well.
enum BrandMark {

    /// The full-colour app icon (C + dot matrix on the dark squircle), loaded from the bundle.
    /// Falls back to the live application icon when the bundled PNG isn't present (e.g. `swift run`,
    /// which has no `Contents/Resources`), so callers always get *some* mark.
    static func appIcon() -> NSImage {
        if let url = Bundle.main.url(forResource: "app-icon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 128, height: 128))
    }

    static let name = "CodeDraft"
    static let tagline = "Open anything. Keep everything."

    /// "Version 2.3.60 (…)" from the bundle's Info.plist, tolerant of missing keys.
    static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short, build) {
        case let (v?, b?): return "Version \(v) (\(b))"
        case let (v?, nil): return "Version \(v)"
        default: return ""
        }
    }
}

/// A reusable SwiftUI logo lockup: the app mark, name, tagline, and version — centred.
struct BrandLockup: View {
    var iconSize: CGFloat = 84

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: BrandMark.appIcon())
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
                .accessibilityLabel(Text(BrandMark.name))
            VStack(spacing: 4) {
                Text(BrandMark.name)
                    .font(.system(size: 19, weight: .semibold))
                Text(BrandMark.tagline)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                if !BrandMark.versionString.isEmpty {
                    Text(BrandMark.versionString)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
        }
    }
}
