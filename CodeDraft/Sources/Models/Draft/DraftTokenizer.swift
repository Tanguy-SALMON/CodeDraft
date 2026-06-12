//
//  DraftTokenizer.swift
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

/// Pure tokenization pipeline shared by **both** index time (draft ingestion) and query time.
///
/// Using one shared pipeline is load-bearing: any divergence between what gets stored in the
/// index and what gets generated from the query will silently break matching.  All functions
/// here are `static` and free of side-effects so they can be tested standalone with `swiftc`
/// without importing any app-level module.
///
/// The pipeline runs on the draft archive, which mixes prose, shell commands, identifiers,
/// GraphQL fragments, file paths, and credentials.  It therefore has to handle *both*
/// natural-language morphology (inflection, diacritics) and code-style subword splitting
/// (camelCase, snake_case, dot/slash/dash/colon separators) correctly.
nonisolated enum DraftTokenizer {

    // MARK: - Normalization

    /// Returns `s` with diacritics stripped and all characters lowercased.
    ///
    /// This is the canonical normalization step; every token that enters the index or the
    /// scorer passes through here so comparisons are always diacritic- and case-insensitive.
    static func normalize(_ s: String) -> String {

        s.folding(options: [.diacriticInsensitive], locale: .current).lowercased()
    }


    // MARK: - Tokenization

    /// Tokenizes `text` using `NLTokenizer`, then subword-splits each token on camelCase
    /// humps, snake_case underscores, and common separators (`.` `/` `-` `:`).
    ///
    /// The full normalized identifier **and** each of its subword parts are emitted, so:
    /// - `STAGING_URL`    → `staging_url`, `staging`, `url`
    /// - `buildAppScript` → `buildappscript`, `build`, `app`, `script`
    /// - `build_app.sh`   → `build_app.sh`, `build`, `app`, `sh`
    ///
    /// Tokens are normalized with `normalize(_:)` before being added.  The result set is
    /// de-duplicated; order is not significant.  Empty/blank tokens are discarded.
    ///
    /// - Parameter text: Raw input — may be prose, code, identifiers, or mixed content.
    /// - Returns: A flat, de-duplicated array of normalized token strings.
    static func tokens(in text: String) -> [String] {

        guard !text.isEmpty else { return [] }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text

        var result: Set<String> = []

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let raw = String(text[range])
            let parts = Self.subwordParts(of: raw)
            for part in parts {
                let normalized = Self.normalize(part)
                if !normalized.isEmpty {
                    result.insert(normalized)
                }
            }
            return true
        }

        return Array(result)
    }


    // MARK: - Stemming

    /// Returns the lemma (stem) of `token` when it is an alphabetic prose token.
    ///
    /// Lemmatization is gated to tokens that look like natural-language words — letters only,
    /// at least 3 characters, no digits — because `NLTagger` mangles code identifiers
    /// (`ls` → wrong, `mutation` → mangled, `cd` → garbage).  For all other tokens, or when
    /// NaturalLanguage cannot determine a lemma, the token is returned unchanged so search
    /// is never *worse* than a plain exact match.
    ///
    /// The returned lemma is always lowercased.
    ///
    /// - Parameter token: A **normalized** (lowercased, diacritic-free) token string.
    /// - Returns: The lemma if available for a prose token; otherwise `token` itself.
    static func stem(_ token: String) -> String {

        // Shape gate: letters only, no digits, minimum length 3.
        guard token.count >= 3,
              token.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else {
            return token
        }

        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = token
        let (tag, _) = tagger.tag(at: token.startIndex, unit: .word, scheme: .lemma)
        if let lemma = tag?.rawValue, !lemma.isEmpty {
            return lemma.lowercased()
        }

        return token
    }


    // MARK: - Trigrams

    /// Returns the set of character trigrams (sliding 3-character windows) of `token`.
    ///
    /// Trigrams are the backbone of the derivation and typo-tolerance tiers:
    /// `translation` and `translate` share 6 of 7 trigrams (overlap ≈ 0.86), while
    /// `translation` and `transaction` share only ~5 (overlap ≈ 0.56).
    ///
    /// Tokens shorter than 3 characters return a single-element set containing the token
    /// itself so short tokens are still matchable.
    ///
    /// - Parameter token: A normalized token string.
    /// - Returns: The set of 3-character substrings, or `{token}` for very short tokens.
    static func trigrams(of token: String) -> Set<String> {

        let chars = Array(token)
        guard chars.count >= 3 else { return [token] }

        var result = Set<String>(minimumCapacity: chars.count - 2)
        for i in 0...(chars.count - 3) {
            result.insert(String(chars[i..<(i + 3)]))
        }
        return result
    }


    // MARK: - Typo Neighbor (bounded edit distance)

    /// Returns `true` when `b` is within **Damerau-Levenshtein distance 1** of `a` — i.e. `b`
    /// is `a` with at most one inserted, deleted, substituted, or transposed character.
    ///
    /// This is the deliberate "edit distance as a micro-signal" the design calls for: pure
    /// trigram overlap *cannot* rank a transposition typo above an unrelated word collision
    /// (`transalte`→`translate` shares only ≈ 0.43 of its trigrams — *less* than the unrelated
    /// `transaction`→`translation` at ≈ 0.56). A distance-1 neighbor, by contrast, is
    /// unambiguously a typo, so a tight distance-1 gate separates the two cleanly.
    ///
    /// Gated to tokens of length ≥ 4 with a length difference ≤ 1, so short tokens (where a
    /// single edit flips the meaning, e.g. `cat`/`cot`) never produce false neighbors.
    ///
    /// - Parameters:
    ///   - a: A normalized token (typically the query token).
    ///   - b: A normalized token (typically a draft token).
    /// - Returns: `true` when the Damerau-Levenshtein distance between them is ≤ 1.
    static func isTypoNeighbor(_ a: String, _ b: String) -> Bool {

        guard a != b else { return false }   // identical is an exact match, not a typo

        let s = Array(a)
        let t = Array(b)
        guard s.count >= 4, abs(s.count - t.count) <= 1 else { return false }

        return Self.isWithinEditDistanceOne(s, t)
    }


    // MARK: - Overlap Coefficient

    /// Returns the overlap coefficient between two trigram sets: `|a ∩ b| / min(|a|, |b|)`.
    ///
    /// The overlap coefficient (not Jaccard) is the right metric here because the query is
    /// almost always shorter than the draft token.  A fully-contained short query (e.g. `auth`
    /// inside `authentication`) should score 1.0, which Jaccard would not give.
    ///
    /// Returns `0.0` when either set is empty.
    ///
    /// - Parameters:
    ///   - a: The first trigram set (typically the query-token trigrams).
    ///   - b: The second trigram set (typically a draft-token's trigrams).
    /// - Returns: A value in `[0.0, 1.0]`.
    static func overlap(_ a: Set<String>, _ b: Set<String>) -> Double {

        guard !a.isEmpty, !b.isEmpty else { return 0.0 }
        let intersection = Double(a.intersection(b).count)
        let minCount = Double(min(a.count, b.count))
        return intersection / minCount
    }


    // MARK: - Private Helpers

    /// Returns `true` when `s` and `t` differ by at most one single-character edit
    /// (substitution, insertion, deletion, or adjacent transposition) — a Damerau-Levenshtein
    /// distance of ≤ 1. Implemented as a direct scan rather than a full DP matrix, so it is
    /// allocation-free and short-circuits early.
    private static func isWithinEditDistanceOne(_ s: [Character], _ t: [Character]) -> Bool {

        if s.count == t.count {
            // Equal length: either one substitution, or one adjacent transposition.
            var mismatches: [Int] = []
            for i in 0..<s.count where s[i] != t[i] {
                mismatches.append(i)
                if mismatches.count > 2 { return false }
            }
            switch mismatches.count {
                case 1:
                    return true                                   // single substitution
                case 2:
                    let (i, j) = (mismatches[0], mismatches[1])   // adjacent transposition
                    return j == i + 1 && s[i] == t[j] && s[j] == t[i]
                default:
                    return false                                  // 0 → identical (handled by caller)
            }
        }

        // Length differs by one: the longer string must equal the shorter with one insertion.
        let (longer, shorter) = s.count > t.count ? (s, t) : (t, s)
        var i = 0, j = 0
        var skipped = false
        while i < longer.count, j < shorter.count {
            if longer[i] == shorter[j] {
                i += 1; j += 1
            } else {
                if skipped { return false }   // a second divergence → distance ≥ 2
                skipped = true
                i += 1                        // consume the extra character in the longer string
            }
        }
        return true
    }


    /// Splits a raw token into its subword parts by camelCase humps and common separators
    /// (`_`, `.`, `/`, `-`, `:`), returning the original raw token **plus** each part.
    ///
    /// This ensures identifiers like `STAGING_URL` contribute both the whole-identifier
    /// token (normalized: `staging_url`) and the individual words (`staging`, `url`) to the
    /// token set so both full-string and subword queries find the draft.
    private static func subwordParts(of raw: String) -> [String] {

        var parts: [String] = [raw]

        // Split on explicit separators first (preserves the whole as already added above).
        let separatorCharacters = CharacterSet(charactersIn: "_./:-")
        let separatorParts = raw.components(separatedBy: separatorCharacters)
            .filter { !$0.isEmpty }

        if separatorParts.count > 1 {
            parts.append(contentsOf: separatorParts)
        }

        // Split each separator-derived part further on camelCase boundaries.
        // The pattern matches a transition from a lowercase letter to an uppercase letter,
        // or from a run of uppercase letters to an uppercase+lowercase sequence (e.g. `URLBuilder`).
        let camelPattern = try? NSRegularExpression(
            pattern: "(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])"
        )

        for part in (separatorParts.isEmpty ? [raw] : separatorParts) {
            guard let pattern = camelPattern else { continue }
            let nsString = part as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            let boundaries = pattern.matches(in: part, range: fullRange).map { $0.range.location }

            guard !boundaries.isEmpty else { continue }

            // Slice the part at each camelCase boundary.
            let positions = [0] + boundaries + [part.count]
            for i in 0..<(positions.count - 1) {
                let start = part.index(part.startIndex, offsetBy: positions[i])
                let end = part.index(part.startIndex, offsetBy: positions[i + 1])
                let sub = String(part[start..<end])
                if !sub.isEmpty { parts.append(sub) }
            }
        }

        return parts
    }
}
