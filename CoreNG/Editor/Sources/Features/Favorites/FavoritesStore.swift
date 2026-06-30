import Foundation
import OSLog

// MARK: - FavoriteEntry

/// A single pinned file or folder, identified by its standardized URL.
public struct FavoriteEntry: Sendable, Identifiable, Equatable {

    public let url: URL

    /// Stable identity — the absolute path string.
    public var id: String { url.path }

    /// Display name: last path component.
    public var displayName: String { url.lastPathComponent }

    /// `true` when the pinned item is a directory.
    public var isDirectory: Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
    }

    /// SF Symbol that best represents the item type.
    public var symbolName: String { isDirectory ? "folder.fill" : "doc.fill" }

    public init(url: URL) {
        self.url = url
    }
}

// MARK: - FavoritesStore

/// Thread-safe, persisted list of pinned file/folder URLs.
///
/// Persistence strategy (two-key, most-durable wins):
/// - Primary: security-scoped bookmark Data array under `"favorites.pinnedURLs"`.
///   Preferred when the app has sandbox entitlements; survives file renames/moves.
/// - Fallback: plain path strings under `"favorites.pinnedPaths"`.
///   Always written; resolves correctly in non-sandboxed / test builds.
///
/// Design constraints:
/// - Pure Foundation — no AppKit/SwiftUI imports.
/// - `NSLock` guards all mutable state; safe to call from any queue.
/// - Maximum 20 pinned items (matches original FavoritesManager cap).
/// - Deduplicated by standardized URL.
/// - Accepts an injected `UserDefaults` for isolated unit testing.
public final class FavoritesStore: @unchecked Sendable {

    public static let shared = FavoritesStore()

    // MARK: - Constants

    static let maximumFavorites = 20
    private static let bookmarksKey = "favorites.pinnedURLs"
    private static let pathsKey = "favorites.pinnedPaths"
    private static let logger = Logger(subsystem: "com.codedraft", category: "FavoritesStore")

    // MARK: - State

    private let lock = NSLock()
    private let defaults: UserDefaults
    /// Stable-ordered list of pinned entries.
    private var _entries: [FavoriteEntry] = []
    private var continuations: [UUID: AsyncStream<[FavoriteEntry]>.Continuation] = [:]

    // MARK: - Init

    /// Production init — uses `UserDefaults.standard`.
    public convenience init() {
        self.init(defaults: .standard)
    }

    /// Designated init — inject an isolated `UserDefaults` suite for testing.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        _entries = Self.load(from: defaults)
    }

    // MARK: - Public Read API

    /// Current ordered list — snapshot, safe to iterate off-lock.
    public func all() -> [FavoriteEntry] {
        lock.withLock { _entries }
    }

    /// `true` when `url` (standardized) is already pinned.
    public func contains(url: URL) -> Bool {
        let canonical = url.standardizedFileURL
        return lock.withLock { _entries.contains { $0.url == canonical } }
    }

    // MARK: - Public Write API

    /// Pins `url`. Idempotent — no-op when already present. Capped at 20.
    public func add(url: URL) {
        let canonical = url.standardizedFileURL
        lock.withLock {
            guard !_entries.contains(where: { $0.url == canonical }) else { return }
            guard _entries.count < Self.maximumFavorites else {
                Self.logger.warning("FavoritesStore: cap reached (\(Self.maximumFavorites)); ignoring \(canonical.path)")
                return
            }
            _entries.append(FavoriteEntry(url: canonical))
            persist(entries: _entries, to: defaults)
            _fireLocked()
        }
    }

    /// Unpins `url`. No-op when not present.
    public func remove(url: URL) {
        let canonical = url.standardizedFileURL
        lock.withLock {
            let before = _entries.count
            _entries.removeAll { $0.url == canonical }
            if _entries.count != before {
                persist(entries: _entries, to: defaults)
                _fireLocked()
            }
        }
    }

    /// Adds `url` if absent, removes it if present.
    public func toggle(url: URL) {
        let canonical = url.standardizedFileURL
        if contains(url: canonical) {
            remove(url: canonical)
        } else {
            add(url: canonical)
        }
    }

    // MARK: - Change Stream

    /// Async stream that emits the full updated list on every mutation.
    /// Immediately yields the current state on subscription.
    public var changes: AsyncStream<[FavoriteEntry]> {
        AsyncStream { cont in
            let key = UUID()
            lock.withLock {
                continuations[key] = cont
                cont.yield(_entries)
            }
            cont.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations.removeValue(forKey: key) }
            }
        }
    }

    // MARK: - Private

    private func _fireLocked() {
        let snapshot = _entries
        for cont in continuations.values { cont.yield(snapshot) }
    }

    // MARK: - Persistence

    private func persist(entries: [FavoriteEntry], to ud: UserDefaults) {
        // Always persist plain paths — universally resolvable.
        ud.set(entries.map(\.url.path), forKey: Self.pathsKey)

        // Also try security-scoped bookmarks for sandboxed apps.
        let bookmarks: [Data] = entries.compactMap { entry in
            do {
                return try Self.makeBookmark(for: entry.url)
            } catch {
                Self.logger.error("FavoritesStore: bookmark error for \(entry.url.path): \(error)")
                return nil
            }
        }
        if !bookmarks.isEmpty {
            ud.set(bookmarks, forKey: Self.bookmarksKey)
        }
    }

    // MARK: - Load

    private static func load(from ud: UserDefaults) -> [FavoriteEntry] {
        // Try bookmark-based load first (preserves identity across renames).
        if let bookmarks = ud.array(forKey: bookmarksKey) as? [Data], !bookmarks.isEmpty {
            var loaded: [FavoriteEntry] = []
            var hasStale = false
            for data in bookmarks {
                do {
                    var stale = false
                    let url = try resolveBookmark(data, isStale: &stale)
                    loaded.append(FavoriteEntry(url: url.standardizedFileURL))
                    if stale { hasStale = true }
                } catch {
                    logger.debug("FavoritesStore: skipping unresolvable bookmark: \(error)")
                }
            }
            if !loaded.isEmpty {
                // Re-sync the path key so fallback stays current.
                ud.set(loaded.map(\.url.path), forKey: pathsKey)
                if hasStale || loaded.count != bookmarks.count {
                    let fresh = loaded.compactMap { try? makeBookmark(for: $0.url) }
                    if !fresh.isEmpty { ud.set(fresh, forKey: bookmarksKey) }
                }
                return loaded
            }
        }

        // Fallback: plain paths (works in tests and non-sandboxed builds).
        guard let paths = ud.stringArray(forKey: pathsKey) else { return [] }
        return paths
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
            .map { FavoriteEntry(url: $0) }
    }

    // MARK: - Bookmark Helpers

    private static func makeBookmark(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        } catch {
            logger.debug("FavoritesStore: security-scope bookmark unavailable, using minimal: \(error)")
            return try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        }
    }

    private static func resolveBookmark(_ data: Data, isStale: inout Bool) throws -> URL {
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale)
            _ = url.startAccessingSecurityScopedResource()
            url.stopAccessingSecurityScopedResource()
            return url
        } catch {
            logger.debug("FavoritesStore: security-scope resolve failed, falling back: \(error)")
            return try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale)
        }
    }
}
