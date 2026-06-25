//
//  FavoritesManager.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by Tanguy Salmon on 2026-06-08.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import OSLog
import Defaults

// MARK: - FavoriteFile

struct FavoriteFile: Codable, Identifiable {

    var id: URL { self.url }
    let url: URL
    var displayName: String { self.url.lastPathComponent }

    /// Whether the favorite is a folder/project (opens in project mode) rather than a single file.
    var isDirectory: Bool {

        (try? self.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? self.url.hasDirectoryPath
    }

    /// SF Symbol used to represent the favorite in menus.
    var symbolName: String { self.isDirectory ? "folder.fill" : "doc.fill" }
}


// MARK: - FavoritesManager

@MainActor @Observable final class FavoritesManager {

    // MARK: Public Properties

    static let shared = FavoritesManager()

    private(set) var favorites: [FavoriteFile] = []

    private static let maximumFavorites = 20


    // MARK: Lifecycle

    private init() {

        self.load()
    }


    // MARK: Public Methods

    /// Adds a URL to favorites. Idempotent — no-op if already present. Capped at 20.
    func add(url: URL) {

        let canonical = url.standardizedFileURL

        guard !self.contains(url: canonical) else { return }

        guard self.favorites.count < Self.maximumFavorites else {
            Logger.app.warning("FavoritesManager: maximum of \(Self.maximumFavorites) favorites reached; ignoring \(canonical.path)")
            return
        }

        self.favorites.append(FavoriteFile(url: canonical))
        self.persist()
    }


    /// Removes a URL from favorites. No-op if not present.
    func remove(url: URL) {

        let canonical = url.standardizedFileURL
        self.favorites.removeAll { $0.url == canonical }
        self.persist()
    }


    /// Returns whether a URL is already in favorites.
    func contains(url: URL) -> Bool {

        let canonical = url.standardizedFileURL
        return self.favorites.contains { $0.url == canonical }
    }


    // MARK: Private Methods

    /// Loads favorites from UserDefaults, resolving each security-scoped bookmark.
    private func load() {

        let bookmarks = UserDefaults.standard[.favoriteFiles]
        var loaded: [FavoriteFile] = []
        var hasStale = false

        for bookmark in bookmarks {
            do {
                var isStale = false
                let url = try self.resolveBookmark(bookmark, isStale: &isStale)
                loaded.append(FavoriteFile(url: url.standardizedFileURL))
                if isStale {
                    hasStale = true
                }
            } catch {
                // Silently skip bookmarks that cannot be resolved (file gone, etc.)
                Logger.app.debug("FavoritesManager: skipping unresolvable bookmark — \(error)")
            }
        }

        self.favorites = loaded

        // Re-persist to refresh stale bookmarks (or prune failed ones).
        if hasStale || loaded.count != bookmarks.count {
            self.persist()
        }
    }


    /// Persists favorites to UserDefaults as an array of security-scoped bookmark Data.
    private func persist() {

        let bookmarks: [Data] = self.favorites.compactMap { favorite in
            do {
                return try self.makeBookmark(for: favorite.url)
            } catch {
                Logger.app.error("FavoritesManager: failed to create bookmark for \(favorite.url.path) — \(error)")
                return nil
            }
        }

        UserDefaults.standard[.favoriteFiles] = bookmarks
    }


    /// Creates a bookmark for the given URL. Tries security-scoped first; falls back to minimal.
    private func makeBookmark(for url: URL) throws -> Data {

        do {
            return try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            // Fall back to a plain bookmark when the security-scope entitlement is unavailable
            // (ad-hoc signed, non-sandboxed builds).
            Logger.app.debug("FavoritesManager: security-scope bookmark unavailable, falling back to minimal — \(error)")
            return try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }


    /// Resolves a bookmark Data to a URL. Tries security-scoped first; falls back to minimal.
    private func resolveBookmark(_ bookmark: Data, isStale: inout Bool) throws -> URL {

        do {
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            // Start and immediately stop security scope — we only need the resolved URL here.
            _ = url.startAccessingSecurityScopedResource()
            url.stopAccessingSecurityScopedResource()

            return url
        } catch {
            // Fall back to resolving without security scope.
            Logger.app.debug("FavoritesManager: security-scope resolve failed, falling back — \(error)")
            return try URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        }
    }
}
