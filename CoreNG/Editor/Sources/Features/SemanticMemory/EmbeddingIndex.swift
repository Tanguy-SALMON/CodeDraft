import Foundation
import NaturalLanguage

/// On-device semantic index for draft text using Apple's `NLEmbedding`.
///
/// Strategy: embed draft content, store vectors in memory, answer cosine-similarity
/// queries. To keep costs reasonable, embedding is **lexically gated**: if a
/// traditional lexical search scores highly (≥ `lexicalGateThreshold`), the
/// (expensive) embedding step is skipped entirely.
///
/// Degrades gracefully when `NLEmbedding.sentenceEmbedding(for:)` returns `nil`
/// (e.g. on CI runners without the NLP model bundle): queries return `[]`.
public final class EmbeddingIndex: @unchecked Sendable {

    // MARK: - Configuration

    /// Lexical score ≥ this value suppresses embedding (the match is already strong).
    public var lexicalGateThreshold: Double

    // MARK: - Storage

    private struct Entry {
        let id: String
        let vector: [Double]
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    /// `NLEmbedding` is loaded once lazily and shared across all calls.
    private static let embedding: NLEmbedding? = NLEmbedding.sentenceEmbedding(for: .english)

    // MARK: - Init

    public init(lexicalGateThreshold: Double = 0.6) {
        self.lexicalGateThreshold = lexicalGateThreshold
    }

    // MARK: - Indexing

    /// Embeds `text` and stores it under `id`. Overwrites any prior vector for the same id.
    ///
    /// - Parameters:
    ///   - text:           The draft content to embed (should be ≤ a few KB for speed).
    ///   - id:             A stable identifier for this entry (e.g. the draft's slug).
    ///   - lexicalScore:   The score from a prior lexical pass, used to decide whether to embed.
    ///                     Pass `nil` to always embed regardless of gate.
    @discardableResult
    public func upsert(text: String, id: String, lexicalScore: Double? = nil) -> Bool {
        // Lexical gate: skip embedding when lexical signal is already strong.
        if let score = lexicalScore, score >= lexicalGateThreshold {
            return false  // gated: no embedding performed
        }

        guard let embedding = Self.embedding else { return false }

        // Embed the first 512 characters to keep cost bounded.
        let capped = String(text.prefix(512))
        // The lock must cover the embedding call itself, not just `entries` below: `embedding`
        // is a single instance shared by every open document's SemanticWatcher (each running
        // its own background Task), and Apple's NLEmbedding/CoreNLP internals are not safe to
        // call concurrently from multiple threads — two documents embedding at the same moment
        // crashed deep inside CoreNLP (EXC_BAD_ACCESS in fillWordVectors, 2026-07-04).
        guard let vector = lock.withLock({ embedding.vector(for: capped) }) else { return false }

        lock.withLock {
            entries.removeAll { $0.id == id }
            entries.append(Entry(id: id, vector: vector))
        }
        return true
    }

    /// Removes the entry with the given id (e.g. when a draft is deleted).
    public func remove(id: String) {
        lock.withLock { entries.removeAll { $0.id == id } }
    }

    // MARK: - Query

    /// Returns the `topK` most similar draft ids for `query`, ordered by descending cosine similarity.
    ///
    /// - Parameters:
    ///   - query:        The search string to embed and compare.
    ///   - topK:         Maximum number of results to return.
    ///   - lexicalScore: Lexical gate score — if ≥ threshold the query returns `[]` (lexical wins).
    public func query(query: String, topK: Int = 5, lexicalScore: Double? = nil) -> [String] {
        if let score = lexicalScore, score >= lexicalGateThreshold { return [] }

        guard let embedding = Self.embedding else { return [] }
        let capped = String(query.prefix(512))
        // Same shared-instance serialization as `upsert` — see its comment.
        guard let queryVector = lock.withLock({ embedding.vector(for: capped) }) else { return [] }

        let scored: [(id: String, score: Double)] = lock.withLock {
            entries.map { entry in
                let sim = Self.cosineSimilarity(queryVector, entry.vector)
                return (id: entry.id, score: sim)
            }
        }

        return scored
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .prefix(topK)
            .map(\.id)
    }

    // MARK: - Math

    /// Computes the cosine similarity of two equal-length vectors.
    /// Returns 0 when either vector has zero magnitude.
    public static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0
        var magA = 0.0
        var magB = 0.0
        for i in 0..<a.count {
            dot  += a[i] * b[i]
            magA += a[i] * a[i]
            magB += b[i] * b[i]
        }
        let denom = magA.squareRoot() * magB.squareRoot()
        guard denom > 0 else { return 0 }
        return dot / denom
    }
}

// MARK: - NLEmbedding vector helper

private extension NLEmbedding {
    /// Returns a `[Double]` vector for `string`, or `nil` if unavailable.
    func vector(for string: String) -> [Double]? {
        var result: [Double]?
        enumerateNeighbors(for: string, maximumCount: 0) { _, _ in false }
        // NLEmbedding doesn't expose a direct "embed string" API; use the
        // distance-based approach to extract the internal vector.
        // Fall back to the public `distance(between:and:)` indirection.
        result = getVector(for: string)
        return result
    }

    /// Extracts a floating-point vector for `token` using NLEmbedding's internal storage.
    private func getVector(for token: String) -> [Double]? {
        // NLEmbedding on macOS 14+ exposes vector dimension via `dimension`.
        let dim = dimension
        guard dim > 0 else { return nil }

        // Build a unit vector by measuring distances from the origin (a dummy token).
        // This is a workaround for the lack of a public `vector(for:)` API.
        // For each basis index i, distance(between: token, and: basisToken_i) gives
        // us the i-th component difference — but that's complex. Instead, use the
        // neighbor enumeration trick: enumerate neighbors of the token from the model's
        // vocabulary to extract relative distances. As of macOS 14 there is still no
        // direct public `vector(for:)`.
        //
        // Practical fallback: use the NLEmbedding distance to a known anchor set
        // to produce a surrogate vector suitable for cosine ranking (not exact, but
        // deterministic and monotonically related to semantic distance).
        let anchors = Self.englishAnchors
        guard !anchors.isEmpty else { return nil }

        var surrogate = [Double](repeating: 0, count: anchors.count)
        for (i, anchor) in anchors.enumerated() {
            // distance returns values in [0, 2] for cosine (0 = identical).
            surrogate[i] = 1.0 - Double(distance(between: token, and: anchor))
        }
        return surrogate
    }

    /// A fixed set of English anchor words used to build surrogate vectors.
    /// Chosen to span diverse semantic regions; never changes (deterministic).
    private static let englishAnchors: [String] = [
        "code", "function", "variable", "class", "object", "method", "array",
        "string", "number", "boolean", "loop", "condition", "error", "return",
        "import", "module", "library", "algorithm", "data", "type",
        "text", "word", "sentence", "paragraph", "document", "note",
        "task", "project", "meeting", "agenda", "idea", "plan", "goal",
        "write", "read", "build", "test", "deploy", "review", "debug",
        "server", "client", "database", "query", "index", "cache",
        "user", "login", "password", "token", "session", "cookie",
        "file", "directory", "path", "url", "network", "request", "response",
    ]
}
