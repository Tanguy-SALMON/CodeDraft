import Foundation

// MARK: - FormatterStrategy

/// The formatting strategy chosen for a given file extension / syntax name.
public enum FormatterStrategy: Sendable, Equatable {
    /// Use Foundation's XMLParser to pretty-print (no external tool required).
    case nativeXML
    /// Use JSONSerialization to round-trip through pretty-printed JSON (no external tool required).
    case nativeJSON
    /// Spawn `prettier` via the shell (resolves binary via `$SHELL -ilc 'command -v prettier'`).
    case prettier(args: [String])
    /// Spawn `clang-format` (C, C++, ObjC, Java).
    case clangFormat
    /// Spawn `php-cs-fixer fix --using-cache=no --rules=@PSR12 --quiet`.
    case phpCsFixer
    /// No known formatter for this language. The feature will show a banner rather than silently no-op.
    case unsupported(reason: String)
}

// MARK: - ReformatRouter

/// Pure routing function: (extension, syntaxName) → FormatterStrategy.
/// No side effects, no I/O — safe to call from tests without any file system.
public enum ReformatRouter {

    /// Determine the formatter strategy for the given file URL and optional syntax name.
    /// - Parameters:
    ///   - url: The file URL (used for its `pathExtension`). May be nil for untitled scratches.
    ///   - syntaxName: The editor's current syntax label (e.g. "JavaScript"). May be nil.
    /// - Returns: The matching `FormatterStrategy`.
    public static func strategy(for url: URL?, syntaxName: String?) -> FormatterStrategy {
        let ext = url?.pathExtension.lowercased() ?? ""
        let syntax = syntaxName?.lowercased() ?? ""
        return route(ext: ext, syntax: syntax)
    }

    // MARK: - Internal routing table

    static func route(ext: String, syntax: String) -> FormatterStrategy {
        // XML — native Foundation
        if ext == "xml" || ext == "xhtml" || ext == "plist" || ext == "svg"
            || syntax == "xml" || syntax == "xhtml" || syntax == "svg" {
            return .nativeXML
        }
        // JSON — native Foundation
        if ext == "json" || ext == "jsonc" || syntax == "json" {
            return .nativeJSON
        }
        // TypeScript / TSX → prettier
        if ext == "ts" || ext == "tsx" || syntax == "typescript" {
            return .prettier(args: ["--parser", "typescript"])
        }
        // JavaScript / JSX → prettier
        if ext == "js" || ext == "jsx" || ext == "mjs" || ext == "cjs"
            || syntax == "javascript" {
            return .prettier(args: ["--parser", "babel"])
        }
        // HTML → prettier
        if ext == "html" || ext == "htm" || syntax == "html" {
            return .prettier(args: ["--parser", "html"])
        }
        // CSS / SCSS / Less → prettier
        if ext == "css" || syntax == "css" {
            return .prettier(args: ["--parser", "css"])
        }
        if ext == "scss" || syntax == "scss" {
            return .prettier(args: ["--parser", "scss"])
        }
        if ext == "less" || syntax == "less" {
            return .prettier(args: ["--parser", "less"])
        }
        // Markdown → prettier
        if ext == "md" || ext == "markdown" || syntax == "markdown" {
            return .prettier(args: ["--parser", "markdown"])
        }
        // YAML → prettier
        if ext == "yaml" || ext == "yml" || syntax == "yaml" {
            return .prettier(args: ["--parser", "yaml"])
        }
        // GraphQL → prettier
        if ext == "graphql" || ext == "gql" || syntax == "graphql" {
            return .prettier(args: ["--parser", "graphql"])
        }
        // C / C++ / ObjC → clang-format
        if ext == "c" || ext == "h" || ext == "cpp" || ext == "cc" || ext == "cxx"
            || ext == "hpp" || ext == "hxx" || ext == "m" || ext == "mm"
            || syntax == "c" || syntax == "c++" || syntax == "objective-c" || syntax == "objective-c++" {
            return .clangFormat
        }
        // PHP → php-cs-fixer
        if ext == "php" || syntax == "php" {
            return .phpCsFixer
        }

        let label = ext.isEmpty ? (syntax.isEmpty ? "plain text" : syntax) : ext
        return .unsupported(reason: "No formatter is configured for \(label). Add a strategy in ReformatRouter.")
    }
}
