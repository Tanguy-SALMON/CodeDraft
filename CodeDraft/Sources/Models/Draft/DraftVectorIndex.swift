//
//  DraftVectorIndex.swift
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

/// Persistent store of per-draft embedding vectors backing the semantic search tier.
///
/// Embeddings are far too costly to recompute every session, so — unlike PRP 26's in-memory
/// token index — this tier earns an on-disk **sidecar**. It lives in a hidden directory inside
/// the archive (`…/Drafts/.index/vectors.json`): `DraftSearchIndex.refresh(in:)` lists with
/// `.skipsHiddenFiles`, so the sidecar never pollutes the draft listing and the `.draft` files
/// stay untouched and grep-friendly.
///
/// Vectors are stored **L2-normalized**, so cosine similarity is a plain dot product. Brute-force
/// scan over a personal archive is sub-millisecond; `sqlite-vec` is the noted upgrade path, not a
/// requirement here.
actor DraftVectorIndex {

    // MARK: - Record

    /// A stored embedding plus the modification date it was computed from (for staleness checks).
    private struct Record: Codable {

        var mtime: Date
        var vector: [Float]
    }


    // MARK: - Private Properties

    /// The hidden sidecar file holding the serialized vector store.
    private let storeURL: URL

    /// In-memory records keyed by the draft file's path. Loaded lazily on first access.
    private var records: [String: Record] = [:]

    /// `true` once the sidecar has been read from disk.
    private var loaded = false

    /// Set when in-memory records diverge from disk, so `persist()` knows work is pending.
    private var isDirty = false


    // MARK: - Initialization

    /// - Parameter archiveDirectory: The drafts root; the sidecar is placed in its `.index/`.
    init(archiveDirectory: URL) {

        self.storeURL = archiveDirectory
            .appending(path: ".index", directoryHint: .isDirectory)
            .appending(path: "vectors.json", directoryHint: .notDirectory)
    }


    // MARK: - Methods

    /// Returns the stored vector for `url` only when it matches `mtime` (fresh); otherwise `nil`.
    func vector(for url: URL, mtime: Date) -> [Float]? {

        self.ensureLoaded()
        guard let record = self.records[url.path], record.mtime == mtime else { return nil }
        return record.vector
    }


    /// Inserts or replaces the vector for `url` and flushes the sidecar to disk.
    func upsert(url: URL, mtime: Date, vector: [Float]) {

        self.ensureLoaded()
        self.records[url.path] = Record(mtime: mtime, vector: vector)
        self.isDirty = true
        self.persist()
    }


    /// Whether a fresh vector already exists for `url` at `mtime` — lets backfill skip work.
    func hasFreshVector(for url: URL, mtime: Date) -> Bool {

        self.ensureLoaded()
        return self.records[url.path]?.mtime == mtime
    }


    /// Returns cosine similarities (dot products of unit vectors) of `query` against every stored
    /// vector that scores at least `floor`, as `[path: similarity]`.
    func search(query: [Float], floor: Double) -> [String: Double] {

        self.ensureLoaded()
        guard !query.isEmpty else { return [:] }

        var result: [String: Double] = [:]
        for (path, record) in self.records {
            let similarity = Self.dot(query, record.vector)
            if similarity >= floor { result[path] = similarity }
        }
        return result
    }


    /// Drops vectors whose draft no longer exists, keeping the sidecar coherent with the store.
    ///
    /// - Parameter validPaths: The paths of all currently-listed drafts.
    func prune(validPaths: Set<String>) {

        self.ensureLoaded()
        let before = self.records.count
        self.records = self.records.filter { validPaths.contains($0.key) }
        if self.records.count != before {
            self.isDirty = true
            self.persist()
        }
    }


    // MARK: - Private Methods

    /// Reads the sidecar from disk on first access. Missing/corrupt files start an empty store.
    private func ensureLoaded() {

        guard !self.loaded else { return }
        self.loaded = true

        guard let data = try? Data(contentsOf: self.storeURL),
              let decoded = try? JSONDecoder().decode([String: Record].self, from: data)
        else { return }

        self.records = decoded
    }


    /// Writes the in-memory records to the hidden sidecar, creating `.index/` as needed.
    private func persist() {

        guard self.isDirty else { return }

        let directory = self.storeURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        guard let data = try? JSONEncoder().encode(self.records) else { return }
        if (try? data.write(to: self.storeURL, options: .atomic)) != nil {
            self.isDirty = false
        }
    }


    /// Dot product of two equal-length unit vectors (= cosine similarity). Returns 0 on length
    /// mismatch (e.g. a vector from a different model dimension).
    private static func dot(_ a: [Float], _ b: [Float]) -> Double {

        guard a.count == b.count else { return 0 }
        var sum: Float = 0
        for i in 0..<a.count { sum += a[i] * b[i] }
        return Double(sum)
    }
}
