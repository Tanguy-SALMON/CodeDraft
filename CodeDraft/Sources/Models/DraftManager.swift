//
//  DraftManager.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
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


// MARK: -

/// Manages a persistent archive of document drafts written to `~/.local/CodeDraft/Drafts/`.
///
/// Each draft is stored as a plain-UTF-8 `.draft` file named with a timestamp and sanitized title,
/// allowing chronological sorting and lightweight search without any database. Legacy `.txt`
/// drafts are still listed and searched.
@MainActor final class DraftManager {

    // MARK: Public Types

    /// A lightweight value describing a single archived draft file.
    struct DraftFile: Identifiable, Hashable {

        /// Absolute URL of the archive file on disk.
        var url: URL

        /// Human-readable title derived from the filename: the date prefix and `.txt` suffix are stripped.
        var title: String

        /// First ~120 characters of the file's content with whitespace collapsed to single spaces.
        var snippet: String

        /// Last-modification date of the file, used for descending sort order.
        var modifiedAt: Date

        /// `Identifiable` conformance — the URL uniquely identifies each file.
        var id: URL { self.url }
    }


    // MARK: Constants

    /// File extension for newly written drafts (plain UTF-8 text under a friendlier name).
    /// `fileprivate` so the search index actor below can reuse it for legacy migration.
    fileprivate nonisolated static let fileExtension = "draft"

    /// Extensions recognized when listing/searching — includes the legacy `.txt` so older
    /// drafts remain visible after the switch to `.draft`.
    fileprivate nonisolated static let recognizedExtensions: Set<String> = ["draft", "txt"]


    // MARK: Singleton

    /// The shared instance. All public methods must be called from the main actor.
    static let shared = DraftManager()


    // MARK: Private Properties

    /// Root archive directory: `~/.local/CodeDraft/Drafts/`.
    private nonisolated let archiveDirectory: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: ".local/CodeDraft/Drafts", directoryHint: .isDirectory)

    /// Legacy archive directory (pre-rename). Its contents are migrated into
    /// `archiveDirectory` once on first launch so the rename never loses drafts.
    private nonisolated let legacyArchiveDirectory: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: ".local/CotEditor/Drafts", directoryHint: .isDirectory)

    /// The cached file index that performs listing and searching off the main thread.
    private let index = DraftSearchIndex()

    /// `DateFormatter` used to build the `yyyy-MM-dd_HH-mm-ss` filename prefix.
    /// Kept as a property so the formatter is not re-created on every call.
    /// Accessed only from the main actor, so no `nonisolated` annotation is needed.
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter
    }()


    // MARK: Initialization

    private init() {

        self.migrateLegacyStoreIfNeeded()
    }


    /// Moves drafts from the pre-rename `~/.local/CotEditor/Drafts/` into the current
    /// `~/.local/CodeDraft/Drafts/` exactly once, so renaming the store loses nothing.
    private func migrateLegacyStoreIfNeeded() {

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: self.legacyArchiveDirectory.path) else { return }

        try? fileManager.createDirectory(at: self.archiveDirectory, withIntermediateDirectories: true)

        let legacyFiles = (try? fileManager.contentsOfDirectory(
            at: self.legacyArchiveDirectory,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )) ?? []

        for file in legacyFiles {
            let destination = self.archiveDirectory.appending(component: file.lastPathComponent, directoryHint: .notDirectory)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try? fileManager.moveItem(at: file, to: destination)
        }

        // Remove the legacy directory once it is empty.
        if let remaining = try? fileManager.contentsOfDirectory(at: self.legacyArchiveDirectory, includingPropertiesForKeys: nil),
           remaining.isEmpty {
            try? fileManager.removeItem(at: self.legacyArchiveDirectory)
        }
    }


    // MARK: Public Methods

    /// Returns whether `url` is an archived draft — a recognized file sitting directly in the
    /// drafts archive (used to special-case the "already open in another window" alert).
    nonisolated func isDraftURL(_ url: URL) -> Bool {

        Self.recognizedExtensions.contains(url.pathExtension)
            && url.standardizedFileURL.deletingLastPathComponent() == self.archiveDirectory.standardizedFileURL
    }


    /// Writes `content` as a UTF-8 `.txt` file to the archive directory.
    ///
    /// The filename is `<timestamp>_<sanitized-title>.txt` where the timestamp is the current
    /// local time in `yyyy-MM-dd_HH-mm-ss` format. Any existing file with the same name is not
    /// overwritten — this method always creates a new file (timestamp granularity is one second).
    ///
    /// All file I/O is performed on a background thread. Errors are silently ignored.
    ///
    /// - Parameters:
    ///   - content: The full plain-text content to archive.
    ///   - title:   The document display name, used to build a human-readable filename.
    func saveDraft(content: String, title: String) async {

        // Capture values and format the filename on the main thread before going background.
        let timestamp = self.dateFormatter.string(from: Date())
        let sanitized = Self.sanitizedTitle(title)
        let filename = "\(timestamp)_\(sanitized).\(Self.fileExtension)"
        let destination = self.archiveDirectory.appending(component: filename, directoryHint: .notDirectory)
        let directory = self.archiveDirectory

        // Draft archiving is best-effort and must never surface errors to the user,
        // so failures are intentionally ignored with `try?`.
        await Task.detached(priority: .background) {
            guard let data = content.data(using: .utf8) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: destination, options: .atomic)
        }.value
    }


    /// Writes `content` to the draft archive, **reusing one file per draft session**.
    ///
    /// Pass the URL returned by a previous call to overwrite the same file in place (so a
    /// document autosaving every minute keeps a single, up-to-date archive entry instead of
    /// spawning a new file each time). Pass `nil` to mint a fresh `<timestamp>_<title>.txt`.
    ///
    /// - Returns: The archive file URL that was written, or `nil` on failure. Best-effort I/O.
    @discardableResult
    func updateDraft(at existingURL: URL?, content: String, title: String) async -> URL? {

        let directory = self.archiveDirectory
        let destination: URL
        if let existingURL {
            destination = existingURL
        } else {
            let timestamp = self.dateFormatter.string(from: Date())
            let filename = "\(timestamp)_\(Self.sanitizedTitle(title)).\(Self.fileExtension)"
            destination = directory.appending(component: filename, directoryHint: .notDirectory)
        }

        return await Task.detached(priority: .background) { () -> URL? in
            guard let data = content.data(using: .utf8) else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard (try? data.write(to: destination, options: .atomic)) != nil else { return nil }
            return destination
        }.value
    }


    /// Synchronous counterpart of `updateDraft(at:content:title:)` for system-suspend handlers
    /// (sleep / lid close / low battery / power off), where async work might not finish in time.
    ///
    /// Writes on the calling thread and returns the file URL written, or `nil` on failure.
    @discardableResult
    func updateDraftSynchronously(at existingURL: URL?, content: String, title: String) -> URL? {

        let destination: URL
        if let existingURL {
            destination = existingURL
        } else {
            let timestamp = self.dateFormatter.string(from: Date())
            let filename = "\(timestamp)_\(Self.sanitizedTitle(title)).\(Self.fileExtension)"
            destination = self.archiveDirectory.appending(component: filename, directoryHint: .notDirectory)
        }

        guard let data = content.data(using: .utf8) else { return nil }
        try? FileManager.default.createDirectory(at: self.archiveDirectory, withIntermediateDirectories: true)
        guard (try? data.write(to: destination, options: .atomic)) != nil else { return nil }
        return destination
    }


    /// Removes duplicate drafts, moving the redundant files to the Trash (recoverable).
    ///
    /// - **Exact duplicates** (identical trimmed content): keeps the most recently modified.
    /// - **Contained duplicates**: drops a draft whose whole content appears inside a longer one
    ///   ("kept typing the same thing"), keeping the longer.
    ///
    /// - Returns: The number of drafts removed.
    @discardableResult
    func removeDuplicates() async -> Int {

        let directory = self.archiveDirectory
        let recognized = Self.recognizedExtensions

        return await Task.detached(priority: .utility) { () -> Int in
            let fileManager = FileManager.default
            guard let urls = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: .skipsHiddenFiles
            ) else { return 0 }

            struct Entry { let url: URL; let mtime: Date; let content: String }

            let entries: [Entry] = urls
                .filter { recognized.contains($0.pathExtension) }
                .map { url in
                    let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let content = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return Entry(url: url, mtime: mtime, content: content)
                }
                .filter { !$0.content.isEmpty }

            var toRemove: Set<URL> = []

            // 1) Exact-content duplicates — keep the newest of each group.
            var newestByContent: [String: Entry] = [:]
            for entry in entries {
                if let kept = newestByContent[entry.content] {
                    let drop = entry.mtime >= kept.mtime ? kept : entry
                    if entry.mtime >= kept.mtime { newestByContent[entry.content] = entry }
                    toRemove.insert(drop.url)
                } else {
                    newestByContent[entry.content] = entry
                }
            }

            // 2) Contained duplicates — drop a survivor fully contained in a longer survivor.
            let survivors = entries.filter { !toRemove.contains($0.url) }
            for candidate in survivors where !toRemove.contains(candidate.url) {
                let isContained = survivors.contains { other in
                    other.url != candidate.url
                        && !toRemove.contains(other.url)
                        && other.content.count > candidate.content.count
                        && other.content.contains(candidate.content)
                }
                if isContained { toRemove.insert(candidate.url) }
            }

            var removed = 0
            for url in toRemove where (try? fileManager.trashItem(at: url, resultingItemURL: nil)) != nil {
                removed += 1
            }
            return removed
        }.value
    }


    /// Returns all archived drafts, sorted by modification date descending (newest first).
    ///
    /// Directory listing and file reads are performed on the search index actor, off the
    /// main thread. Per-file metadata (title, snippet) is cached and reused while a file's
    /// modification date is unchanged, so repeated calls stay cheap for large archives.
    func allDrafts() async -> [DraftFile] {

        await self.index.allDrafts(in: self.archiveDirectory)
    }


    /// Returns drafts whose title or content matches `query`, ranked with title-matches first.
    ///
    /// - Returns an empty array when `query` is empty, or when the surrounding task is
    ///   cancelled mid-search (debouncing callers should discard cancelled results anyway).
    /// - Title matches (case-insensitive) form the first group.
    /// - Content matches form the second group; their snippet is rewritten to show the text
    ///   around the first occurrence so the query is visible in result rows.
    /// - No duplicates appear across both groups. File contents are cached on the search
    ///   index actor and re-read only when a file's modification date changes.
    ///
    /// - Parameter query: The search string. An empty string always returns `[]`.
    func drafts(matching query: String) async -> [DraftFile] {

        guard !query.isEmpty else { return [] }

        return await self.index.drafts(matching: query, in: self.archiveDirectory)
    }


    // MARK: Private Helpers

    /// Sanitizes a document title for safe use in a filename.
    ///
    /// - Replaces `/` and `:` with `-`.
    /// - Trims leading/trailing whitespace.
    /// - Lowercases the result.
    /// - Falls back to `"untitled"` if the result is empty.
    private static func sanitizedTitle(_ title: String) -> String {

        let result = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()

        return result.isEmpty ? "untitled" : result
    }
}


// MARK: - Search Index

/// An actor that lists, caches, and searches the draft archive off the main thread.
///
/// The directory is re-listed on every call — cheap even for thousands of files — but all
/// per-file work (title parsing, snippet building, and full-content reads for searching)
/// is cached and reused as long as the file's modification date is unchanged. Entries of
/// deleted files are evicted on the next listing.
private actor DraftSearchIndex {

    // MARK: Private Structs

    /// A cached per-file record, valid while `draft.modifiedAt` matches the file on disk.
    private struct Entry {

        var draft: DraftManager.DraftFile

        /// Full file content, loaded lazily on the first content search.
        var content: String?
    }


    // MARK: Private Properties

    private var entries: [URL: Entry] = [:]


    // MARK: Methods

    /// Returns all drafts in `directory`, sorted by modification date descending.
    func allDrafts(in directory: URL) -> [DraftManager.DraftFile] {

        self.refresh(in: directory)
    }


    /// Returns drafts matching `query`: title matches first, then content matches whose
    /// snippet is rewritten to show the context around the first occurrence.
    ///
    /// Returns `[]` early when the surrounding task is cancelled.
    func drafts(matching query: String, in directory: URL) -> [DraftManager.DraftFile] {

        var titleMatches: [DraftManager.DraftFile] = []
        var contentMatches: [DraftManager.DraftFile] = []

        for draft in self.refresh(in: directory) {
            // Bail out promptly when the caller has already moved on to a newer query.
            guard !Task.isCancelled else { return [] }

            if draft.title.localizedCaseInsensitiveContains(query) {
                titleMatches.append(draft)
            } else {
                // Read content (cached) only for files that did not match by title.
                let content = self.content(for: draft)
                if let range = content.range(of: query, options: .caseInsensitive, locale: .current) {
                    var match = draft
                    match.snippet = Self.snippet(of: content, around: range)
                    contentMatches.append(match)
                }
            }
        }

        return titleMatches + contentMatches
    }


    // MARK: Private Methods

    /// Re-lists the archive directory, migrating legacy `.txt` files and reusing cached
    /// per-file records whose modification date is unchanged.
    private func refresh(in directory: URL) -> [DraftManager.DraftFile] {

        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else {
            self.entries.removeAll()
            return []
        }

        var drafts: [DraftManager.DraftFile] = []
        var refreshed: [URL: Entry] = [:]
        drafts.reserveCapacity(contents.count)

        for fileURL in contents where DraftManager.recognizedExtensions.contains(fileURL.pathExtension) {
            // Migrate legacy `.txt` drafts to `.draft` in place so the whole store is one
            // uniform, plain-text extension — greppable with `--include='*.draft'`.
            var url = fileURL
            if url.pathExtension == "txt" {
                let renamed = url.deletingPathExtension().appendingPathExtension(DraftManager.fileExtension)
                if !FileManager.default.fileExists(atPath: renamed.path),
                   (try? FileManager.default.moveItem(at: url, to: renamed)) != nil {
                    url = renamed
                }
            }

            let resourceValues = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modifiedAt = resourceValues?.contentModificationDate ?? Date.distantPast

            let entry: Entry
            if let cached = self.entries[url], cached.draft.modifiedAt == modifiedAt {
                entry = cached
            } else {
                let basename = url.deletingPathExtension().lastPathComponent
                let draft = DraftManager.DraftFile(url: url,
                                                   title: Self.titleFromBasename(basename),
                                                   snippet: Self.snippetFromFile(at: url),
                                                   modifiedAt: modifiedAt)
                entry = Entry(draft: draft)
            }

            refreshed[url] = entry
            drafts.append(entry.draft)
        }

        self.entries = refreshed  // entries of deleted files are dropped here

        drafts.sort { $0.modifiedAt > $1.modifiedAt }
        return drafts
    }


    /// Returns the full content of `draft`, reading from disk only when not yet cached
    /// or when the file changed since the cached read.
    private func content(for draft: DraftManager.DraftFile) -> String {

        if let entry = self.entries[draft.url],
           entry.draft.modifiedAt == draft.modifiedAt,
           let content = entry.content {
            return content
        }

        let content = (try? String(contentsOf: draft.url, encoding: .utf8)) ?? ""
        self.entries[draft.url]?.content = content
        return content
    }


    // MARK: Private Helpers

    /// Derives a human-readable title from a draft filename's basename (no extension).
    ///
    /// The expected format is `yyyy-MM-dd_HH-mm-ss_<title>`. The 19-character date prefix
    /// (`yyyy-MM-dd_HH-mm-ss` = 19 chars) plus one underscore separator = 20 characters total
    /// are stripped. If the basename is shorter than expected, it is returned as-is.
    private static func titleFromBasename(_ basename: String) -> String {

        // "yyyy-MM-dd_HH-mm-ss" is exactly 19 characters; followed by "_" = 20 characters to drop.
        let prefixLength = 20
        guard basename.count > prefixLength else { return basename }
        return String(basename.dropFirst(prefixLength))
    }


    /// Reads up to the first ~120 characters of a file and collapses whitespace to single spaces.
    private static func snippetFromFile(at url: URL) -> String {

        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? fileHandle.close() }

        // Read enough bytes to cover ~120 UTF-8 characters (worst case: 4 bytes each → 480 bytes).
        let data = (try? fileHandle.read(upToCount: 480)) ?? Data()
        guard !data.isEmpty else { return "" }

        // Decode leniently: take as many complete Unicode scalars as fit within `data`.
        let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        // Truncate to 120 characters (`prefix` returns the whole string when shorter).
        return String(Self.collapsingWhitespace(raw).prefix(120))
    }


    /// Builds a display snippet around a content match: a little leading context, then the
    /// match and what follows, whitespace collapsed and capped at 120 characters.
    private static func snippet(of content: String, around range: Range<String.Index>) -> String {

        // Step back up to 24 characters so the match doesn't sit at the very edge of the row.
        let start = content.index(range.lowerBound, offsetBy: -24, limitedBy: content.startIndex)
            ?? content.startIndex
        let excerpt = String(content[start...].prefix(200))
        let ellipsis = start > content.startIndex ? "…" : ""

        return ellipsis + String(Self.collapsingWhitespace(excerpt).prefix(120))
    }


    /// Collapses all whitespace sequences (including newlines) to single spaces and trims.
    private static func collapsingWhitespace(_ string: String) -> String {

        string
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
