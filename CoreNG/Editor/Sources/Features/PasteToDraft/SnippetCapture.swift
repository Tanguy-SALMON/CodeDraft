import Foundation

/// The result of a positive snippet-capture decision.
public struct SnippetCapture: Equatable {
    /// The filesystem-safe slug derived from the snippet content.
    public let slug: String
    /// The detected language display name, or `nil` if the language was not recognized.
    public let language: String?

    public init(slug: String, language: String?) {
        self.slug = slug
        self.language = language
    }
}

/// Pure decision logic for the Paste-to-Draft capture gate.
///
/// Given the document's existing text and the text being inserted, decides whether
/// this edit qualifies as a snippet capture (large paste into an empty/whitespace
/// untitled scratch). If it does, returns a `SnippetCapture`; otherwise `nil`.
///
/// This type is deliberately free of all side effects so it can be unit-tested
/// without touching any HostKit seam.
public enum SnippetCaptureDecision {

    /// Minimum character count for a single-line insertion to be treated as a snippet.
    public static let minLength = 40

    /// Decides whether the given insertion into `existingText` qualifies as a snippet capture.
    ///
    /// A capture fires when ALL of the following hold:
    /// - The document is an untitled scratch (no saved URL — caller's responsibility to check).
    /// - `existingText` is empty or contains only whitespace (the document is blank).
    /// - The inserted text is ≥ `minLength` characters OR is multi-line.
    ///
    /// - Parameters:
    ///   - existingText: The full text of the document *before* this insert.
    ///   - insertedText: The text that is being inserted.
    /// - Returns: A `SnippetCapture` on a positive decision, `nil` otherwise.
    public static func decide(existingText: String, insertedText: String) -> SnippetCapture? {
        // Gate 1: document must be blank (empty or whitespace only).
        guard existingText.allSatisfy(\.isWhitespace) else { return nil }

        // Gate 2: the inserted text must be snippet-sized (≥40 chars or multi-line).
        let isLarge = insertedText.count >= minLength
        let isMultiLine = insertedText.contains { $0.isNewline }
        guard isLarge || isMultiLine else { return nil }

        // Positive: classify the language and derive a slug.
        let language = DraftLanguageGuesser.guess(content: insertedText)
        let slug = DraftNaming.slug(fromContent: insertedText)
        return SnippetCapture(slug: slug, language: language)
    }
}
