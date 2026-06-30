import Foundation

/// One archived draft on disk.
public struct DraftRecord: Sendable, Identifiable, Hashable {
    /// Filename stem — stable identity of the draft.
    public let id: String
    /// Human-facing title (the slug, de-hyphenated for display by the UI).
    public let title: String
    /// Location of the `.draft` file.
    public let url: URL
    /// Last modification time (used for recency ranking / sorting).
    public let modified: Date
    /// Short preview of the contents (first ~200 chars, single-spaced).
    public let preview: String
    /// Auto-extracted tags (e.g., `["#python", "#parsing"]`).
    public let tags: [String]

    public init(id: String, title: String, url: URL, modified: Date, preview: String, tags: [String] = []) {
        self.id = id
        self.title = title
        self.url = url
        self.modified = modified
        self.preview = preview
        self.tags = tags
    }
}

/// The draft archive: a flat directory of `.draft` files under
/// `~/.local/CodeDraft/Drafts/`. Pure Foundation, thread-safe, no editor coupling.
///
/// Writes are idempotent per allocated URL: a growing scratch keeps archiving to the
/// *same* file rather than spawning `name-2`, `name-3`, … on every autosave tick.
public final class DraftStore: @unchecked Sendable {

    public static let shared = DraftStore()

    public let directory: URL
    private let lock = NSLock()
    private let fm = FileManager.default

    public static var defaultDirectory: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".local/CodeDraft/Drafts", isDirectory: true)
    }

    public init(directory: URL = DraftStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Write

    /// Allocate a fresh, unique draft URL for a given title slug. Does not write anything.
    /// The caller remembers this URL and reuses it for subsequent saves of the same draft.
    ///
    /// This overload always uses `.draft` as the file extension. Prefer
    /// `allocateURL(title:fileExtension:)` when a language extension is available.
    public func allocateURL(title: String) -> URL {
        allocateURL(title: title, fileExtension: nil)
    }

    /// Allocate a fresh, unique draft URL for a given title slug and optional file extension.
    ///
    /// When `fileExtension` is non-nil and non-empty, that extension is used verbatim
    /// (e.g. `"py"`, `"sh"`). Falls back to `"draft"` when `fileExtension` is nil or empty.
    /// Does not write anything — the caller owns the returned URL for subsequent saves.
    public func allocateURL(title: String, fileExtension: String?) -> URL {
        lock.withLock {
            let base = title.isEmpty ? "untitled" : title
            let ext  = (fileExtension?.isEmpty == false) ? fileExtension! : "draft"
            var candidate = directory.appendingPathComponent("\(base).\(ext)")
            var n = 2
            while fm.fileExists(atPath: candidate.path) {
                candidate = directory.appendingPathComponent("\(base)-\(n).\(ext)")
                n += 1
            }
            return candidate
        }
    }

    /// Write (or overwrite) a draft's contents atomically.
    public func write(_ contents: String, to url: URL) throws {
        try lock.withLock {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Write tags for a draft as a sidecar file (`<stem>.draft.tags`, one tag per line).
    public func saveTags(_ tags: [String], for id: String) throws {
        try lock.withLock {
            guard !tags.isEmpty else {
                // Delete sidecar if no tags.
                let tagURL = directory.appendingPathComponent("\(id).draft.tags")
                try? fm.removeItem(at: tagURL)
                return
            }
            let tagURL = directory.appendingPathComponent("\(id).draft.tags")
            let content = tags.joined(separator: "\n") + "\n"
            try content.write(to: tagURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Read

    /// All archived drafts, newest first.
    ///
    /// Enumerates all regular (non-hidden) files in the archive directory, so that
    /// language-extension files (`.py`, `.sh`, etc.) created by the smart-naming
    /// feature are listed alongside classic `.draft` files.
    ///
    /// Sidecar files (`.draft.tags`) are excluded by filtering out names that
    /// contain `.draft.` as a component — they carry no draft content.
    public func list() -> [DraftRecord] {
        lock.withLock {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
            guard let urls = try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            else { return [] }

            return urls
                .filter { url -> Bool in
                    // Exclude sidecar tag files (e.g. `slug.draft.tags`).
                    let name = url.lastPathComponent
                    return !name.contains(".draft.")
                }
                .compactMap { url -> DraftRecord? in
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    // Skip non-regular files (symlinks, directories).
                    guard values?.isRegularFile == true else { return nil }
                    let stem = url.deletingPathExtension().lastPathComponent
                    let modified = values?.contentModificationDate ?? .distantPast
                    // Read a bounded prefix for the preview — never the whole file.
                    let preview = Self.previewString(of: url)
                    // Read tags from sidecar file if present.
                    let tags = Self.readTags(for: stem, in: directory)
                    return DraftRecord(id: stem, title: stem, url: url,
                                       modified: modified, preview: preview, tags: tags)
                }
                .sorted { $0.modified > $1.modified }
        }
    }

    /// Full contents of a draft by id (filename stem). Resolves the on-disk file
    /// across any extension, since smart-naming may store `.py`/`.sh`/etc.
    public func load(id: String) -> String? {
        lock.withLock {
            guard let url = Self.fileURL(forStem: id, in: directory) else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }
    }

    // MARK: Body-text cache (used by DraftSearchEngine for full-body indexing)

    /// Mtime-keyed body-text cache: avoids re-reading unchanged files across search calls.
    /// Key: URL; value: (mtime at read time, full UTF-8 content).
    private var bodyCache: [URL: (Date, String)] = [:]

    /// Returns the full UTF-8 body of `record`'s file.
    ///
    /// The result is cached keyed on `record.url + record.modified`. If the file's
    /// modification date has not changed since the last read, the cached string is
    /// returned without any disk I/O — matching the legacy mtime-invalidation behaviour.
    ///
    /// Returns `nil` if the file cannot be read (e.g. deleted between list and load).
    public func bodyText(for record: DraftRecord) -> String? {
        lock.withLock {
            if let (cachedDate, cachedText) = bodyCache[record.url],
               cachedDate == record.modified {
                return cachedText
            }
            guard let text = try? String(contentsOf: record.url, encoding: .utf8) else {
                return nil
            }
            bodyCache[record.url] = (record.modified, text)
            return text
        }
    }

    public func delete(id: String) {
        let tagURL = directory.appendingPathComponent("\(id).draft.tags")
        lock.withLock {
            if let url = Self.fileURL(forStem: id, in: directory) {
                try? fm.removeItem(at: url)
            }
            try? fm.removeItem(at: tagURL)
        }
    }

    /// Resolve the content file for a draft stem regardless of its extension
    /// (`<stem>.draft`, `<stem>.py`, …). Excludes `.draft.tags` sidecars.
    private static func fileURL(forStem stem: String, in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return nil }
        return urls.first { url in
            let name = url.lastPathComponent
            return !name.contains(".draft.") && url.deletingPathExtension().lastPathComponent == stem
        }
    }

    // MARK: Helpers

    /// A single-spaced ~200-char preview, read without loading large files whole.
    private static func previewString(of url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(200))
    }

    /// Read tags from a sidecar file (`<stem>.draft.tags`), one per line.
    private static func readTags(for id: String, in directory: URL) -> [String] {
        let tagURL = directory.appendingPathComponent("\(id).draft.tags")
        guard let content = try? String(contentsOf: tagURL, encoding: .utf8) else { return [] }
        return content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
