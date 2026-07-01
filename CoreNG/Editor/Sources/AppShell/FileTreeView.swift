import AppKit
import SwiftUI
import FileKit
import HighlightKit

// MARK: - Theme-derived palette

/// Icon colours for the navigator, derived from the active editor theme so the tree feels
/// part of the same world and retints the instant the theme changes.
struct NavigatorPalette: Equatable {
    var folder, code, data, markup, image, doc, archive, media, shell, fallback: Color
    /// The row-selection highlight — a vivid, on-theme accent (never the system blue).
    var selection: Color

    /// System fallback (used before a theme is applied).
    static let system = NavigatorPalette(
        folder: Color(nsColor: .controlAccentColor), code: .teal, data: .brown, markup: .pink,
        image: .green, doc: .secondary, archive: .gray, media: .purple, shell: .mint, fallback: .secondary,
        selection: Color(nsColor: .controlAccentColor))

    init(folder: Color, code: Color, data: Color, markup: Color, image: Color,
         doc: Color, archive: Color, media: Color, shell: Color, fallback: Color, selection: Color) {
        self.folder = folder; self.code = code; self.data = data; self.markup = markup
        self.image = image; self.doc = doc; self.archive = archive; self.media = media
        self.shell = shell; self.fallback = fallback; self.selection = selection
    }

    /// Map the theme's syntax-token colours onto file-kind icon roles.
    init(theme: Theme) {
        func c(_ t: ThemeColor) -> Color { Color(red: t.r, green: t.g, blue: t.b, opacity: t.a) }
        // Nudge a colour toward white so the selection capsule reads as a bright, on-theme accent.
        func vivid(_ t: ThemeColor) -> Color {
            Color(red: min(1, t.r + (1 - t.r) * 0.18),
                  green: min(1, t.g + (1 - t.g) * 0.18),
                  blue: min(1, t.b + (1 - t.b) * 0.18),
                  opacity: 1)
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

// MARK: - Settings (UserDefaults-backed; ready to surface in a future settings modal)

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

// MARK: - Model

/// Drives the navigator. AppShell owns it; the view observes it. Set `rootURL` to show a
/// folder; bump `reload()` (e.g. from the filesystem watcher) to re-read from disk.
@MainActor
final class FileTreeModel: ObservableObject {
    @Published var rootURL: URL?
    @Published var reloadToken: Int = 0
    @Published var palette: NavigatorPalette = .system
    func reload() { reloadToken &+= 1 }
}

// MARK: - View

struct FileTreeView: View {
    @ObservedObject var model: FileTreeModel
    let onOpen: (URL) -> Void

    @State private var root: FileTreeNode?
    @State private var selection: URL?
    @State private var showHidden = FileTreeSettings.showHidden
    @State private var iconStyle = FileTreeSettings.iconStyle

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            content
        }
        .background(.clear)
        .onAppear(perform: rebuild)
        .onChange(of: model.rootURL) { _ in rebuild() }
        .onChange(of: model.reloadToken) { _ in rebuild() }
        .onChange(of: showHidden) { newValue in
            FileTreeSettings.showHidden = newValue
            rebuild()
        }
        .onChange(of: iconStyle) { newValue in
            FileTreeSettings.iconStyle = newValue
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            if model.rootURL != nil {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(model.palette.folder)   // theme colour, not system blue
            }
            Text(model.rootURL?.lastPathComponent ?? "Navigator")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(model.rootURL?.path ?? "")
            Spacer(minLength: 4)
            Menu {
                Toggle("Show Hidden Files", isOn: $showHidden)
                Picker("Icons", selection: $iconStyle) {
                    ForEach(FileTreeIconStyle.allCases) { Text($0.label).tag($0) }
                }
                Divider()
                Button("Refresh") { model.reload() }
                if let url = model.rootURL {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Navigator options")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let root, let children = root.children, !children.isEmpty {
            List(selection: $selection) {
                OutlineGroup(children, id: \.id, children: \.children) { node in
                    FileRow(node: node, iconStyle: iconStyle, palette: model.palette)
                        .tag(node.url)
                        .contextMenu { rowMenu(node) }
                        .onTapGesture(count: 2) { open(node) }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 22)   // compact default density
            // Row-selection highlight follows the active theme accent, not the system blue.
            .tint(model.palette.selection)
            // Single click (or arrow-key selection) opens a file in place; folders just toggle.
            // No selection animation: animating the whole outline on every selection is a
            // needless main-thread cost on large trees.
            .onChange(of: selection) { newSel in
                guard let url = newSel,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false
                else { return }
                onOpen(url)
            }
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: model.rootURL == nil ? "sidebar.leading" : "folder")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(model.rootURL == nil ? "No folder open" : "Empty folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    // MARK: Row menu

    @ViewBuilder
    private func rowMenu(_ node: FileTreeNode) -> some View {
        if !node.isDirectory {
            Button("Open") { onOpen(node.url) }
        }
        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([node.url])
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node.url.path, forType: .string)
        }
    }

    // MARK: Actions

    private func open(_ node: FileTreeNode) {
        guard !node.isDirectory else { return }
        onOpen(node.url)
    }

    private func rebuild() {
        root = model.rootURL.flatMap { FileTreeNode.root($0, includesHidden: showHidden) }
    }
}

// MARK: - Row

private struct FileRow: View {
    let node: FileTreeNode
    let iconStyle: FileTreeIconStyle
    let palette: NavigatorPalette

    var body: some View {
        HStack(spacing: 6) {
            icon
                .frame(width: 15, height: 15)
            Text(node.name)
                .font(.system(size: 12))
                .foregroundStyle(node.isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 0)   // compact rows by default
        .opacity(node.isHidden ? 0.55 : 1)
    }

    @ViewBuilder
    private var icon: some View {
        switch iconStyle {
        case .native:
            Image(nsImage: FileRow.nativeIcon(for: node.url))
                .resizable()
                .aspectRatio(contentMode: .fit)
        case .symbol:
            Image(systemName: FileRow.symbolName(for: node))
                .font(.system(size: 12, weight: .regular))
                .symbolRenderingMode(.monochrome)   // one flat colour per icon — no multicolour glyphs
                .foregroundStyle(FileRow.symbolColor(for: node, palette: palette))
        }
    }

    private static func nativeIcon(for url: URL) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: 16, height: 16)
        return img
    }

    // Kind → SF Symbol. One flat, uniform style for every row: all outline weights, no filled
    // or brand glyphs (e.g. the Swift bird), so the column reads consistently — colour, not
    // icon shape, carries the file-kind distinction.
    static func symbolName(for node: FileTreeNode) -> String {
        if node.isDirectory { return "folder" }   // always the flat outline folder (no .fill)
        switch node.ext {
        case "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx",
             "go", "rs", "rb", "java", "kt", "c", "h",
             "cpp", "cc", "hpp", "m", "mm", "cs", "php": return "chevron.left.forwardslash.chevron.right"
        case "json", "yaml", "yml", "toml", "plist",
             "xml", "ini", "cfg", "conf":               return "curlybraces"
        case "md", "markdown", "txt", "rtf":            return "doc.text"
        case "html", "htm", "css", "scss":              return "globe"
        case "png", "jpg", "jpeg", "gif", "svg",
             "webp", "heic", "bmp", "tiff", "icns":     return "photo"
        case "pdf":                                     return "doc.richtext"
        case "zip", "tar", "gz", "rar", "7z", "xar",
             "docx", "xlsx", "pptx", "epub":            return "doc.zipper"
        case "mp3", "wav", "aac", "flac", "m4a":        return "music.note"
        case "mp4", "mov", "avi", "mkv", "m4v":         return "film"
        case "sh", "bash", "zsh", "command":            return "terminal"
        default:                                        return "doc"
        }
    }

    // File-kind → a role colour drawn from the active theme, so the tree retints on switch.
    static func symbolColor(for node: FileTreeNode, palette: NavigatorPalette) -> Color {
        if node.isDirectory { return palette.folder }
        switch node.ext {
        case "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "go", "rs",
             "rb", "java", "kt", "c", "h", "cpp", "cc", "hpp", "m", "mm", "cs", "php":
            return palette.code
        case "json", "yaml", "yml", "toml", "xml", "plist", "ini", "cfg", "conf":
            return palette.data
        case "md", "markdown", "txt", "rtf", "html", "htm", "css", "scss":
            return palette.markup
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "bmp", "tiff", "icns":
            return palette.image
        case "pdf":
            return palette.doc
        case "zip", "tar", "gz", "rar", "7z", "xar", "docx", "xlsx", "pptx", "epub":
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
