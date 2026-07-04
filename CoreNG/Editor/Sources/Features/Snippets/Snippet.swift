import Foundation
import HostKit

/// A user-defined text template inserted at the caret, replacing the selection if any.
/// Ported from v1's `Snippet`/`SnippetManager` (the command-snippets system, not the
/// file-drop templates).
public struct Snippet: Equatable, Identifiable, Codable, Sendable {

    public let id: UUID
    public var name: String
    public var scope: String?
    public var format: String
    public var shortcutKey: String?
    public var shortcutModifiers: Int?

    public init(id: UUID = UUID(), name: String, scope: String? = nil, format: String = "",
                shortcutKey: String? = nil, shortcutModifiers: Int? = nil) {
        self.id = id
        self.name = name
        self.scope = scope
        self.format = format
        self.shortcutKey = shortcutKey
        self.shortcutModifiers = shortcutModifiers
    }

    public var shortcut: KeyShortcut? {
        guard let shortcutKey else { return nil }
        return KeyShortcut(key: shortcutKey, modifiers: shortcutModifiers ?? 0)
    }
}

extension Snippet {

    /// Placeholder tokens recognized inside `format`, matching v1's `<<<NAME>>>` convention.
    enum Token {
        static let selection = "<<<SELECTION>>>"
        static let cursor = "<<<CURSOR>>>"
    }

    /// Expands the template for one insertion point.
    ///
    /// - Parameters:
    ///   - selectedText: the text currently selected at this caret (empty if none).
    ///   - indent: leading whitespace of the line the caret sits on. Re-applied after every
    ///     embedded newline in the template so multi-line snippet bodies stay aligned with
    ///     the insertion point, mirroring v1's `\R` reindent pass.
    /// - Returns: the text to insert, and the UTF-8 byte offsets (relative to that text, in
    ///   source order) of every `<<<CURSOR>>>` placeholder — each becomes its own caret.
    func expansion(selectedText: String, indent: String) -> (text: String, caretOffsets: [Int]) {
        var body = self.format
        if !indent.isEmpty {
            body = body.split(separator: "\n", omittingEmptySubsequences: false).joined(separator: "\n" + indent)
        }
        body = body.replacingOccurrences(of: Token.selection, with: selectedText)

        var text = ""
        var caretOffsets: [Int] = []
        var remainder = Substring(body)
        while let range = remainder.range(of: Token.cursor) {
            text += remainder[remainder.startIndex..<range.lowerBound]
            caretOffsets.append(text.utf8.count)
            remainder = remainder[range.upperBound...]
        }
        text += remainder

        return (text, caretOffsets)
    }
}
