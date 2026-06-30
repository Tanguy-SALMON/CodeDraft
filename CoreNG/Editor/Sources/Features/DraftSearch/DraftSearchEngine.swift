import Foundation

/// #26 Draft Smart Search — model-free ensemble ranking over the draft archive.
///
/// Combines five cheap, complementary lexical signals (exact, prefix, token-prefix,
/// subsequence/fuzzy, trigram overlap) into one score, with recency as the tiebreak.
/// Pure and deterministic — fully unit-testable, no I/O, no editor coupling.
public struct DraftSearchEngine: Sendable {

    public struct Result: Sendable, Identifiable, Hashable {
        public let record: DraftRecord
        public let score: Double
        public var id: String { record.id }
    }

    public init() {}

    /// Rank `records` against `query`. An empty query returns everything, newest first.
    public func search(_ query: String, in records: [DraftRecord]) -> [Result] {
        let q = normalize(query)
        guard !q.isEmpty else {
            return records
                .sorted { $0.modified > $1.modified }
                .map { Result(record: $0, score: 0) }
        }

        let qTrigrams = trigrams(q)
        return records
            .map { Result(record: $0, score: score(query: q, qTrigrams: qTrigrams, record: $0)) }
            .filter { $0.score > 0 }
            .sorted {
                $0.score != $1.score ? $0.score > $1.score
                                     : $0.record.modified > $1.record.modified
            }
    }

    // MARK: Scoring

    private func score(query q: String, qTrigrams: Set<String>, record: DraftRecord) -> Double {
        let title = normalize(record.title)
        let preview = normalize(record.preview)
        var s = 0.0

        // 1. Exact / prefix / contains on the title — the strongest signals.
        if title == q { s += 100 }
        else if title.hasPrefix(q) { s += 60 }
        else if title.contains(q) { s += 40 }

        // 2. Token prefix — any word in the title starts with the query.
        if title.split(separator: "-").contains(where: { $0.hasPrefix(q) }) { s += 30 }

        // 3. Subsequence (typo-tolerant fuzzy): all query chars appear in order.
        if let compactness = subsequenceCompactness(q, in: title) {
            s += 20 * compactness
        }

        // 4. Preview contains — weaker, body-level match.
        if preview.contains(q) { s += 15 }

        // 5. Trigram overlap (Jaccard) — resilience to small edits / reordering.
        if !qTrigrams.isEmpty {
            let tTrigrams = trigrams(title)
            if !tTrigrams.isEmpty {
                let inter = Double(qTrigrams.intersection(tTrigrams).count)
                let union = Double(qTrigrams.union(tTrigrams).count)
                s += 20 * (inter / union)
            }
        }

        // 6. Tag match — boost if any tag contains the query term.
        for tag in record.tags {
            let normalizedTag = normalize(tag.hasPrefix("#") ? String(tag.dropFirst()) : tag)
            if normalizedTag == q || normalizedTag.contains(q) {
                s += 25
                break  // Count each matching tag once
            }
        }

        return s
    }

    /// Returns `nil` if `q` is not a subsequence of `text`; otherwise a 0…1 compactness
    /// score (1 = the matched chars are tightly packed, e.g. a clean prefix).
    private func subsequenceCompactness(_ q: String, in text: String) -> Double? {
        let qChars = Array(q), tChars = Array(text)
        guard !qChars.isEmpty, qChars.count <= tChars.count else { return nil }

        var qi = 0
        var firstMatch = -1, lastMatch = -1
        for (ti, ch) in tChars.enumerated() where qi < qChars.count && ch == qChars[qi] {
            if firstMatch < 0 { firstMatch = ti }
            lastMatch = ti
            qi += 1
        }
        guard qi == qChars.count else { return nil }

        let span = Double(lastMatch - firstMatch + 1)
        return Double(qChars.count) / span  // ideal span == query length → 1.0
    }

    // MARK: Text utilities

    private func normalize(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func trigrams(_ s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count >= 3 else { return chars.isEmpty ? [] : [s] }
        var grams = Set<String>()
        for i in 0...(chars.count - 3) {
            grams.insert(String(chars[i..<i + 3]))
        }
        return grams
    }
}
