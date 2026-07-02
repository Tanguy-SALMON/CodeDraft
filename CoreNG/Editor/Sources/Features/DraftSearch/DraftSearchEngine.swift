import Foundation
import NaturalLanguage

// MARK: - DraftTokenizer

/// Pure tokenisation pipeline — identical contract to the legacy `DraftTokenizer` enum.
///
/// `static`/`nonisolated` throughout: no side-effects, fully unit-testable.
/// Uses `NaturalLanguage` for OS-provided lemmatisation (same as the legacy app).
private enum DraftTokenizer {

    // MARK: Normalisation

    /// Strips diacritics and lowercases — the canonical normalisation step.
    static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive], locale: .current).lowercased()
    }

    // MARK: Tokenisation

    /// Tokenises `text` via `NLTokenizer`, then subword-splits each token on camelCase
    /// humps and common separators (`_`, `.`, `/`, `-`, `:`).
    ///
    /// Both the full normalised identifier **and** each subword part are emitted so that
    /// `STAGING_URL` contributes `staging_url`, `staging`, and `url`; `buildAppScript`
    /// contributes `buildappscript`, `build`, `app`, `script`.
    ///
    /// Tokens are normalised with `normalize(_:)`, de-duplicated; order is not significant.
    static func tokens(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text

        var result = Set<String>()
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let raw = String(text[range])
            for part in subwordParts(of: raw) {
                let n = normalize(part)
                if !n.isEmpty { result.insert(n) }
            }
            return true
        }
        return Array(result)
    }

    // MARK: Stemming

    /// Returns the lemma of `token` when it looks like a natural-language word
    /// (letters-only, ≥ 3 chars). Falls back to the token itself for code identifiers.
    static func stem(_ token: String) -> String {
        guard token.count >= 3,
              token.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) })
        else { return token }

        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = token
        let (tag, _) = tagger.tag(at: token.startIndex, unit: .word, scheme: .lemma)
        if let lemma = tag?.rawValue, !lemma.isEmpty { return lemma.lowercased() }
        return token
    }

    // MARK: Trigrams

    /// Character trigrams (3-char sliding window). Tokens shorter than 3 chars return `{token}`.
    static func trigrams(of token: String) -> Set<String> {
        let chars = Array(token)
        guard chars.count >= 3 else { return [token] }
        var result = Set<String>(minimumCapacity: chars.count - 2)
        for i in 0...(chars.count - 3) {
            result.insert(String(chars[i..<(i + 3)]))
        }
        return result
    }

    // MARK: Overlap coefficient

    /// `|a ∩ b| / min(|a|, |b|)` — the right metric when query is usually shorter than document tokens.
    static func overlap(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    // MARK: Typo neighbour

    /// `true` when `a` and `b` are within Damerau-Levenshtein distance 1.
    /// Gated to tokens ≥ 4 chars with length difference ≤ 1.
    static func isTypoNeighbor(_ a: String, _ b: String) -> Bool {
        guard a != b else { return false }
        let s = Array(a), t = Array(b)
        guard s.count >= 4, abs(s.count - t.count) <= 1 else { return false }
        return isWithinEditDistanceOne(s, t)
    }

    // MARK: Private helpers

    private static func isWithinEditDistanceOne(_ s: [Character], _ t: [Character]) -> Bool {
        if s.count == t.count {
            var mismatches: [Int] = []
            for i in 0..<s.count where s[i] != t[i] {
                mismatches.append(i)
                if mismatches.count > 2 { return false }
            }
            switch mismatches.count {
            case 1: return true
            case 2:
                let (i, j) = (mismatches[0], mismatches[1])
                return j == i + 1 && s[i] == t[j] && s[j] == t[i]
            default: return false
            }
        }
        let (longer, shorter) = s.count > t.count ? (s, t) : (t, s)
        var i = 0, j = 0, skipped = false
        while i < longer.count, j < shorter.count {
            if longer[i] == shorter[j] {
                i += 1; j += 1
            } else {
                if skipped { return false }
                skipped = true
                i += 1
            }
        }
        return true
    }

    private static func subwordParts(of raw: String) -> [String] {
        var parts: [String] = [raw]

        let sep = CharacterSet(charactersIn: "_./:-")
        let sepParts = raw.components(separatedBy: sep).filter { !$0.isEmpty }
        if sepParts.count > 1 { parts.append(contentsOf: sepParts) }

        let camelPattern = try? NSRegularExpression(
            pattern: "(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])"
        )
        for part in (sepParts.isEmpty ? [raw] : sepParts) {
            guard let pattern = camelPattern else { continue }
            let ns = part as NSString
            let boundaries = pattern.matches(in: part, range: NSRange(location: 0, length: ns.length))
                .map { $0.range.location }
            guard !boundaries.isEmpty else { continue }
            let positions = [0] + boundaries + [part.count]
            for i in 0..<(positions.count - 1) {
                let start = part.index(part.startIndex, offsetBy: positions[i])
                let end   = part.index(part.startIndex, offsetBy: positions[i + 1])
                let sub = String(part[start..<end])
                if !sub.isEmpty { parts.append(sub) }
            }
        }
        return parts
    }
}

// MARK: - DraftSearchEngine

/// #26 Draft Smart Search — faithful port of the legacy `DraftSearchIndex` ensemble.
///
/// Five-tier ranking over full title **and** full body text, with per-file mtime-keyed caching
/// so body text is never re-tokenised on unchanged files. Fully offline, zero external deps.
///
/// Scoring constants, tier weights, gates, and ranking math exactly match the legacy app:
/// - Exact  1.0 · Prefix  0.9 · Stem  0.8 · Typo  0.75 · Trigram  0.7 × overlap-coefficient
/// - Title boost ×1.15, phrase bonus +0.2, score floor 0.45
/// - Per-draft score = mean of per-query-token best scores
///
/// The public entry point `search(_:in:)` is unchanged so callers require no edits.
public final class DraftSearchEngine: Sendable {

    // MARK: - Scoring Constants (exact legacy values)

    private static let exactWeight:   Double = 1.0
    private static let prefixWeight:  Double = 0.9
    private static let stemWeight:    Double = 0.8
    private static let typoWeight:    Double = 0.75
    private static let trigramWeight: Double = 0.7
    /// Overlap coefficient below which the trigram signal is discarded.
    private static let trigramGate:   Double = 0.5
    /// Drafts scoring below this floor are excluded from results.
    private static let scoreFloor:    Double = 0.45
    /// Multiplicative boost when the best evidence is in the title.
    private static let titleBoost:    Double = 1.15
    /// Additive bonus when the raw query appears as a literal substring.
    private static let phraseBonus:   Double = 0.2
    /// Additive bonus when the query equals the draft's *entire* (normalized) title. The subword
    /// tokeniser emits `parse` as an exact token for both the title `parse` and the title
    /// `parse-csv`, so without this a whole-title hit and a same-token subword hit tie; this lifts
    /// the whole-title match above the subword/prefix one (exact > prefix > contains).
    private static let titleExactBonus: Double = 0.5
    /// Minimum query-token length for prefix matching to apply.
    private static let prefixMinLength: Int  = 3

    // MARK: - Public Types

    public struct Result: Sendable, Identifiable, Hashable {
        public let record: DraftRecord
        public let score: Double
        /// The draft token that produced the best match — highlighted in the row so the user
        /// sees *why* it matched (e.g. `build` when they typed `built`). `nil` for the
        /// empty-query recents list.
        public let matchedTerm: String?
        /// `true` when the winning signal was non-exact (prefix / stem / typo / trigram) and
        /// the raw query did not appear as a literal phrase. Drives the muted `≈` glyph.
        public let isFuzzy: Bool
        /// A one-line excerpt re-centered on the match (with ellipses), so the row shows the
        /// hit in context. Falls back to `record.preview` when no window can be located.
        public let snippet: String
        public var id: String { record.id }

        public init(record: DraftRecord, score: Double,
                    matchedTerm: String? = nil, isFuzzy: Bool = false, snippet: String = "") {
            self.record = record
            self.score = score
            self.matchedTerm = matchedTerm
            self.isFuzzy = isFuzzy
            self.snippet = snippet.isEmpty ? record.preview : snippet
        }
    }

    // MARK: - Cache

    /// Per-token trigram data precomputed at index time.
    private struct TokenIndex {
        var tokens: Set<String>
        var stems: Set<String>
        var trigramMap: [String: Set<String>]
        var trigramSuperset: Set<String>
    }

    /// Mtime-keyed cache entry for a single draft file.
    private struct Entry {
        /// The mtime this entry was built from — used for invalidation.
        var modified: Date
        /// Title token index (built eagerly when the entry is created/refreshed).
        var titleIndex: TokenIndex
        /// Full file content (loaded lazily on first body search).
        var content: String?
        /// Body token index (built lazily alongside `content`).
        var bodyIndex: TokenIndex?
    }

    /// Protects `cache` — `NSLock` is re-entrant-safe and allocation-free.
    private let lock = NSLock()
    /// Key: stable draft URL (absolute string). Invalidated when `modified` changes.
    private nonisolated(unsafe) var cache: [URL: Entry] = [:]

    // MARK: - Init

    public init() {}

    // MARK: - Public API

    /// Rank `records` against `query`. An empty query returns everything, newest first.
    ///
    /// Called from a `Task.detached` in the UI layer — safe to call from any thread.
    /// Never blocks the main thread; body reads happen lazily during this call.
    public func search(_ query: String, in records: [DraftRecord]) -> [Result] {
        // Empty query: return all records newest-first (same as legacy).
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return records
                .sorted { $0.modified > $1.modified }
                .map { Result(record: $0, score: 0, matchedTerm: nil, isFuzzy: false, snippet: $0.preview) }
        }

        // 1. Tokenise the query through the same pipeline used at index time.
        let queryTokens = DraftTokenizer.tokens(in: q)
        guard !queryTokens.isEmpty else {
            return records
                .sorted { $0.modified > $1.modified }
                .map { Result(record: $0, score: 0, matchedTerm: nil, isFuzzy: false, snippet: $0.preview) }
        }

        let normalizedQuery = DraftTokenizer.normalize(q)

        // Pre-compute per-query-token data once.
        let queryTokenData: [(token: String, stem: String, trigrams: Set<String>)] =
            queryTokens.map { qt in
                (token: qt,
                 stem: DraftTokenizer.stem(qt),
                 trigrams: DraftTokenizer.trigrams(of: qt))
            }
        let queryTrigramSuperset: Set<String> = queryTokenData.reduce(into: Set()) {
            $0.formUnion($1.trigrams)
        }

        // 2. Score each record.
        var scored: [Result] = []
        scored.reserveCapacity(records.count)

        for record in records {
            guard !Task.isCancelled else { return [] }

            // Ensure the cache entry is fresh (mtime-gated).
            refreshEntry(for: record)

            // Trigram prefilter: skip drafts whose combined superset is disjoint from the query.
            let titleIndex = lock.withLock { cache[record.url]?.titleIndex }
            guard let titleIndex = titleIndex else { continue }
            let bodyIndex = ensureBodyIndex(for: record)
            let combinedSuperset = titleIndex.trigramSuperset.union(bodyIndex.trigramSuperset)
            guard !combinedSuperset.isDisjoint(with: queryTrigramSuperset) else { continue }

            // 3. Score each query token against this draft.
            var tokenScores: [Double] = []
            var bestScore: Double = 0
            var bestToken: String? = nil
            var bestIsExact = true

            for qd in queryTokenData {
                let (score, draftToken, isExact) = Self.scoreQueryToken(
                    qd,
                    againstTitle: titleIndex,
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
            let meanScore = tokenScores.isEmpty
                ? 0
                : tokenScores.reduce(0, +) / Double(tokenScores.count)
            guard meanScore > 0 else { continue }

            // Title boost: multiply when best evidence is in the title.
            let isInTitle: Bool
            if let best = bestToken {
                isInTitle = titleIndex.tokens.contains(best)
                    || titleIndex.stems.contains(DraftTokenizer.stem(best))
            } else {
                isInTitle = false
            }
            var finalScore = isInTitle ? meanScore * Self.titleBoost : meanScore

            // Phrase bonus: exact literal substring in title or body (body incl. preview + tags).
            let content = searchableBody(for: record)
            let phraseInTitle = DraftTokenizer.normalize(record.title).contains(normalizedQuery)
            let phraseInBody  = DraftTokenizer.normalize(content).contains(normalizedQuery)
            let phraseHit = phraseInTitle || phraseInBody
            if phraseHit {
                finalScore += Self.phraseBonus
            }

            // Whole-title exact bonus: query equals the entire title (not just a subword of it).
            if DraftTokenizer.normalize(record.title) == normalizedQuery {
                finalScore += Self.titleExactBonus
            }

            // 5. Apply score floor.
            guard finalScore >= Self.scoreFloor else { continue }

            // Match metadata surfaced to the UI (highlight term, ≈ glyph, contextual snippet).
            // A literal phrase hit counts as exact even if the winning token signal was fuzzy.
            let isFuzzy = !bestIsExact && !phraseHit
            let snippet = Self.makeSnippet(
                content: content, title: record.title,
                terms: [bestToken, q].compactMap { $0 }, fallback: record.preview)

            scored.append(Result(record: record, score: finalScore,
                                 matchedTerm: bestToken, isFuzzy: isFuzzy, snippet: snippet))
        }

        // 6. Sort by (score desc, modified desc).
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.record.modified > $1.record.modified
        }
        return scored
    }

    // MARK: - Private — Scoring

    /// Returns (per-query-token best score, winning draft token, isExact).
    private static func scoreQueryToken(
        _ qd: (token: String, stem: String, trigrams: Set<String>),
        againstTitle titleIdx: TokenIndex,
        body bodyIdx: TokenIndex
    ) -> (score: Double, draftToken: String?, isExact: Bool) {

        var bestScore: Double = 0
        var bestToken: String? = nil
        var bestIsExact = false

        func consider(score: Double, token: String, isExact: Bool) {
            if score > bestScore {
                bestScore = score
                bestToken = token
                bestIsExact = isExact
            }
        }

        for idx in [titleIdx, bodyIdx] {
            // Tier 1 — Exact match.
            if idx.tokens.contains(qd.token) {
                consider(score: exactWeight, token: qd.token, isExact: true)
                continue  // ceiling reached for this index
            }

            // Tier 2 — Prefix match (query token is a prefix of some draft token).
            if qd.token.count >= prefixMinLength {
                for draftToken in idx.tokens where draftToken.hasPrefix(qd.token) {
                    consider(score: prefixWeight, token: draftToken, isExact: false)
                }
            }

            // Tier 3 — Stem (lemma) match.
            if idx.stems.contains(qd.stem) {
                let rep = idx.tokens.first { DraftTokenizer.stem($0) == qd.stem } ?? qd.stem
                consider(score: stemWeight, token: rep, isExact: false)
            }

            // Tier 4/5 — Trigram overlap + Damerau typo neighbour.
            for (draftToken, draftGrams) in idx.trigramMap {
                let ov = DraftTokenizer.overlap(qd.trigrams, draftGrams)
                if ov >= trigramGate {
                    consider(score: trigramWeight * ov, token: draftToken, isExact: false)
                }
                // Typo check only on plausibly-similar candidates (ov ≥ 0.3).
                if ov >= 0.3, DraftTokenizer.isTypoNeighbor(qd.token, draftToken) {
                    consider(score: typoWeight, token: draftToken, isExact: false)
                }
            }
        }

        return (bestScore, bestToken, bestIsExact)
    }

    // MARK: - Private — Cache management

    /// Ensures `cache[record.url]` exists and its mtime matches `record.modified`.
    private func refreshEntry(for record: DraftRecord) {
        lock.withLock {
            if let existing = cache[record.url], existing.modified == record.modified {
                return  // still valid
            }
            // Stale or missing — rebuild the title index eagerly.
            let titleIdx = Self.buildTokenIndex(for: DraftTokenizer.normalize(record.title))
            cache[record.url] = Entry(modified: record.modified, titleIndex: titleIdx)
        }
    }

    /// Returns the body `TokenIndex` for `record`, building and caching it on first access.
    /// Mtime-gated: if a fresh entry already has a body index, it is returned immediately.
    private func ensureBodyIndex(for record: DraftRecord) -> TokenIndex {
        // Fast path: a fresh cached index needs no disk read.
        let cached = lock.withLock { () -> TokenIndex? in
            guard let e = cache[record.url], e.modified == record.modified else { return nil }
            return e.bodyIndex
        }
        if let cached { return cached }

        // Build from the full searchable body (disk content + preview + tags). `searchableBody`
        // (via `bodyContent`) acquires the lock itself, so it MUST run outside our lock —
        // `NSLock` is not recursive.
        let idx = Self.buildTokenIndex(for: searchableBody(for: record))
        lock.withLock { cache[record.url]?.bodyIndex = idx }
        return idx
    }

    /// The full searchable body text for a draft: on-disk content + `preview` + `tags`.
    ///
    /// The preview and tags are always folded in so a draft is findable by them even when its
    /// file is missing or empty — in the normal app the preview is a prefix of the on-disk body,
    /// but tags live in a sidecar the body read never sees, and a record can be searched before
    /// its file exists. Tags are stored with a leading `#`; it is stripped so a plain-word query
    /// (`python`) matches the `#python` tag.
    private func searchableBody(for record: DraftRecord) -> String {
        let disk = bodyContent(for: record)
        var parts: [String] = []
        if !disk.isEmpty { parts.append(disk) }
        if !record.preview.isEmpty { parts.append(record.preview) }
        if !record.tags.isEmpty {
            parts.append(record.tags
                .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
                .joined(separator: " "))
        }
        return parts.joined(separator: "\n")
    }

    /// Returns the cached full content for `record`, reading from disk once per mtime epoch.
    private func bodyContent(for record: DraftRecord) -> String {
        lock.withLock {
            if let entry = cache[record.url],
               entry.modified == record.modified,
               let content = entry.content {
                return content
            }
            let text = (try? String(contentsOf: record.url, encoding: .utf8)) ?? ""
            cache[record.url]?.content = text
            return text
        }
    }

    // MARK: - Private — Snippet extraction

    /// Builds a single-line excerpt centered on the first located `term`, with soft ellipses on
    /// either truncated side. Searches the body first, then the title; falls back to `fallback`
    /// (the pre-computed preview) when no term is found.
    ///
    /// The window is ~60 chars before the hit and ~90 after, then whitespace-collapsed so the
    /// row stays one line. Matching is case- and diacritic-insensitive.
    private static func makeSnippet(content: String, title: String,
                                    terms: [String], fallback: String) -> String {
        let haystacks = [content, title]
        for term in terms where !term.isEmpty {
            for hay in haystacks {
                guard let match = hay.range(
                    of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }

                let lead: Int = 60, trail: Int = 90
                let start = hay.index(match.lowerBound, offsetBy: -lead, limitedBy: hay.startIndex)
                    ?? hay.startIndex
                let end = hay.index(match.upperBound, offsetBy: trail, limitedBy: hay.endIndex)
                    ?? hay.endIndex

                var excerpt = hay[start..<end]
                    .split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                if start != hay.startIndex { excerpt = "…" + excerpt }
                if end != hay.endIndex { excerpt += "…" }
                if !excerpt.isEmpty { return excerpt }
            }
        }
        return fallback
    }

    // MARK: - Private — Index building

    private static func buildTokenIndex(for text: String) -> TokenIndex {
        let tokenList = DraftTokenizer.tokens(in: text)
        let tokenSet = Set(tokenList)
        let stemSet = Set(tokenList.map { DraftTokenizer.stem($0) })

        var trigramMap = [String: Set<String>]()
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
}
