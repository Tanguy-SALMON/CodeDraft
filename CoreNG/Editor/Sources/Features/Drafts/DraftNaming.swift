import Foundation

/// Content → Unix-slug naming for untitled scratch drafts.
///
/// Pure, deterministic, Foundation-only. Mirrors the behavior CodeDraft used for
/// auto-named drafts: take the first meaningful line, lowercase it, collapse anything
/// that isn't a letter/number into single hyphens, and cap the length.
public enum DraftNaming {

    /// Maximum slug length (characters), before the disambiguating suffix is added.
    static let maxLength = 48

    /// Derive a filesystem-safe slug from arbitrary document content.
    ///
    /// - Returns: a slug like `parse-csv-rows`, or `untitled` when the content has no
    ///   usable characters.
    public static func slug(fromContent content: String) -> String {
        // First non-blank line is the strongest title signal (a heading, a function name…).
        let firstLine = content
            .split(whereSeparator: \.isNewline)
            .first(where: { $0.contains(where: { !$0.isWhitespace }) })
            .map(String.init) ?? ""

        return slugify(firstLine)
    }

    /// Lowercase, hyphenate, collapse, trim, and cap an arbitrary string.
    static func slugify(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(min(raw.count, maxLength))

        var lastWasHyphen = false
        for scalar in raw.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen {
                out.append("-")
                lastWasHyphen = true
            }
            if out.count >= maxLength { break }
        }

        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "untitled" : trimmed
    }
}
