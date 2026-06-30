import Foundation

/// Content → Unix-slug naming for untitled scratch drafts.
///
/// Pure, deterministic, Foundation-only. Mirrors the v1 CodeDraft behavior:
/// take the first meaningful line (skipping shebangs), lowercase it, keep only
/// ASCII `[a-z0-9]`, collapse everything else to single hyphens, trim, and cap.
public enum DraftNaming {

    /// Maximum slug length (characters), before the disambiguating suffix is added.
    /// Aligned with v1's default of 60.
    static let maxLength = 60

    /// Derive a filesystem-safe slug from arbitrary document content.
    ///
    /// - A leading shebang line (`#!…`) is skipped when it is the first non-blank line.
    /// - Leading blank / whitespace-only lines are skipped.
    /// - The result is truncated to `maxLength` on a `-` boundary (no mid-word cuts).
    /// - Returns `"untitled"` when nothing usable remains.
    public static func slug(fromContent content: String) -> String {
        guard let sourceLine = firstMeaningfulLine(in: content) else {
            return "untitled"
        }

        // Clamp source to 100 chars before slugifying, matching v1's behaviour.
        let prefix = String(sourceLine.prefix(100))

        let raw = slugify(prefix)
        guard !raw.isEmpty else { return "untitled" }

        let truncated = truncate(raw, to: maxLength)
        return truncated.isEmpty ? "untitled" : truncated
    }

    // MARK: - Private Helpers

    /// Returns the first non-blank, non-shebang line from `content`.
    ///
    /// Iterates lines in order:
    /// 1. Skips blank / whitespace-only lines.
    /// 2. If the very first non-blank line starts with `#!`, skips it as a shebang.
    /// 3. Returns the first remaining non-empty line.
    private static func firstMeaningfulLine(in content: String) -> String? {
        var isFirstNonBlank = true

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Skip a shebang only when it is the very first non-blank line.
            if isFirstNonBlank {
                isFirstNonBlank = false
                if trimmed.hasPrefix("#!") { continue }
            }

            return trimmed
        }
        return nil
    }

    /// Single-pass slugifier: lowercase, keep ASCII `[a-z0-9]`, collapse everything
    /// else to `-`, trim leading/trailing `-`.
    ///
    /// Uses explicit Unicode scalar value ranges (0x61–0x7A for a–z, 0x30–0x39 for 0–9)
    /// so that non-ASCII Unicode letters are treated as separators, not kept verbatim.
    /// This matches v1's ASCII-only policy.
    static func slugify(_ raw: String) -> String {
        var result: [Character] = []
        result.reserveCapacity(min(raw.unicodeScalars.count, maxLength))
        // Starting as true prevents a leading `-`.
        var lastWasSeparator = true

        for scalar in raw.lowercased().unicodeScalars {
            let v = scalar.value
            let keep = (v >= 0x61 && v <= 0x7A)  // a–z
                    || (v >= 0x30 && v <= 0x39)   // 0–9

            if keep {
                result.append(Character(scalar))
                lastWasSeparator = false
            } else if !lastWasSeparator {
                result.append("-")
                lastWasSeparator = true
            }
        }

        // Trim trailing `-` (leading is already prevented above).
        while result.last == "-" { result.removeLast() }

        let out = String(result)
        return out.isEmpty ? "untitled" : out
    }

    /// Truncates `slug` to at most `maxLength` characters, cutting on a `-` boundary.
    ///
    /// If the hard cut at `maxLength` lands mid-word, trims back to the last `-`
    /// (keeping the hard cut only when no `-` exists before the cut point).
    /// Always strips a trailing `-`.
    static func truncate(_ slug: String, to maxLength: Int) -> String {
        guard slug.count > maxLength else { return slug }

        let cutIndex = slug.index(slug.startIndex, offsetBy: maxLength)
        var cut = String(slug[..<cutIndex])

        // If the character right after the cut is not `-`, we sliced mid-word.
        if slug[cutIndex] != "-" {
            if let lastDash = cut.lastIndex(of: "-") {
                let candidate = String(cut[..<lastDash])
                if !candidate.isEmpty {
                    cut = candidate
                }
            }
        }

        while cut.last == "-" { cut.removeLast() }
        return cut
    }
}
