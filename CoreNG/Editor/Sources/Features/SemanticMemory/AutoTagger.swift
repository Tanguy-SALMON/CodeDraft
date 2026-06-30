import Foundation
import NaturalLanguage

/// Extracts keywords and keyphrases from text and returns them as `#tag` strings.
///
/// Uses `NLTagger` (`.lemma` + `.lexicalClass`) to identify nouns, verbs, and
/// adjectives, then scores by frequency + position weight (earlier = more important).
/// Falls back to simple word-frequency ranking when the tagger is unavailable.
///
/// Pure, deterministic, off-main-thread safe (no shared mutable state).
public enum AutoTagger {

    // MARK: - Configuration

    /// Maximum number of tags to produce.
    public static let maxTags = 6

    /// Minimum character length for a candidate tag word.
    public static let minWordLength = 4

    /// English stop-words that are never emitted as tags even if frequent.
    private static let stopWords: Set<String> = [
        "this", "that", "with", "from", "have", "been", "will", "they",
        "them", "when", "what", "your", "into", "which", "their", "there",
        "here", "more", "also", "some", "than", "then", "just", "over",
        "only", "both", "each", "where", "such", "very", "most", "does",
        "were", "said", "make", "like", "time", "know", "take", "even",
        "could", "would", "should", "about", "after", "other", "these",
        "those", "first", "still", "being", "doing", "going", "using",
        "code", "text", "file", "note", "line", "item",   // too generic in this domain
    ]

    // MARK: - Public API

    /// Extracts up to `maxTags` tags from `text` and returns them as `#slug` strings.
    ///
    /// - Parameter text:  The draft content to tag (scanning at most the first 4 KB).
    /// - Returns: An array of strings like `["#python", "#parsing", "#csv"]`.
    public static func extractTags(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }

        // Cap scan to 4 KB for speed.
        let cap = text.index(text.startIndex, offsetBy: min(text.count, 4_096))
        let sample = String(text[text.startIndex..<cap])

        var scores: [String: Double] = [:]

        let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
        tagger.string = sample

        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        let wantedClasses: Set<NLTag> = [.noun, .verb, .adjective, .otherWord]

        var wordIndex = 0
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex,
                             unit: .word,
                             scheme: .lexicalClass,
                             options: options) { tag, range in
            defer { wordIndex += 1 }

            guard let tag = tag, wantedClasses.contains(tag) else { return true }

            // Prefer lemma; fall back to raw token lowercased.
            let rawToken = String(sample[range])
            let (lemmaTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma)
            let word = (lemmaTag?.rawValue ?? rawToken).lowercased()
                .trimmingCharacters(in: .punctuationCharacters)

            guard word.count >= minWordLength,
                  !stopWords.contains(word),
                  word.allSatisfy({ $0.isLetter })
            else { return true }

            // Position weight: words appearing earlier score higher.
            let positionBonus = 1.0 / (1.0 + Double(wordIndex) * 0.01)
            scores[word, default: 0] += 1.0 + positionBonus

            return true
        }

        // If the tagger produced nothing (e.g. CI with no model bundle), fall back to simple frequency.
        if scores.isEmpty {
            scores = simpleFrequency(sample)
        }

        let top = scores
            .sorted { $0.value > $1.value }
            .prefix(maxTags)
            .map { "#\($0.key)" }

        return top
    }

    // MARK: - Fallback

    /// Simple word-frequency fallback for environments without the NLP tagger.
    private static func simpleFrequency(_ text: String) -> [String: Double] {
        var freq: [String: Double] = [:]
        let words = text.components(separatedBy: .whitespacesAndNewlines)
        for (index, raw) in words.enumerated() {
            let word = raw.lowercased().trimmingCharacters(in: .punctuationCharacters)
            guard word.count >= minWordLength,
                  !stopWords.contains(word),
                  word.allSatisfy({ $0.isLetter })
            else { continue }
            let positionBonus = 1.0 / (1.0 + Double(index) * 0.01)
            freq[word, default: 0] += 1.0 + positionBonus
        }
        return freq
    }
}
