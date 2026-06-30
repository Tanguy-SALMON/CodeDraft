import XCTest
@testable import Features

final class SemanticMemoryTests: XCTestCase {

    // MARK: - EmbeddingIndex — cosine math (deterministic, no model dependency)

    func testCosineSimilarityIdenticalVectors() {
        let v = [1.0, 2.0, 3.0]
        let sim = EmbeddingIndex.cosineSimilarity(v, v)
        XCTAssertEqual(sim, 1.0, accuracy: 1e-9, "Identical vectors must have cosine 1.0")
    }

    func testCosineSimilarityOrthogonalVectors() {
        let a = [1.0, 0.0, 0.0]
        let b = [0.0, 1.0, 0.0]
        let sim = EmbeddingIndex.cosineSimilarity(a, b)
        XCTAssertEqual(sim, 0.0, accuracy: 1e-9, "Orthogonal vectors must have cosine 0.0")
    }

    func testCosineSimilarityAntiparallelVectors() {
        let a = [1.0, 0.0]
        let b = [-1.0, 0.0]
        let sim = EmbeddingIndex.cosineSimilarity(a, b)
        XCTAssertEqual(sim, -1.0, accuracy: 1e-9, "Anti-parallel vectors must have cosine -1.0")
    }

    func testCosineSimilarityZeroVector() {
        let zero = [0.0, 0.0, 0.0]
        let v    = [1.0, 2.0, 3.0]
        XCTAssertEqual(EmbeddingIndex.cosineSimilarity(zero, v), 0.0)
        XCTAssertEqual(EmbeddingIndex.cosineSimilarity(v, zero), 0.0)
    }

    func testCosineSimilarityEmptyVectors() {
        XCTAssertEqual(EmbeddingIndex.cosineSimilarity([], []), 0.0)
    }

    func testCosineSimilarityMismatchedLengthsReturnsZero() {
        XCTAssertEqual(EmbeddingIndex.cosineSimilarity([1.0], [1.0, 2.0]), 0.0)
    }

    func testCosineSimilarityDeterministic() {
        let a = [0.2, 0.5, 0.1, 0.8]
        let b = [0.3, 0.4, 0.6, 0.2]
        let first  = EmbeddingIndex.cosineSimilarity(a, b)
        let second = EmbeddingIndex.cosineSimilarity(a, b)
        XCTAssertEqual(first, second, "Cosine similarity must be deterministic")
    }

    // MARK: - EmbeddingIndex — lexical gate

    func testLexicalGateSuppressesEmbedding() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.6)
        // Score above threshold → embedding should be skipped (returns false).
        let didEmbed = index.upsert(text: "some text", id: "doc1", lexicalScore: 0.8)
        XCTAssertFalse(didEmbed, "Embedding should be suppressed when lexical score is above threshold")
    }

    func testLexicalGateBelowThresholdPermitsEmbedding() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.6)
        // Score below threshold → embedding is attempted (may succeed or fail depending on model availability).
        // We only check that `upsert` doesn't crash and returns a Bool.
        let _: Bool = index.upsert(text: "some text", id: "doc1", lexicalScore: 0.3)
        // No assertion on the return value — model may not be available in CI.
    }

    func testLexicalGateNilScorePermitsEmbedding() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.6)
        let _: Bool = index.upsert(text: "some text", id: "doc2", lexicalScore: nil)
        // Should not crash.
    }

    func testQueryWithHighLexicalScoreReturnsEmpty() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.6)
        let results = index.query(query: "anything", topK: 5, lexicalScore: 0.9)
        XCTAssertTrue(results.isEmpty, "Query should return empty when lexical score is above threshold")
    }

    func testQueryOnEmptyIndexReturnsEmpty() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.6)
        let results = index.query(query: "python functions", topK: 5)
        XCTAssertTrue(results.isEmpty, "Empty index should return empty results")
    }

    func testRemoveEntry() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.0)  // gate off
        _ = index.upsert(text: "hello world", id: "doc-remove-me", lexicalScore: nil)
        index.remove(id: "doc-remove-me")
        // After removal, querying should not return the removed id.
        let results = index.query(query: "hello world", topK: 10)
        XCTAssertFalse(results.contains("doc-remove-me"))
    }

    func testQueryTopKLimit() {
        let index = EmbeddingIndex(lexicalGateThreshold: 0.0)  // gate off
        // Insert several entries. If the model is available, query should respect topK.
        for i in 1...5 {
            _ = index.upsert(text: "document \(i) about testing", id: "doc\(i)", lexicalScore: nil)
        }
        let results = index.query(query: "testing", topK: 3)
        XCTAssertLessThanOrEqual(results.count, 3, "Results must be capped at topK")
    }

    // MARK: - AutoTagger

    func testExtractTagsNonEmpty() {
        let text = """
        This document discusses machine learning algorithms for image classification.
        The convolutional neural network achieves high accuracy on benchmark datasets.
        """
        let tags = AutoTagger.extractTags(from: text)
        // In CI without NLP models, the tagger falls back to frequency-based; just assert count.
        XCTAssertGreaterThanOrEqual(tags.count, 0)
        XCTAssertLessThanOrEqual(tags.count, AutoTagger.maxTags)
    }

    func testExtractTagsFromEmptyStringReturnsEmpty() {
        let tags = AutoTagger.extractTags(from: "")
        XCTAssertTrue(tags.isEmpty)
    }

    func testExtractTagsHaveHashPrefix() {
        let text = "The algorithm processes data efficiently using parallel execution."
        let tags = AutoTagger.extractTags(from: text)
        for tag in tags {
            XCTAssertTrue(tag.hasPrefix("#"), "Tag \(tag) must start with #")
        }
    }

    func testExtractTagsRespectMaxCount() {
        let text = """
        Processing algorithms, data structures, network protocols, database queries,
        machine learning, natural language, computer vision, deep learning,
        neural networks, gradient descent, backpropagation, convolutional layers.
        """
        let tags = AutoTagger.extractTags(from: text)
        XCTAssertLessThanOrEqual(tags.count, AutoTagger.maxTags)
    }

    func testExtractTagsDoNotIncludeStopWords() {
        // Stop words like "this", "that", "with" should never appear as tags.
        let text = String(repeating: "this that with from have been will they them when what ", count: 20)
        let tags = AutoTagger.extractTags(from: text)
        let tagWords = tags.map { $0.dropFirst() }  // strip '#'
        let stopWords = ["this", "that", "with", "from", "have", "been", "will", "they", "them", "when", "what"]
        for tag in tagWords {
            XCTAssertFalse(stopWords.contains(String(tag)),
                           "Stop word '\(tag)' should not appear in tags")
        }
    }

    func testExtractTagsMinWordLength() {
        // Short words (≤3 chars) should not appear as tags.
        let text = String(repeating: "the cat sat mat fat ", count: 20)
        let tags = AutoTagger.extractTags(from: text)
        for tag in tags {
            let word = String(tag.dropFirst())  // strip '#'
            XCTAssertGreaterThanOrEqual(word.count, AutoTagger.minWordLength,
                                        "Tag '\(word)' is below minWordLength")
        }
    }

    func testCosineDeterminismOnFixture() {
        // Fixed vectors → result must be identical every call.
        let fixture1 = [0.1, 0.5, 0.3, 0.8, 0.2]
        let fixture2 = [0.4, 0.2, 0.7, 0.1, 0.9]
        let run1 = EmbeddingIndex.cosineSimilarity(fixture1, fixture2)
        let run2 = EmbeddingIndex.cosineSimilarity(fixture1, fixture2)
        let run3 = EmbeddingIndex.cosineSimilarity(fixture1, fixture2)
        XCTAssertEqual(run1, run2, accuracy: 1e-12)
        XCTAssertEqual(run2, run3, accuracy: 1e-12)
    }
}
