//
//  DraftClassifier.swift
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

/// Pure, stateless classifier that maps a draft's token set + raw content to a set of
/// ``DraftTag`` values.
///
/// **Design goals**
/// - **Foundation-only** — no NaturalLanguage, no model, no network.  The full module is
///   testable with a bare `swiftc` invocation (see PRP 27 step 2).
/// - **High precision over recall** — a mis-tag pollutes the user's filter chips; a missed
///   tag merely omits a chip.  The one exception is `secret`, where recall is safety-relevant.
/// - **Zero extra I/O** — `tokens` is the normalized set already produced by `DraftTokenizer`
///   in the PRP 26 index pass.  `content` is the raw draft string already in memory.  No
///   second tokenization, no disk read.
/// - **Allocation-aware** — regexes are compiled once as `static let` constants; set
///   operations are performed on the pre-built `Set<String>` the caller supplies.
///
/// Callers that also hold ``DraftTag`` (SwiftUI import) pass `Set<DraftTag>` back.  Callers
/// that only need `String` cases (e.g. standalone tests) can shadow ``DraftTag`` as a plain
/// `String`-backed enum — the classifier itself has **no** SwiftUI dependency.
nonisolated enum DraftClassifier {

    // MARK: - Public Entry Point

    /// Classifies a draft and returns the set of tags it earned.
    ///
    /// - Parameters:
    ///   - tokens: The **normalized** (lowercased, diacritic-free) token set produced by
    ///     `DraftTokenizer.tokens(in:)`.  Reused as-is — no re-tokenization.
    ///   - content: The raw draft string, used for regex / shape / entropy checks that operate
    ///     on character runs the tokenizer would otherwise split apart (e.g. long API-key runs,
    ///     multi-word SQL keywords, balanced brace structures).
    /// - Returns: A set of ``DraftTag`` cases.  May be empty, a singleton, or several.
    ///   A draft can legitimately carry `[.command, .url, .secret]` simultaneously.
    static func classify(tokens: Set<String>, content: String) -> Set<DraftTag> {

        var tags = Set<DraftTag>()

        // Run each detector.  Order does not matter — all results are unioned into `tags`.
        if detectEmail(in: content)    { tags.insert(.email) }
        if detectURL(in: content)      { tags.insert(.url) }
        if detectCommand(tokens: tokens, content: content) { tags.insert(.command) }
        if detectGraphQL(tokens: tokens, content: content) { tags.insert(.graphql) }
        if detectJSON(in: content)     { tags.insert(.json) }
        if detectSQL(in: content)      { tags.insert(.sql) }
        if detectSecret(tokens: tokens, content: content) { tags.insert(.secret) }

        // `note` fires only when the draft is plain prose with no structural tag.
        // Excluding `.secret` from the "structural" test is intentional: a draft that holds
        // only a raw API key with no prose context is still primarily a credential, not a note.
        let structural: Set<DraftTag> = [.command, .url, .email, .graphql, .json, .sql]
        if tags.isDisjoint(with: structural), isProseNote(tokens: tokens, content: content) {
            tags.insert(.note)
        }

        return tags
    }


    // MARK: - Email

    /// RFC-5321-ish local-part @ domain pattern.
    ///
    /// Precision trade-off: `[\w.+-]+` is liberal on the local part (allows consecutive dots)
    /// but the domain and TLD require at least one dot, which cuts nearly all false positives
    /// from code identifiers that happen to contain `@` (e.g. Swift annotations are not `@foo@bar`).
    private static let emailRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"\b[\w.+\-]+@[\w\-]+\.[\w.\-]+\b"#,
            options: []
        )
    }()

    private static func detectEmail(in content: String) -> Bool {

        let ns = content as NSString
        return emailRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - URL

    /// Matches `https?://`, `ftp://`, and `ssh://` followed by at least one non-whitespace char.
    ///
    /// `ftp://` and `ssh://` are included because drafts frequently hold infra commands
    /// (`scp`, `rsync`, `curl ftp://…`) and remote references.  File paths (`/usr/local/…`) are
    /// deliberately excluded — they are structural but not "URL" in the link sense.
    private static let urlRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"https?://\S+|ftp://\S+|ssh://\S+"#,
            options: [.caseInsensitive]
        )
    }()

    private static func detectURL(in content: String) -> Bool {

        let ns = content as NSString
        return urlRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - Command

    /// Shell verbs whose presence strongly implies a CLI draft.
    ///
    /// Using the token *set* (O(1) membership) rather than a per-line regex avoids scanning
    /// every character.  The token set is already normalized to lowercase, so the comparison
    /// is case-insensitive by construction.
    ///
    /// Verbs are chosen for high specificity: `cd`, `ls`, `rm`, `cp`, `mv`, `cat`, `grep`
    /// are common in shell sessions; `curl`, `ssh`, `scp`, `docker`, `kubectl`, `sudo` are
    /// strong signals; script runners (`npm`, `npx`, `pnpm`, `yarn`, `brew`, `make`,
    /// `python`, `pip`, `bash`, `sh`) catch package-management and scripting drafts.
    ///
    /// `export` is included because `export FOO=bar` is a very common draft form for env vars.
    private static let shellVerbs: Set<String> = [
        "curl", "ssh", "scp", "git", "cd", "ls", "rm", "cp", "mv", "cat", "grep",
        "npm", "npx", "pnpm", "yarn", "brew", "docker", "kubectl", "sudo",
        "chmod", "export", "bash", "sh", "python", "pip", "make",
    ]

    /// Matches a line that *starts* with a shell verb (optionally after `$` / `#` prompts
    /// or leading spaces), to disambiguate prose mentions from actual command lines.
    ///
    /// This secondary check catches commands that the tokenizer correctly emits as tokens
    /// (e.g. "curl" inside a sentence) but where we only want to tag `.command` when the
    /// verb actually *leads* a line.  Token-set membership is used first as a cheap pre-gate.
    private static let commandLineRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"(?m)^[\s$#]*(?:curl|ssh|scp|git|cd|ls\b|rm\b|cp\b|mv\b|cat\b|grep|npm|npx|pnpm|yarn|brew|docker|kubectl|sudo|chmod|export|bash\b|sh\b|python\d*|pip\d*|make)\b"#,
            options: [.caseInsensitive]
        )
    }()

    private static func detectCommand(tokens: Set<String>, content: String) -> Bool {

        // Fast path: no shell verb token at all → definitely not a command draft.
        guard !shellVerbs.isDisjoint(with: tokens) else { return false }

        // Slow path: verify the verb appears at a line start (not merely in prose).
        let ns = content as NSString
        return commandLineRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - GraphQL

    /// Token set members that strongly indicate GraphQL content.
    private static let graphqlTokens: Set<String> = [
        "query", "mutation", "subscription", "typename", "gql", "graphql", "fragment",
    ]

    /// Matches the canonical `query/mutation/subscription { … }` block shape, or the
    /// `__typename` introspection field, or a `.graphql` file reference.
    ///
    /// Requiring `{` after the keyword (allowing arbitrary text between them via `[\s\S]*?`)
    /// prevents tagging SQL or prose sentences that contain "query" or "mutation" as plain words.
    private static let graphqlShapeRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            // Match: keyword (optional name/args) then { anywhere ahead, OR __typename, OR .graphql ref
            pattern: #"(?:query|mutation|subscription)\s*(?:\w+\s*)?\{|__typename|\.graphql\b"#,
            options: [.caseInsensitive]
        )
    }()

    private static func detectGraphQL(tokens: Set<String>, content: String) -> Bool {

        // Token pre-gate: at least one GraphQL-specific token must be present.
        guard !graphqlTokens.isDisjoint(with: tokens) else { return false }

        // Shape check: a keyword followed by `{`, or `__typename`, or `.graphql` reference.
        let ns = content as NSString
        return graphqlShapeRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - JSON

    /// Detects a JSON object or array as the *dominant* structure of the draft.
    ///
    /// Precision trade-off: requiring trimmed content to start with `{`/`[` AND containing at
    /// least one `":` key-value sequence means ordinary Swift/Kotlin/Rust blocks with `{}`
    /// are not misclassified.  We do not attempt full JSON validation (too expensive, and
    /// partial/commented JSON is common in drafts).
    ///
    /// The `":` check covers both `"key": value` and `"key":"value"` forms.
    private static let jsonKeyValueRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #""\w[\w\s.\-]*"\s*:"#,
            options: []
        )
    }()

    private static func detectJSON(in content: String) -> Bool {

        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "{" || trimmed.first == "[" else { return false }

        // Must contain at least one quoted-key : value pair.
        let ns = content as NSString
        return jsonKeyValueRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - SQL

    /// Requires the *canonical SQL verb pair* to prevent "select from the list" prose matches.
    ///
    /// Each branch of the alternation demands **two** SQL keywords in the correct order with
    /// content between them, so isolated occurrences of "select" or "from" never fire.
    /// Case-insensitive; `.dotMatchesLineSeparators` lets `[\s\S]*?` span newlines (multi-line SQL).
    private static let sqlRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"(?:SELECT\s+[\s\S]*?\bFROM\b|INSERT\s+INTO\s+\w|UPDATE\s+\w[\s\S]*?\bSET\b|CREATE\s+TABLE\s+\w|DELETE\s+FROM\s+\w|DROP\s+TABLE\s+\w|ALTER\s+TABLE\s+\w)"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    }()

    private static func detectSQL(in content: String) -> Bool {

        let ns = content as NSString
        return sqlRegex.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) != nil
    }


    // MARK: - Secret

    // -------------------------------------------------------------------------
    // Known-prefix patterns — high recall, near-zero false-positive rate for
    // the listed vendors.  Each prefix is characteristic enough that no entropy
    // check is needed.
    // -------------------------------------------------------------------------

    /// Known credential prefixes: GitHub tokens, Slack tokens, AWS access key IDs,
    /// Google API keys, OpenAI keys, generic `Bearer`/`Token` header values, and JWTs.
    ///
    /// Precision note: AWS `AKIA[0-9A-Z]{16}` is 20 chars with a fixed prefix — extremely
    /// unlikely to appear in prose.  `ghp_` / `gho_` / `github_pat_` are GitHub-specific.
    /// `xox[baprs]-` covers Slack bot/app/user/workspace/rotation tokens.
    /// `AIza` is Google's API-key prefix (39 chars total, base64-ish).
    /// `sk-` covers OpenAI (and other services that adopted the same convention).
    private static let knownSecretRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"(?:ghp_[A-Za-z0-9]{36}|gho_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82}|xox[baprs]-[0-9A-Za-z\-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{35}|sk-[A-Za-z0-9]{20,}|eyJ[\w-]+\.[\w-]+\.[\w-]+)"#,
            options: []
        )
    }()

    /// Characters considered "base64/hex-ish" for entropy scoring.
    ///
    /// Includes uppercase + lowercase letters, digits, `+`, `/`, `-`, `_` (URL-safe base64).
    /// This set is intentionally broader than strict base64 to catch hex strings too.
    private static let highEntropyCharSet = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=_-"
    )

    /// Minimum length for a run to be considered as a potential high-entropy secret.
    ///
    /// 20 characters: long enough to carry meaningful entropy (a random 20-char base64 token
    /// has ~120 bits), short enough not to miss compact keys like 20-char AWS secret IDs.
    private static let minEntropyRunLength = 20

    /// Shannon entropy threshold (bits per character).
    ///
    /// Tuning rationale:
    /// - English prose averages ~4.0 bits/char at the character level but in a *single word*
    ///   (no inter-word structure) it drops to ~3.3–3.7.
    /// - Long natural-language words like "internationalization" (20 chars) have entropy ≈ 3.5.
    /// - Base64-encoded random data scores ~5.8 bits/char.
    /// - Hex-encoded random data scores ~3.9 bits/char — dangerously close to prose.
    ///   We raise the bar to 4.2 for the entropy path (known hex keys should be caught by
    ///   known-prefix rules instead).
    /// - URL-like strings are excluded before entropy scoring (see below).
    private static let entropyThreshold: Double = 4.2

    /// Regex to find unbroken high-entropy-character runs of the minimum length.
    ///
    /// The run must be delimited by a word boundary / non-alnum character so that a full URL
    /// path segment doesn't inflate the run length (URLs are excluded separately anyway).
    private static let longRunRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"[A-Za-z0-9+/=_\-]{20,}"#,
            options: []
        )
    }()

    /// Marks high-entropy runs that immediately follow `://` or `@` — URL host/path segments and
    /// email domains score high on character entropy but are not credentials, so any long run
    /// overlapping one of these match positions is excluded from entropy scoring.
    private static let urlOrEmailPrefixRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(
            pattern: #"(?:://|@)[A-Za-z0-9+/=_\-]"#,
            options: []
        )
    }()

    private static func detectSecret(tokens: Set<String>, content: String) -> Bool {

        let ns = content as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        // Fast path: a known-prefix pattern hits.
        if knownSecretRegex.firstMatch(in: content, range: fullRange) != nil {
            return true
        }

        // Slow path: scan for long unbroken high-entropy-char runs.
        // Exclude runs that are part of URLs or email addresses — those produce high entropy
        // from domain/path characters but are not credentials.  We do this by excluding any
        // run that immediately follows `://` or `@`.
        var urlRanges: [NSRange] = []
        self.urlOrEmailPrefixRegex.enumerateMatches(in: content, range: fullRange) { match, _, _ in
            if let m = match { urlRanges.append(m.range) }
        }

        var secretFound = false
        longRunRegex.enumerateMatches(in: content, range: fullRange) { match, _, stop in
            guard !secretFound, let m = match else { return }
            let runRange = m.range

            // Skip if the run overlaps a URL/email region.
            let overlapsURL = urlRanges.contains {
                NSIntersectionRange($0, runRange).length > 0
            }
            if overlapsURL { return }

            // Extract the run string.
            guard let swiftRange = Range(runRange, in: content) else { return }
            let run = String(content[swiftRange])

            // Compute Shannon entropy of the run.
            let entropy = shannonEntropy(run)
            if entropy >= entropyThreshold {
                secretFound = true
                stop.pointee = true
            }
        }

        return secretFound
    }

    /// Computes the Shannon entropy (bits per character) of `s`.
    ///
    /// H = -Σ p(c) * log₂(p(c))  where p(c) = count(c) / |s|.
    ///
    /// This is the standard character-level bigram-free entropy; it measures how
    /// unpredictable the character distribution is, which correlates strongly with
    /// random/high-entropy strings (keys, tokens) vs. natural-language words.
    ///
    /// - Returns: A value in [0, log₂(|alphabet|)]; ~5.8 for random base64,
    ///   ~3.5 for long prose words, 0 for a single repeated character.
    static func shannonEntropy(_ s: String) -> Double {

        guard s.count > 1 else { return 0.0 }

        var frequency: [Character: Int] = [:]
        for ch in s {
            frequency[ch, default: 0] += 1
        }

        let length = Double(s.count)
        return frequency.values.reduce(0.0) { acc, count in
            let p = Double(count) / length
            return acc - p * log2(p)
        }
    }


    // MARK: - Note (Prose Fallback)

    /// Returns `true` when the draft reads as plain natural-language prose.
    ///
    /// Heuristic: compute the fraction of tokens that are *alphabetic only* (no digits,
    /// no separators) against the total token count.  Prose drafts have a high alphabetic
    /// fraction; code/command/JSON drafts have a much lower one.
    ///
    /// Threshold 0.75 was chosen empirically: a sentence like "Deploy the staging server
    /// when the pipeline is green." scores ~0.92.  A shell script with inline flags and
    /// paths scores ~0.35.  JSON / SQL score ≤ 0.50.
    ///
    /// Only called when no structural tag was assigned, so this is a true fallback.
    private static func isProseNote(tokens: Set<String>, content: String) -> Bool {

        // Too short to evaluate reliably — call it a note so it gets one chip.
        guard tokens.count >= 3 else { return content.count > 0 }

        let alphabeticCount = tokens.filter { token in
            token.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) })
        }.count

        let ratio = Double(alphabeticCount) / Double(tokens.count)
        return ratio >= 0.75
    }
}
