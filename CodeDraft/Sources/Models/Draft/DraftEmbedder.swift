//
//  DraftEmbedder.swift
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
import NaturalLanguage


// MARK: -

/// On-device text embedder backing the semantic (tier 4) draft-search signal.
///
/// Wraps Apple's local `NLContextualEmbedding` — no network, no third-party model. The single
/// `embed(_:)` entry point hides every detail (asset loading, chunking, pooling, normalization)
/// so a retrieval-tuned Core ML model (`bge-small` / `MiniLM`) could replace the backend later
/// without touching callers.
///
/// **Graceful by design.** If the embedding assets are unavailable (first run before download,
/// deleted, an OS hiccup) every call simply returns `nil`; the ensemble then runs PRP 26's
/// model-free tiers 1–3. No crash, no spinner, no empty panel.
///
/// An `actor` because `NLContextualEmbedding` is not `Sendable` and load is one-time shared state.
actor DraftEmbedder {

    // MARK: - Singleton

    static let shared = DraftEmbedder()

    private init() { }


    // MARK: - Private Properties

    /// The loaded embedding, or `nil` until `ensureLoaded()` succeeds.
    private var embedding: NLContextualEmbedding?

    /// `true` once a load was attempted, so an unavailable model is not retried on every call.
    private var loadAttempted = false

    /// Maximum characters per chunk fed to the model. Comfortably under the model's token limit;
    /// long drafts are split on whitespace into several chunks whose vectors are averaged.
    private static let maxChunkCharacters = 1_500


    // MARK: - Public Methods

    /// Whether the embedding assets are loaded and usable. Triggers a one-time load attempt.
    var isAvailable: Bool {
        get async { await self.ensureLoaded() != nil }
    }


    /// Returns a unit-length embedding for `text`, or `nil` when the model is unavailable
    /// or the text yields no token vectors.
    ///
    /// Long text is chunked on whitespace; each chunk's token vectors are mean-pooled, the
    /// chunk vectors are averaged, and the result is L2-normalized so cosine similarity reduces
    /// to a dot product downstream.
    func embed(_ text: String) async -> [Float]? {

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let model = await self.ensureLoaded() else { return nil }

        var chunkVectors: [[Float]] = []
        for chunk in Self.chunks(of: trimmed) {
            guard let result = try? model.embeddingResult(for: chunk, language: .english) else { continue }

            var sum = [Double](repeating: 0, count: model.dimension)
            var count = 0
            result.enumerateTokenVectors(in: chunk.startIndex..<chunk.endIndex) { vector, _ in
                let limit = min(sum.count, vector.count)
                for i in 0..<limit { sum[i] += vector[i] }
                count += 1
                return true
            }
            guard count > 0 else { continue }
            chunkVectors.append(sum.map { Float($0 / Double(count)) })
        }

        guard let first = chunkVectors.first else { return nil }

        // Average the per-chunk mean vectors.
        var pooled = first
        if chunkVectors.count > 1 {
            for vector in chunkVectors.dropFirst() {
                for i in 0..<pooled.count { pooled[i] += vector[i] }
            }
            let n = Float(chunkVectors.count)
            for i in 0..<pooled.count { pooled[i] /= n }
        }

        return Self.l2Normalized(pooled)
    }


    // MARK: - Private Methods

    /// Loads the embedding model once, requesting assets if needed. Returns `nil` (and caches
    /// that outcome) when the model or its assets cannot be made available.
    private func ensureLoaded() async -> NLContextualEmbedding? {

        if self.loadAttempted { return self.embedding }
        self.loadAttempted = true

        guard let model = NLContextualEmbedding(language: .english) else { return nil }

        if !model.hasAvailableAssets {
            // One asset request; if it doesn't resolve to available, stay model-free.
            guard let result = try? await model.requestAssets(), result == .available else { return nil }
        }

        guard (try? model.load()) != nil else { return nil }

        self.embedding = model
        return model
    }


    /// Splits `text` into whitespace-aligned chunks no longer than `maxChunkCharacters`,
    /// so each stays within the model's sequence limit.
    private static func chunks(of text: String) -> [String] {

        guard text.count > Self.maxChunkCharacters else { return [text] }

        var chunks: [String] = []
        var current = ""
        current.reserveCapacity(Self.maxChunkCharacters)

        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            if current.count + word.count + 1 > Self.maxChunkCharacters, !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            if !current.isEmpty { current.append(" ") }
            current.append(contentsOf: word)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }


    /// Returns the L2-normalized copy of `vector`, or the input unchanged if its norm is zero.
    private static func l2Normalized(_ vector: [Float]) -> [Float] {

        let norm = sqrt(vector.reduce(into: Float(0)) { $0 += $1 * $1 })
        guard norm > 0 else { return vector }
        return vector.map { $0 / norm }
    }
}
