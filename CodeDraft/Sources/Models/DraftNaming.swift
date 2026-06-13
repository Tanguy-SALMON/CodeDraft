//
//  DraftNaming.swift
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

/// Derives Unix-friendly slug names for untitled drafts from their content.
enum DraftNaming {

    // MARK: Public API

    /// Builds a filesystem-friendly slug from the first meaningful line of `content`.
    ///
    /// - A leading shebang line (`#!…`) is skipped when it is the first non-blank line.
    /// - Leading blank / whitespace-only lines are skipped.
    /// - Up to the first 100 characters of the first remaining non-empty line are used.
    /// - The text is lowercased; any character outside `[a-z0-9]` becomes a separator;
    ///   consecutive separators collapse to a single `-`; leading/trailing `-` are trimmed.
    /// - The result is truncated to `maxLength` on a `-` boundary (trailing partial segments
    ///   are dropped). A trailing `-` is trimmed.
    /// - Returns `"untitled"` when nothing usable remains.
    ///
    /// - Parameters:
    ///   - content: Raw text content of the draft.
    ///   - maxLength: Maximum character length of the returned slug (default 60).
    /// - Returns: A lowercase, hyphen-separated slug, or `"untitled"`.
    static func slug(fromContent content: String, maxLength: Int = 60) -> String {
        guard let sourceLine = firstMeaningfulLine(in: content) else {
            return "untitled"
        }

        // Step 1: clamp source to 100 chars before slugifying.
        let prefix = String(sourceLine.prefix(100))

        // Step 2: single-pass slugify — iterate Unicode scalars, keep a–z / 0–9,
        // map everything else to a separator, collapse consecutive separators.
        let raw = slugify(prefix)

        if raw.isEmpty { return "untitled" }

        // Step 3: truncate to maxLength, trimming on a `-` boundary.
        let truncated = truncate(raw, to: maxLength)

        return truncated.isEmpty ? "untitled" : truncated
    }


    // MARK: Private Helpers

    /// Returns the first non-empty, non-shebang line from `content`.
    ///
    /// Iterates lines in order:
    /// 1. Skips blank / whitespace-only lines.
    /// 2. If the very first non-blank line starts with `#!` (after trimming leading whitespace),
    ///    that line is skipped as a shebang.
    /// 3. Returns the first subsequent non-empty line.
    private static func firstMeaningfulLine(in content: String) -> String? {
        var shebanSkipped = false
        var shebanConsidered = false   // true once we've seen the first non-blank line

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // First non-blank line: check for shebang.
            if !shebanConsidered {
                shebanConsidered = true
                if trimmed.hasPrefix("#!") {
                    shebanSkipped = true
                    continue   // skip the shebang line itself
                }
            }

            // If we already skipped a shebang, this is the next non-blank line — use it.
            // If there was no shebang, we already returned above (shebanConsidered == true
            // but we didn't `continue`, so fall through to return).
            _ = shebanSkipped   // suppresses "never read" warning
            return trimmed
        }
        return nil
    }

    /// Single-pass slugifier: lowercase, keep `[a-z0-9]`, collapse everything else to `-`,
    /// trim leading/trailing `-`.
    private static func slugify(_ text: String) -> String {
        var result: [Character] = []
        result.reserveCapacity(text.unicodeScalars.count)
        var lastWasSeparator = true   // treat start as separator to avoid leading `-`

        for scalar in text.lowercased().unicodeScalars {
            let value = scalar.value
            let isKeep = (value >= 0x61 && value <= 0x7A)   // a–z
                      || (value >= 0x30 && value <= 0x39)   // 0–9

            if isKeep {
                result.append(Character(scalar))
                lastWasSeparator = false
            } else if !lastWasSeparator {
                result.append("-")
                lastWasSeparator = true
            }
            // else: consecutive separator — skip
        }

        // Trim trailing `-` (leading is already prevented by `lastWasSeparator = true` at start).
        while result.last == "-" { result.removeLast() }

        return String(result)
    }

    /// Truncates `slug` to at most `maxLength` characters, cutting on a `-` boundary.
    ///
    /// If `slug` fits within `maxLength`, returns it unchanged.
    /// If a hard cut at `maxLength` lands mid-segment, trims back to the last `-`
    /// (but never returns empty; keeps the hard-cut result if no `-` is found).
    /// Always trims a trailing `-`.
    private static func truncate(_ slug: String, to maxLength: Int) -> String {
        guard slug.count > maxLength else { return slug }

        // Hard cut at maxLength.
        let cutIndex = slug.index(slug.startIndex, offsetBy: maxLength)
        var cut = String(slug[..<cutIndex])

        // If the character immediately after the cut boundary is not `-`, we sliced
        // mid-word — trim back to the last `-`.
        if slug[cutIndex] != "-" {
            if let lastDash = cut.lastIndex(of: "-") {
                let candidate = String(cut[..<lastDash])
                if !candidate.isEmpty {
                    cut = candidate
                }
                // else: no safe trim point — keep the hard cut
            }
            // else: no `-` in the cut at all — keep the hard cut
        }

        // Trim any trailing `-`.
        while cut.last == "-" { cut.removeLast() }

        return cut
    }
}
