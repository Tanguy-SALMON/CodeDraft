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

        /// First ~120 characters of the file's content with whitespace collapsed to single spaces,
        /// or re-centered around `matchedTerm` when a fuzzy signal located the evidence.
        var snippet: String

        /// Last-modification date of the file, used for descending sort order.
        var modifiedAt: Date

        /// The draft-side token that earned the ensemble score for this result — e.g. `build`
        /// when the query was `built` (stem match).  `nil` for exact/phrase matches and recents.
        ///
        /// Transient: not persisted; set by `DraftSearchIndex.drafts(matching:)` each call.
        var matchedTerm: String? = nil

        /// `true` when the highest-scoring signal for this result was non-exact (stem, prefix,
        /// or trigram) — drives the `≈` fuzzy glyph in `DraftResultRow`.
        ///
        /// Transient: not persisted; set by `DraftSearchIndex.drafts(matching:)` each call.
        var isFuzzyMatch: Bool = false

        /// `Identifiable` conformance — the URL uniquely identifies each file.
        var id: URL { self.url }
    }


    // MARK: Constants

    /// Fallback extension for a draft whose language is unknown (plain UTF-8 text). A draft whose
    /// language was detected carries its real extension instead (`.py`, `.sh`, …); see PRP 29.
    /// `fileprivate` so the search index actor below can reuse it for legacy `.txt` migration.
    fileprivate nonisolated static let fileExtension = "draft"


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

        // Directory-based: any file living directly in the archive is a draft, whatever its
        // extension — drafts now carry their language's extension (`.py`, `.sh`, …), not only `.draft`.
        url.standardizedFileURL.deletingLastPathComponent() == self.archiveDirectory.standardizedFileURL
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
    func updateDraft(at existingURL: URL?, content: String, title: String, fileExtension: String = DraftManager.fileExtension) async -> URL? {

        let directory = self.archiveDirectory
        let timestamp = self.dateFormatter.string(from: Date())
        let filename = "\(timestamp)_\(Self.sanitizedTitle(title)).\(Self.sanitizedExtension(fileExtension))"

        return await Task.detached(priority: .background) { () -> URL? in
            guard let data = content.data(using: .utf8) else { return nil }
            let destination: URL
            if let existingURL {
                destination = existingURL
            } else if let match = Self.existingDraftURL(matching: data, in: directory) {
                return match   // identical content already archived — bind to it, don't duplicate
            } else {
                destination = directory.appending(component: filename, directoryHint: .notDirectory)
            }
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
    func updateDraftSynchronously(at existingURL: URL?, content: String, title: String, fileExtension: String = DraftManager.fileExtension) -> URL? {

        guard let data = content.data(using: .utf8) else { return nil }

        let destination: URL
        if let existingURL {
            destination = existingURL
        } else if let match = Self.existingDraftURL(matching: data, in: self.archiveDirectory) {
            return match   // identical content already archived — bind to it, don't duplicate
        } else {
            let timestamp = self.dateFormatter.string(from: Date())
            let filename = "\(timestamp)_\(Self.sanitizedTitle(title)).\(Self.sanitizedExtension(fileExtension))"
            destination = self.archiveDirectory.appending(component: filename, directoryHint: .notDirectory)
        }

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

        return await Task.detached(priority: .utility) { () -> Int in
            let fileManager = FileManager.default
            guard let urls = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: .skipsHiddenFiles
            ) else { return 0 }

            struct Entry { let url: URL; let mtime: Date; let content: String }

            let entries: [Entry] = urls
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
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

    /// The URL of an existing archived draft whose bytes exactly match `data`, or `nil`.
    /// Lets a re-captured snippet bind to its existing draft instead of minting a duplicate
    /// (PRP 29 follow-up). Uses a cheap file-size pre-filter, then a full byte compare.
    /// `nonisolated` so it can run inside the background write task.
    nonisolated private static func existingDraftURL(matching data: Data, in directory: URL) -> URL? {

        guard !data.isEmpty else { return nil }
        let fileManager = FileManager.default
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        else { return nil }

        for url in urls {
            let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let size, size != data.count { continue }   // cheap reject on length mismatch
            if (try? Data(contentsOf: url)) == data { return url }
        }
        return nil
    }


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


    /// Normalizes a file extension for a draft filename: lowercased, alphanumerics only, sane
    /// length. Falls back to the uniform `.draft` extension when nothing usable remains (PRP 29).
    private static func sanitizedExtension(_ ext: String) -> String {

        let cleaned = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        return (cleaned.isEmpty || cleaned.count > 12) ? Self.fileExtension : cleaned
    }
}


// MARK: - Search Index

/// An actor that lists, caches, and searches the draft archive off the main thread.
///
/// The directory is re-listed on every call — cheap even for thousands of files — but all
/// per-file work (title parsing, snippet building, full-content reads, and ensemble token
/// indexes) is cached and reused as long as the file's modification date is unchanged.
/// Entries of deleted files are evicted on the next listing.
///
/// ## Ensemble Ranking (v1)
///
/// `drafts(matching:in:)` replaces the former two-bucket exact search with a weighted
/// ensemble of four complementary signals.  Named constants (see below) let you tune a
/// single number at a time; S1–S7 of PRP 26 are the fixed acceptance bar.
private actor DraftSearchIndex {

    // MARK: - Scoring Constants

    /// Weight applied when a query token equals a draft token exactly.
    private static let exactWeight: Double   = 1.0

    /// Weight applied when a query token (≥ `prefixMinLength` chars) is a prefix of a draft token.
    private static let prefixWeight: Double  = 0.9

    /// Weight applied when the lemma of a query token matches the lemma of a draft token.
    private static let stemWeight: Double    = 0.8

    /// Weight applied when a draft token is a single-typo (Damerau distance ≤ 1) neighbor of
    /// the query token. Sits just below `stemWeight`: a one-character typo is a strong signal,
    /// stronger than a partial trigram overlap, so typos surface even when trigram overlap is
    /// low (a transposition shares few trigrams — see `DraftTokenizer.isTypoNeighbor`).
    private static let typoWeight: Double    = 0.75

    /// Maximum weight applied by the trigram tier (scaled by the overlap coefficient).
    private static let trigramWeight: Double = 0.7

    /// Trigram overlap coefficient below which the trigram signal is discarded (kills noise
    /// like `translation` / `transaction` at ≈ 0.56 while keeping `translate` at ≈ 0.86).
    private static let trigramGate: Double   = 0.5

    /// Drafts scoring below this floor are excluded from results so a garbage query never
    /// returns the whole archive faintly ranked.
    private static let scoreFloor: Double    = 0.45

    /// Multiplicative boost applied to the per-draft score when the best matching evidence
    /// is found in the draft's title rather than its body.
    private static let titleBoost: Double    = 1.15

    /// Additive bonus applied when the raw (normalized) query appears as a literal substring
    /// of the title or content.  This preserves today's exact-match semantics as the strict
    /// top of the ranking — exact/phrase hits always outrank purely fuzzy ones.
    private static let phraseBonus: Double   = 0.2

    /// Minimum query-token character length for the prefix-match signal to apply.
    private static let prefixMinLength: Int  = 3


    // MARK: - Private Structs

    /// Per-token trigram data precomputed at index time.
    private struct TokenIndex {

        /// Full normalized token set (whole identifiers + subword parts).
        var tokens: Set<String>

        /// Lemma set: one stem per normalized token (identity fallback when no lemma).
        var stems: Set<String>

        /// Per-token trigram sets — keyed on the normalized token.
        var trigramMap: [String: Set<String>]

        /// Union of all token trigram sets — used as a fast prefilter at query time.
        var trigramSuperset: Set<String>
    }


    /// A cached per-file record, valid while `draft.modifiedAt` matches the file on disk.
    private struct Entry {

        var draft: DraftManager.DraftFile

        /// Full file content, loaded lazily on the first content search.
        var content: String?

        /// Ensemble token index for the title (built eagerly when the entry is refreshed).
        var titleIndex: TokenIndex

        /// Ensemble token index for the body (built lazily alongside `content`).
        var bodyIndex: TokenIndex?
    }


    // MARK: - Private Properties

    private var entries: [URL: Entry] = [:]


    // MARK: - Methods

    /// Returns all drafts in `directory`, sorted by modification date descending.
    func allDrafts(in directory: URL) -> [DraftManager.DraftFile] {

        self.refresh(in: directory)
    }


    /// Returns drafts matching `query` using the ensemble ranking model, sorted by
    /// (score descending, `modifiedAt` descending).
    ///
    /// Exact/phrase matches always outrank fuzzy hits (phrase bonus).  Drafts scoring
    /// below `scoreFloor` are excluded.  Returns `[]` early when the surrounding task
    /// is cancelled.
    ///
    /// Each returned `DraftFile` has `matchedTerm` and `isFuzzyMatch` set so the UI can
    /// highlight the correct token and display the `≈` fuzzy glyph where appropriate.
    func drafts(matching query: String, in directory: URL) -> [DraftManager.DraftFile] {

        let allDrafts = self.refresh(in: directory)

        // 1. Tokenize the query with the SAME pipeline used at index time.
        let queryTokens = DraftTokenizer.tokens(in: query)
        guard !queryTokens.isEmpty else { return [] }

        let normalizedQuery = DraftTokenizer.normalize(query)

        // Build per-query-token data once.
        let queryTokenData: [(token: String, stem: String, trigrams: Set<String>)] = queryTokens.map { qt in
            (token: qt,
             stem: DraftTokenizer.stem(qt),
             trigrams: DraftTokenizer.trigrams(of: qt))
        }
        let queryTrigramSuperset: Set<String> = queryTokenData.reduce(into: Set()) { $0.formUnion($1.trigrams) }

        // Accumulate scored results.
        var scored: [(draft: DraftManager.DraftFile, score: Double)] = []
        scored.reserveCapacity(allDrafts.count)

        for draft in allDrafts {
            // Bail out promptly when the caller has moved on to a newer query.
            guard !Task.isCancelled else { return [] }

            guard let entry = self.entries[draft.url] else { continue }

            // 2. Trigram prefilter: skip drafts whose superset shares nothing with the query.
            let bodyIndex = self.bodyIndex(for: draft)
            let combinedSuperset = entry.titleIndex.trigramSuperset.union(bodyIndex.trigramSuperset)
            guard !combinedSuperset.isDisjoint(with: queryTrigramSuperset) else { continue }

            // 3. Score each query token against this draft's token indexes.
            var tokenScores: [Double] = []
            var bestScore: Double = 0
            var bestToken: String? = nil
            var bestIsExact = true

            for qd in queryTokenData {
                let (score, draftToken, isExact) = Self.scoreQueryToken(
                    qd,
                    againstTitle: entry.titleIndex,
                    body: bodyIndex
                )
                tokenScores.append(score)
                if score > bestScore {
                    bestScore = score
                    bestToken = draftToken
                    bestIsExact = isExact
                }
            }

            // 4. Per-draft score = mean of per-query-token scores.
            let meanScore = tokenScores.isEmpty ? 0 : tokenScores.reduce(0, +) / Double(tokenScores.count)
            guard meanScore > 0 else { continue }

            // Title boost: multiply when the best evidence sits in the title.
            let isInTitle: Bool
            if let best = bestToken {
                isInTitle = entry.titleIndex.tokens.contains(best)
                    || entry.titleIndex.stems.contains(DraftTokenizer.stem(best))
            } else {
                isInTitle = false
            }

            var finalScore = isInTitle ? meanScore * Self.titleBoost : meanScore

            // Phrase bonus: exact literal substring of title or content preserves today's semantics.
            let content = self.content(for: draft)
            let phraseInTitle = DraftTokenizer.normalize(draft.title).contains(normalizedQuery)
            let phraseInBody  = DraftTokenizer.normalize(content).contains(normalizedQuery)
            let isPhrase = phraseInTitle || phraseInBody
            if isPhrase {
                finalScore += Self.phraseBonus
            }

            // 5. Apply score floor.
            guard finalScore >= Self.scoreFloor else { continue }

            // Build the result draft with transient match metadata.
            var result = draft

            if isPhrase || bestIsExact {
                // Exact or phrase path — highlight the raw query; no fuzzy glyph.
                result.isFuzzyMatch = false
                result.matchedTerm = nil
                // Re-center snippet around the literal query occurrence.
                if phraseInBody, !phraseInTitle,
                   let range = content.range(of: normalizedQuery, options: [.caseInsensitive, .diacriticInsensitive]) {
                    result.snippet = Self.snippet(of: content, around: range)
                } else if let range = content.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
                    result.snippet = Self.snippet(of: content, around: range)
                }
            } else {
                // Fuzzy path (stem / prefix / trigram) — show the matched draft token.
                result.isFuzzyMatch = true
                result.matchedTerm = bestToken

                // Re-center snippet around the first occurrence of matchedTerm in the body.
                if let term = bestToken,
                   let range = content.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                    result.snippet = Self.snippet(of: content, around: range)
                }
            }

            scored.append((draft: result, score: finalScore))
        }

        // 6. Sort by (score desc, modifiedAt desc) and return.
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.draft.modifiedAt > $1.draft.modifiedAt
        }

        return scored.map(\.draft)
    }


    // MARK: - Private Methods — Scoring

    /// Returns the per-query-token score, the winning draft-side token, and whether the
    /// winning signal was exact (true) or fuzzy (false).
    ///
    /// The score is the maximum over all applicable signals so each token is described once,
    /// not double-counted.
    private static func scoreQueryToken(
        _ qd: (token: String, stem: String, trigrams: Set<String>),
        againstTitle titleIdx: TokenIndex,
        body bodyIdx: TokenIndex
    ) -> (score: Double, draftToken: String?, isExact: Bool) {

        var bestScore: Double = 0
        var bestToken: String? = nil
        var bestIsExact = false

        // Helper: update the running best if the candidate scores higher.
        func consider(score: Double, token: String, isExact: Bool) {
            if score > bestScore {
                bestScore = score
                bestToken = token
                bestIsExact = isExact
            }
        }

        // Check both indexes; title tokens are also visible in body for now.
        for idx in [titleIdx, bodyIdx] {

            // Exact match.
            if idx.tokens.contains(qd.token) {
                consider(score: exactWeight, token: qd.token, isExact: true)
                continue  // Exact is the ceiling — no need to check lower signals for this token.
            }

            // Prefix match (query token ≥ prefixMinLength is a prefix of some draft token).
            if qd.token.count >= prefixMinLength {
                for draftToken in idx.tokens where draftToken.hasPrefix(qd.token) {
                    consider(score: prefixWeight, token: draftToken, isExact: false)
                }
            }

            // Stem match (lemma of query equals lemma of a draft token).
            if idx.stems.contains(qd.stem) {
                // Find a representative draft token that shares the stem.
                let draftToken = idx.tokens.first { DraftTokenizer.stem($0) == qd.stem } ?? qd.stem
                consider(score: stemWeight, token: draftToken, isExact: false)
            }

            // Trigram + typo matches. The trigram tier catches derivation and fuzzy suffixes;
            // the typo tier (Damerau distance ≤ 1) catches transposition/substitution typos
            // that share too few trigrams to clear the gate (e.g. `transalte` → `translate`).
            for (draftToken, draftGrams) in idx.trigramMap {
                let ov = DraftTokenizer.overlap(qd.trigrams, draftGrams)
                if ov >= trigramGate {
                    consider(score: trigramWeight * ov, token: draftToken, isExact: false)
                }
                // Only worth a (bounded) edit-distance check on plausibly-similar candidates.
                if ov >= 0.3, DraftTokenizer.isTypoNeighbor(qd.token, draftToken) {
                    consider(score: typoWeight, token: draftToken, isExact: false)
                }
            }
        }

        return (bestScore, bestToken, bestIsExact)
    }


    // MARK: - Private Methods — Cache

    /// Re-lists the archive directory, migrating legacy `.txt` files and reusing cached
    /// per-file records whose modification date is unchanged.
    private func refresh(in directory: URL) -> [DraftManager.DraftFile] {

        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: .skipsHiddenFiles
        ) else {
            self.entries.removeAll()
            return []
        }

        var drafts: [DraftManager.DraftFile] = []
        var refreshed: [URL: Entry] = [:]
        drafts.reserveCapacity(contents.count)

        for fileURL in contents {
            // Index every regular file in the archive, whatever its extension — drafts now carry
            // their language's extension. Skip stray subdirectories (`.skipsHiddenFiles` already
            // excludes the `.index` sidecar).
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }

            // Migrate legacy `.txt` drafts to `.draft` in place (plain text, unknown language).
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
                let title = Self.titleFromBasename(basename)
                let draft = DraftManager.DraftFile(url: url,
                                                   title: title,
                                                   snippet: Self.snippetFromFile(at: url),
                                                   modifiedAt: modifiedAt)
                // Build the title token index eagerly — it's cheap.
                let titleIdx = Self.buildTokenIndex(for: title)
                entry = Entry(draft: draft, titleIndex: titleIdx)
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


    /// Returns the body `TokenIndex` for `draft`, building and caching it on first access.
    ///
    /// The body index is lazily built alongside the `content` load so both heavy reads
    /// happen in one pass.  Invalidation is mtime-guarded, exactly like `content`.
    @discardableResult
    private func bodyIndex(for draft: DraftManager.DraftFile) -> TokenIndex {

        if let entry = self.entries[draft.url],
           entry.draft.modifiedAt == draft.modifiedAt,
           let idx = entry.bodyIndex {
            return idx
        }

        let text = self.content(for: draft)
        let idx = Self.buildTokenIndex(for: text)
        self.entries[draft.url]?.bodyIndex = idx
        return idx
    }


    // MARK: - Private Helpers — Index Building

    /// Builds a `TokenIndex` from a raw string using `DraftTokenizer`.
    private static func buildTokenIndex(for text: String) -> TokenIndex {

        let tokenList = DraftTokenizer.tokens(in: text)
        let tokenSet = Set(tokenList)
        let stemSet = Set(tokenList.map { DraftTokenizer.stem($0) })

        var trigramMap: [String: Set<String>] = [:]
        trigramMap.reserveCapacity(tokenSet.count)
        for token in tokenSet {
            trigramMap[token] = DraftTokenizer.trigrams(of: token)
        }

        let superset = trigramMap.values.reduce(into: Set<String>()) { $0.formUnion($1) }

        return TokenIndex(tokens: tokenSet,
                          stems: stemSet,
                          trigramMap: trigramMap,
                          trigramSuperset: superset)
    }


    // MARK: - Private Helpers — Display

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
