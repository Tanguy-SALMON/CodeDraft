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

/// Manages a persistent archive of document drafts written to `~/.local/CotEditor/Drafts/`.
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
    private static let fileExtension = "draft"

    /// Extensions recognized when listing/searching — includes the legacy `.txt` so older
    /// drafts remain visible after the switch to `.draft`.
    private static let recognizedExtensions: Set<String> = ["draft", "txt"]


    // MARK: Singleton

    /// The shared instance. All public methods must be called from the main actor.
    static let shared = DraftManager()


    // MARK: Private Properties

    /// Root archive directory: `~/.local/CotEditor/Drafts/`.
    private nonisolated let archiveDirectory: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: ".local/CotEditor/Drafts", directoryHint: .isDirectory)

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

    private init() {}


    // MARK: Public Methods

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


    /// Returns all archived drafts, sorted by modification date descending (newest first).
    ///
    /// Directory listing and file attribute reads are performed off the main thread.
    func allDrafts() async -> [DraftFile] {

        let directory = self.archiveDirectory

        return await Task.detached(priority: .background) { () -> [DraftFile] in
            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: .skipsHiddenFiles
            ) else { return [] }

            let draftFiles = contents.filter { Self.recognizedExtensions.contains($0.pathExtension) }

            var drafts: [DraftFile] = []
            drafts.reserveCapacity(draftFiles.count)

            for fileURL in draftFiles {
                // Migrate legacy `.txt` drafts to `.draft` in place so the whole store is one
                // uniform, plain-text extension — greppable with `--include='*.draft'`.
                var url = fileURL
                if url.pathExtension == "txt" {
                    let renamed = url.deletingPathExtension().appendingPathExtension(Self.fileExtension)
                    if !FileManager.default.fileExists(atPath: renamed.path),
                       (try? FileManager.default.moveItem(at: url, to: renamed)) != nil {
                        url = renamed
                    }
                }

                let resourceValues = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                let modifiedAt = resourceValues?.contentModificationDate ?? Date.distantPast

                let basename = url.deletingPathExtension().lastPathComponent
                let title = Self.titleFromBasename(basename)
                let snippet = Self.snippetFromFile(at: url)

                drafts.append(DraftFile(url: url, title: title, snippet: snippet, modifiedAt: modifiedAt))
            }

            drafts.sort { $0.modifiedAt > $1.modifiedAt }
            return drafts
        }.value
    }


    /// Returns drafts whose title or content matches `query`, ranked with title-matches first.
    ///
    /// - Returns an empty array when `query` is empty.
    /// - Title matches (case-insensitive) form the first group.
    /// - Content matches (file content read lazily for files not already matched by title) form the second group.
    /// - No duplicates appear across both groups.
    ///
    /// - Parameter query: The search string. An empty string always returns `[]`.
    func drafts(matching query: String) async -> [DraftFile] {

        guard !query.isEmpty else { return [] }

        let all = await self.allDrafts()

        return await Task.detached(priority: .background) { () -> [DraftFile] in
            var titleMatches: [DraftFile] = []
            var contentMatches: [DraftFile] = []

            for draft in all {
                if draft.title.localizedCaseInsensitiveContains(query) {
                    titleMatches.append(draft)
                } else {
                    // Read full file content only for files that did not match by title.
                    let fileContent = (try? String(contentsOf: draft.url, encoding: .utf8)) ?? ""
                    if fileContent.localizedCaseInsensitiveContains(query) {
                        contentMatches.append(draft)
                    }
                }
            }

            return titleMatches + contentMatches
        }.value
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


    /// Derives a human-readable title from a draft filename's basename (no extension).
    ///
    /// The expected format is `yyyy-MM-dd_HH-mm-ss_<title>`. The 19-character date prefix
    /// (`yyyy-MM-dd_HH-mm-ss` = 19 chars) plus one underscore separator = 20 characters total
    /// are stripped. If the basename is shorter than expected, it is returned as-is.
    private nonisolated static func titleFromBasename(_ basename: String) -> String {

        // "yyyy-MM-dd_HH-mm-ss" is exactly 19 characters; followed by "_" = 20 characters to drop.
        let prefixLength = 20
        guard basename.count > prefixLength else { return basename }
        return String(basename.dropFirst(prefixLength))
    }


    /// Reads up to the first ~120 characters of a file and collapses whitespace to single spaces.
    private nonisolated static func snippetFromFile(at url: URL) -> String {

        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? fileHandle.close() }

        // Read enough bytes to cover ~120 UTF-8 characters (worst case: 4 bytes each → 480 bytes).
        let data = (try? fileHandle.read(upToCount: 480)) ?? Data()
        guard !data.isEmpty else { return "" }

        // Decode leniently: take as many complete Unicode scalars as fit within `data`.
        let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        // Collapse all whitespace sequences (including newlines) to a single space, then trim.
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        // Truncate to 120 characters (`prefix` returns the whole string when shorter).
        return String(collapsed.prefix(120))
    }
}
