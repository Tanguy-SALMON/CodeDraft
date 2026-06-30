import Foundation

struct FuzzyMatch {
    let score: Int
    let matchedIndices: [Int]
}

enum FuzzyMatcher {
    private static let boundary: Set<Character> = [" ", "_", "-", "/", "."]

    static func match(query: String, in candidate: String) -> FuzzyMatch? {
        if query.isEmpty { return FuzzyMatch(score: 0, matchedIndices: []) }
        let cand = Array(candidate)
        let q = Array(query.lowercased())
        var qi = 0, score = 0, lastMatch = -2, firstMatch = -1
        var hits: [Int] = []
        for (ci, ch) in cand.enumerated() {
            guard qi < q.count, Character(String(ch).lowercased()) == q[qi] else { continue }
            if firstMatch < 0 { firstMatch = ci }
            score += 10
            if ci == lastMatch + 1 { score += 15 }
            let prev: Character = ci > 0 ? cand[ci - 1] : " "
            let hump = ci > 0 && cand[ci - 1].isLowercase && ch.isUppercase
            if ci == 0 || boundary.contains(prev) || hump { score += 10 }
            if lastMatch >= 0 { score -= min(ci - lastMatch - 1, 10) }
            hits.append(ci); lastMatch = ci; qi += 1
        }
        guard qi == q.count else { return nil }
        let fm = firstMatch >= 0 ? firstMatch : 0
        score += max(0, cand.count - fm)
        score += max(0, 64 - cand.count)
        return FuzzyMatch(score: score, matchedIndices: hits)
    }

    static func best(query: String, in candidates: [String]) -> FuzzyMatch? {
        candidates.compactMap { match(query: query, in: $0) }
                  .max { $0.score < $1.score }
    }
}
