import Foundation

/// Maps file types to the command that runs them, and sniffs shebangs.
///
/// Interpreters are referenced by bare name (`python3`, `node`, …) and resolved
/// through the user's login-shell PATH at runtime — never hardcoded to a
/// package-manager prefix — so Homebrew, pyenv, nvm, asdf, etc. all work.
public enum NGScriptCatalog {

    /// Extension (lowercased, no dot) → command template using `$FILE`.
    public static let commandsByExtension: [String: String] = [
        "py":      "python3 $FILE",
        "sh":      "bash $FILE",
        "bash":    "bash $FILE",
        "zsh":     "zsh $FILE",
        "command": "zsh $FILE",
        "js":      "node $FILE",
        "mjs":     "node $FILE",
        "cjs":     "node $FILE",
        "ts":      "npx -y tsx $FILE",
        "rb":      "ruby $FILE",
        "pl":      "perl $FILE",
        "php":     "php $FILE",
        "lua":     "lua $FILE",
        "swift":   "swift $FILE",
        "r":       "Rscript $FILE",
        "go":      "go run $FILE",
    ]

    /// Syntax display name → run command template using `$FILE`.
    /// Lets an extension-less draft run when its language is detected.
    public static let commandsBySyntaxName: [String: String] = [
        "Python":       "python3 $FILE",
        "Shell Script": "bash $FILE",
        "JavaScript":   "node $FILE",
        "TypeScript":   "npx -y tsx $FILE",
        "Perl":         "perl $FILE",
        "PHP":          "php $FILE",
        "Lua":          "lua $FILE",
        "Swift":        "swift $FILE",
        "R":            "Rscript $FILE",
        "Go":           "go run $FILE",
    ]

    /// Returns the run command for a file extension, or `nil` for unknown types.
    /// - Parameter ext: The file extension, with or without a leading dot; case-insensitive.
    public static func command(forExtension ext: String) -> String? {
        let key = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
        return commandsByExtension[key.lowercased()]
    }

    /// Returns the run command for a detected syntax display name, or `nil`.
    public static func command(forSyntaxName name: String?) -> String? {
        guard let name else { return nil }
        return commandsBySyntaxName[name]
    }

    /// Returns `true` when the first line starts with `#!`.
    /// Leading whitespace is tolerated; empty or non-`#!` lines return `false`.
    public static func hasShebang(_ firstLine: String?) -> Bool {
        guard let line = firstLine else { return false }
        return line.trimmingCharacters(in: .whitespaces).hasPrefix("#!")
    }
}
