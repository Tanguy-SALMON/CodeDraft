import Foundation

/// A lazily-loaded node in a file-system tree.
///
/// Foundation-only and UI-agnostic on purpose: the same model backs the SwiftUI
/// `OutlineGroup` navigator today and could back an `NSOutlineView` later without change.
/// Children are read from disk on first access (directories only) and cached; call
/// `reload()` to drop the cache after a filesystem change.
public final class FileTreeNode: Identifiable, Hashable {

    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let sizeBytes: Int?
    public weak var parent: FileTreeNode?

    /// Whether hidden entries are included when loading children (propagated down the tree).
    public let includesHidden: Bool

    public var id: URL { url }
    public var ext: String { url.pathExtension.lowercased() }

    private var didLoad = false
    private var loadedChildren: [FileTreeNode] = []

    private static let metadataKeys: [URLResourceKey] =
        [.isDirectoryKey, .isHiddenKey, .fileSizeKey, .isSymbolicLinkKey, .nameKey]

    public init(url: URL, parent: FileTreeNode? = nil, includesHidden: Bool = false) throws {
        let v = try url.resourceValues(forKeys: Set(Self.metadataKeys))
        self.url = url
        self.name = v.name ?? url.lastPathComponent
        self.isDirectory = v.isDirectory ?? false
        self.isHidden = v.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.isSymlink = v.isSymbolicLink ?? false
        self.sizeBytes = v.fileSize
        self.parent = parent
        self.includesHidden = includesHidden
    }

    /// Non-throwing root builder. Returns `nil` if the URL can't be read.
    public static func root(_ url: URL, includesHidden: Bool = false) -> FileTreeNode? {
        try? FileTreeNode(url: url, includesHidden: includesHidden)
    }

    /// Lazily-loaded, display-sorted children. `nil` for a file (a leaf — no disclosure
    /// triangle). Directories return an array (possibly empty). The read is synchronous but
    /// happens only on first access / expansion, so deep trees aren't walked up front.
    public var children: [FileTreeNode]? {
        guard isDirectory else { return nil }
        if !didLoad { loadChildren() }
        return loadedChildren
    }

    /// Whether this directory has already read its children (avoids a stat storm in the UI).
    public var isLoaded: Bool { didLoad }

    private func loadChildren() {
        didLoad = true
        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = includesHidden ? [] : [.skipsHiddenFiles]
        guard let urls = try? fm.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Self.metadataKeys, options: options
        ) else {
            loadedChildren = []
            return
        }
        loadedChildren = urls
            .filter { $0.lastPathComponent != ".DS_Store" }
            .compactMap { try? FileTreeNode(url: $0, parent: self, includesHidden: includesHidden) }
            .sorted(by: FileTreeNode.displayOrder)
    }

    /// Drop the cached children so the next access re-reads from disk.
    public func reload() {
        didLoad = false
        loadedChildren = []
    }

    /// Folders first, then case-insensitive localized name — the Finder ordering.
    public static func displayOrder(_ a: FileTreeNode, _ b: FileTreeNode) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    public static func == (lhs: FileTreeNode, rhs: FileTreeNode) -> Bool { lhs.url == rhs.url }
    public func hash(into hasher: inout Hasher) { hasher.combine(url) }
}
