import AppKit
import FileKit
import HighlightKit

// MARK: - Theme-derived palette

/// Icon colours for the navigator, derived from the active editor theme so the tree feels part
/// of the same world and retints the instant the theme changes. AppKit `NSColor` (the navigator
/// is an `NSOutlineView`, not SwiftUI).
struct NavigatorPalette: Equatable {
    var folder, code, data, markup, image, doc, archive, media, shell, fallback: NSColor
    /// The row-selection highlight — a vivid, on-theme accent (never the system blue).
    var selection: NSColor

    /// System fallback (used before a theme is applied).
    static let system = NavigatorPalette(
        folder: .controlAccentColor, code: .systemTeal, data: .systemBrown, markup: .systemPink,
        image: .systemGreen, doc: .secondaryLabelColor, archive: .systemGray, media: .systemPurple,
        shell: .systemMint, fallback: .secondaryLabelColor, selection: .controlAccentColor)

    init(folder: NSColor, code: NSColor, data: NSColor, markup: NSColor, image: NSColor,
         doc: NSColor, archive: NSColor, media: NSColor, shell: NSColor, fallback: NSColor,
         selection: NSColor) {
        self.folder = folder; self.code = code; self.data = data; self.markup = markup
        self.image = image; self.doc = doc; self.archive = archive; self.media = media
        self.shell = shell; self.fallback = fallback; self.selection = selection
    }

    /// Map the theme's syntax-token colours onto file-kind icon roles.
    init(theme: Theme) {
        func c(_ t: ThemeColor) -> NSColor { NSColor(srgbRed: t.r, green: t.g, blue: t.b, alpha: t.a) }
        // Nudge a colour toward white so the selection capsule reads as a bright, on-theme accent.
        func vivid(_ t: ThemeColor) -> NSColor {
            NSColor(srgbRed: min(1, t.r + (1 - t.r) * 0.18),
                    green: min(1, t.g + (1 - t.g) * 0.18),
                    blue: min(1, t.b + (1 - t.b) * 0.18), alpha: 1)
        }
        folder   = theme.accent.map(c) ?? c(theme.caretColor)
        code     = c(theme.color(for: .keyword))
        data     = c(theme.color(for: .number))
        markup   = c(theme.color(for: .string))
        image    = c(theme.color(for: .type))
        doc      = c(theme.color(for: .comment))
        archive  = c(theme.color(for: .variable))
        media    = c(theme.color(for: .constant))
        shell    = c(theme.color(for: .function))
        fallback = c(theme.color(for: .variable))
        selection = vivid(theme.accent ?? theme.caretColor)
    }
}

// MARK: - Settings (UserDefaults-backed)

enum FileTreeIconStyle: String, CaseIterable, Identifiable {
    case symbol   // colored SF Symbols per file kind (sleek on a dark sidebar)
    case native   // real Finder file icons (NSWorkspace)
    var id: String { rawValue }
    var label: String { self == .symbol ? "Colored Symbols" : "Finder Icons" }
}

enum FileTreeSettings {
    private static let hiddenKey = "NavigatorShowHidden"
    private static let iconKey = "NavigatorIconStyle"

    static var showHidden: Bool {
        get { UserDefaults.standard.bool(forKey: hiddenKey) }
        set { UserDefaults.standard.set(newValue, forKey: hiddenKey) }
    }
    static var iconStyle: FileTreeIconStyle {
        get { UserDefaults.standard.string(forKey: iconKey).flatMap(FileTreeIconStyle.init) ?? .symbol }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: iconKey) }
    }
}

// MARK: - Icon catalogue (one flat, uniform SF-Symbol style; colour carries the file kind)

enum FileIcon {

    /// Native Finder icon (16×16) for a URL — used by the "Finder Icons" style.
    static func nativeIcon(for url: URL) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: 16, height: 16)
        return img
    }

    /// Kind → SF Symbol. All outline weights, no filled/brand glyphs, so the column reads
    /// consistently — colour (not icon shape) carries the file-kind distinction.
    static func symbolName(for node: FileTreeNode) -> String {
        if node.isDirectory { return "folder" }
        switch node.ext {
        case "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx",
             "go", "rs", "rb", "java", "kt", "c", "h",
             "cpp", "cc", "hpp", "m", "mm", "cs", "php":         return "chevron.left.forwardslash.chevron.right"
        case "json", "yaml", "yml", "toml", "plist",
             "xml", "ini", "cfg", "conf", "env":                return "curlybraces"
        case "md", "markdown", "txt", "rtf":                    return "doc.text"
        case "html", "htm", "css", "scss", "sass", "less":      return "globe"
        case "png", "jpg", "jpeg", "gif", "svg",
             "webp", "heic", "bmp", "tiff", "icns", "ico":      return "photo"
        case "pdf":                                             return "doc.richtext"
        case "zip", "tar", "gz", "bz2", "rar", "7z", "xar",
             "docx", "xlsx", "pptx", "epub":                    return "doc.zipper"
        case "mp3", "wav", "aac", "flac", "m4a":                return "music.note"
        case "mp4", "mov", "avi", "mkv", "m4v":                 return "film"
        case "sh", "bash", "zsh", "command":                   return "terminal"
        default:                                                return "doc"
        }
    }

    static func color(for node: FileTreeNode, palette: NavigatorPalette) -> NSColor {
        if node.isDirectory { return palette.folder }
        switch node.ext {
        case "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "go", "rs",
             "rb", "java", "kt", "c", "h", "cpp", "cc", "hpp", "m", "mm", "cs", "php":
            return palette.code
        case "json", "yaml", "yml", "toml", "xml", "plist", "ini", "cfg", "conf", "env":
            return palette.data
        case "md", "markdown", "txt", "rtf", "html", "htm", "css", "scss", "sass", "less":
            return palette.markup
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "bmp", "tiff", "icns", "ico":
            return palette.image
        case "pdf":
            return palette.doc
        case "zip", "tar", "gz", "bz2", "rar", "7z", "xar", "docx", "xlsx", "pptx", "epub":
            return palette.archive
        case "mp3", "wav", "aac", "flac", "m4a", "mp4", "mov", "avi", "mkv", "m4v":
            return palette.media
        case "sh", "bash", "zsh", "command":
            return palette.shell
        default:
            return palette.fallback
        }
    }
}
