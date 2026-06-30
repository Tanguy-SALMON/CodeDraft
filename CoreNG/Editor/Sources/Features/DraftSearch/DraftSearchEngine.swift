import Foundation

/// #26 Draft Smart Search — model-free ensemble ranking over the draft archive.
///
/// Combines seven cheap, complementary lexical signals (exact, prefix, token-prefix,
/// subsequence/fuzzy, trigram overlap, Damerau edit-distance typo, stem matching)
/// into one score, with recency as the tiebreak.
/// Pure and deterministic — fully unit-testable, no I/O, no editor coupling.
public struct DraftSearchEngine: Sendable {

    // MARK: Constants

    /// Results with a score below this floor are suppressed as noise.
    private static let scoreFloor: Double = 10.0
    /// Maximum number of results returned per query.
    private static let resultCap: Int = 50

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
        let qTokens = tokens(q)

        var scored: [Result] = []
        scored.reserveCapacity(records.count)
        for record in records {
            let s = score(query: q, qTrigrams: qTrigrams, qTokens: qTokens, record: record)
            if s >= Self.scoreFloor {
                scored.append(Result(record: record, score: s))
            }
        }
        scored.sort {
            $0.score != $1.score ? $0.score > $1.score
                                 : $0.record.modified > $1.record.modified
        }
        return Array(scored.prefix(Self.resultCap))
    }

    // MARK: Scoring

    private func score(query q: String, qTrigrams: Set<String>, qTokens: [String], record: DraftRecord) -> Double {
        let title = normalize(record.title)
        let preview = normalize(record.preview)
        let titleTokens = tokens(title)
        var s = 0.0

        // 1. Exact / prefix / contains on the title — the strongest signals.
        if title == q { s += 100 }
        else if title.hasPrefix(q) { s += 60 }
        else if title.contains(q) { s += 40 }

        // 2. Token prefix — any word in the title starts with the query.
        if titleTokens.contains(where: { $0.hasPrefix(q) }) { s += 30 }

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

        // 7. Damerau edit-distance typo signal (PRP-06 Step 1).
        //    Gate on length >= 4 to avoid false positives on short words.
        //    Cap cost at 3 inside damerauDistance() to bound O(n²) work.
        for qToken in qTokens where qToken.count >= 4 {
            for tToken in titleTokens where tToken.count >= 2 {
                if damerauDistance(qToken, tToken) == 1 {
                    s += 25
                    break  // One match per query-token is enough
                }
            }
        }

        // 8. Stem match (PRP-06 Step 3).
        //    Compare Porter-style stems; a match adds +20.
        for qToken in qTokens where qToken.count >= 3 {
            let qStem = stem(qToken)
            for tToken in titleTokens where tToken.count >= 3 {
                if qStem == stem(tToken) {
                    s += 20
                    break  // One match per query-token is enough
                }
            }
        }

        // TODO (PRP-06 Step 2): Full-body indexing — load DraftStore.shared.load(id: record.id)
        // when title+preview score is below threshold and run token/stem/typo matching against
        // the full body text. Requires changes to DraftStore.swift / DraftRecord — deferred.

        // TODO (PRP-06 Step 4): Semantic embedding signal — consult SemanticFeature.shared when
        // it exposes a synchronous embedding lookup; add +40 × cosineSimialrity where similarity > 0.6.
        // Deferred until SemanticFeature API is stabilised.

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

    // MARK: Damerau–Levenshtein edit distance (PRP-06 Step 1)

    /// Optimal string alignment (restricted Damerau) distance.
    ///
    /// Counts single-character insertions, deletions, substitutions, and adjacent
    /// transpositions. Cost is capped at 3 — once the running minimum exceeds 3 the
    /// true distance cannot be 1, so the caller only cares about `== 1` matches.
    ///
    /// Complexity: O(|a| × |b|) time, O(|a| × |b|) space — both strings are short
    /// (title tokens), so this is cheap in practice.
    private func damerauDistance(_ a: String, _ b: String) -> Int {
        let ac = Array(a), bc = Array(b)
        let m = ac.count, n = bc.count

        // Early exits: length difference alone exceeds the cap.
        guard abs(m - n) <= 3 else { return 4 }
        guard m > 0 else { return min(n, 4) }
        guard n > 0 else { return min(m, 4) }

        // dp[i][j] = distance between ac[0..<i] and bc[0..<j].
        var dp = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { dp[i][0] = i }
        for j in 0...n { dp[0][j] = j }

        for i in 1...m {
            for j in 1...n {
                let cost = ac[i - 1] == bc[j - 1] ? 0 : 1
                let del  = dp[i - 1][j] + 1
                let ins  = dp[i][j - 1] + 1
                let sub  = dp[i - 1][j - 1] + cost
                var best = min(del, min(ins, sub))
                // Adjacent transposition.
                if i > 1 && j > 1 && ac[i - 1] == bc[j - 2] && ac[i - 2] == bc[j - 1] {
                    best = min(best, dp[i - 2][j - 2] + cost)
                }
                dp[i][j] = best
            }
            // Row-level cap: if every cell in the current row already exceeds 3,
            // no path through subsequent rows can yield distance ≤ 1.
            if dp[i].min()! > 3 { return 4 }
        }
        return min(dp[m][n], 4)
    }

    // MARK: Porter-style stemmer (PRP-06 Step 3)

    /// Lightweight English suffix stemmer (Porter-inspired, pure Swift, ~100 lines).
    ///
    /// Covers the most productive English morphological suffixes that matter for a
    /// code-draft search context: plural -s/-es, verbal -ing/-ed/-er/-tion suffixes,
    /// comparative -er/-est, and a handful of nominalising suffixes. No external
    /// dependency; operates on plain Swift `String` via simple suffix rules.
    ///
    /// Intentionally conservative — it never over-stems common short words.
    private func stem(_ word: String) -> String {
        var w = word
        guard w.count >= 4 else { return w }

        // Helper: strip `suffix` if `w` ends with it and the remaining stem is ≥ `minLen`.
        @inline(__always)
        func strip(_ suffix: String, minLen: Int = 3, from s: inout String) -> Bool {
            guard s.hasSuffix(suffix), s.count - suffix.count >= minLen else { return false }
            s = String(s.dropLast(suffix.count))
            return true
        }

        // Step 1a — plural / third-person singular.
        if w.hasSuffix("sses") { _ = strip("sses", minLen: 2, from: &w); w += "ss" }
        else if w.hasSuffix("ies") { _ = strip("ies", minLen: 2, from: &w); w += "i" }
        else if w.hasSuffix("ss") { /* leave */ }
        else { _ = strip("s", minLen: 3, from: &w) }
        guard w.count >= 3 else { return w }

        // Step 1b — -ing / -ed verbal endings.
        var step1bExtraPass = false
        if w.hasSuffix("eed") {
            if w.count - 3 >= 2 { _ = strip("eed", minLen: 2, from: &w); w += "ee" }
        } else if strip("ing", minLen: 2, from: &w) || strip("ed", minLen: 2, from: &w) {
            step1bExtraPass = true
        }

        if step1bExtraPass {
            // Restore double-consonant endings (e.g. hopped → hop).
            let doubles = ["at", "bl", "iz"]
            if doubles.contains(where: { w.hasSuffix($0) }) {
                w += "e"
            } else if w.count >= 2 {
                let chars = Array(w)
                let last = chars[chars.count - 1]
                let prev = chars[chars.count - 2]
                // Collapse doubled final consonant: running → run.
                let notLSZ = last != "l" && last != "s" && last != "z"
                if last == prev && notLSZ { w = String(w.dropLast()) }
            }
        }
        guard w.count >= 3 else { return w }

        // Step 1c — -y → -i when preceded by a consonant.
        if w.hasSuffix("y"), w.count >= 3 {
            let beforeY = w[w.index(w.endIndex, offsetBy: -2)]
            let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
            if !vowels.contains(beforeY) { w = String(w.dropLast()) + "i" }
        }
        guard w.count >= 4 else { return w }

        // Step 2 — common derivational suffixes on stems of length ≥ 4.
        let step2Rules: [(String, String)] = [
            ("ational", "ate"), ("tional", "tion"), ("enci", "ence"), ("anci", "ance"),
            ("izer", "ize"),    ("ising", "ise"),   ("izing", "ize"),
            ("ation", "ate"),   ("ator", "ate"),
            ("alism", "al"),    ("iveness", "ive"), ("fulness", "ful"),
            ("ousness", "ous"), ("aliti", "al"),    ("iviti", "ive"),
            ("biliti", "ble"),
        ]
        for (suffix, replacement) in step2Rules {
            if w.hasSuffix(suffix) && w.count - suffix.count >= 2 {
                w = String(w.dropLast(suffix.count)) + replacement
                break
            }
        }
        guard w.count >= 4 else { return w }

        // Step 3 — shorter derivational endings.
        let step3Rules: [(String, String)] = [
            ("icate", "ic"), ("ative", ""), ("alize", "al"),
            ("iciti", "ic"), ("ical", "ic"), ("ful", ""), ("ness", ""),
        ]
        for (suffix, replacement) in step3Rules {
            if w.hasSuffix(suffix) && w.count - suffix.count >= 2 {
                w = String(w.dropLast(suffix.count)) + replacement
                break
            }
        }
        guard w.count >= 4 else { return w }

        // Step 4 — remove residual suffixes (only when stem is long enough).
        let step4Suffixes = [
            "ement", "ment", "ance", "ence", "able", "ible", "ant", "ent",
            "ion", "ism", "ate", "iti", "ous", "ive", "ize", "al", "er", "ic",
        ]
        for suffix in step4Suffixes {
            if w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
                // For -ion: only strip if preceded by 's' or 't'.
                if suffix == "ion" {
                    let preceding = w[w.index(w.endIndex, offsetBy: -(suffix.count + 1))]
                    guard preceding == "s" || preceding == "t" else { continue }
                }
                w = String(w.dropLast(suffix.count))
                break
            }
        }
        guard w.count >= 3 else { return w }

        // Step 5a — remove trailing -e when stem is long enough.
        if w.hasSuffix("e") && w.count >= 5 { w = String(w.dropLast()) }

        // Step 5b — collapse trailing double-l.
        if w.hasSuffix("ll") && w.count >= 4 { w = String(w.dropLast()) }

        return w
    }

    // MARK: Text utilities

    private func normalize(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Split a (already-normalized) string on hyphens, spaces, and underscores into tokens.
    private func tokens(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet(charactersIn: "- _")).filter { !$0.isEmpty }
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
