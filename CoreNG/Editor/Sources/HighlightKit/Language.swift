/// Supported language identifiers. Each maps to a `Highlighter` in `makeHighlighter`.
/// Languages without a dedicated lexer reuse `.c` (curly-brace family: strings, `//`,
/// `/* */`, numbers) or `.generic` (baseline: strings, `#`/`//` comments, numbers) while
/// still carrying their own display name via the `Language.all` entry.
public enum LanguageID: String, Sendable, CaseIterable {
    case swift
    case json
    case python
    case c
    case cpp
    case objc
    case markdown
    case shell
    case config
    case css
    case markup
    case yaml
    case sql
    case generic
}

/// Metadata about a language plus its file-extension set.
public struct Language: Sendable {
    public let id: LanguageID
    public let name: String
    public let extensions: Set<String>

    public static let all: [Language] = [
        // Dedicated lexers
        Language(id: .swift,   name: "Swift",        extensions: ["swift"]),
        Language(id: .json,    name: "JSON",         extensions: ["json", "jsonc", "json5"]),
        Language(id: .python,  name: "Python",       extensions: ["py", "pyw", "pyi"]),
        Language(id: .c,       name: "C",            extensions: ["c", "h"]),
        Language(id: .cpp,     name: "C++",          extensions: ["cpp", "cxx", "cc", "hpp", "hxx", "hh"]),
        Language(id: .objc,    name: "Objective-C",  extensions: ["m", "mm"]),

        // Curly-brace family — reuse CLexer (strings, // and /* */ comments, numbers).
        Language(id: .c,       name: "JavaScript",   extensions: ["js", "mjs", "cjs", "jsx"]),
        Language(id: .c,       name: "TypeScript",   extensions: ["ts", "tsx", "mts", "cts"]),
        Language(id: .c,       name: "Go",           extensions: ["go"]),
        Language(id: .c,       name: "Rust",         extensions: ["rs"]),
        Language(id: .c,       name: "Java",         extensions: ["java"]),
        Language(id: .c,       name: "Kotlin",       extensions: ["kt", "kts"]),
        Language(id: .c,       name: "C#",           extensions: ["cs"]),
        Language(id: .c,       name: "PHP",          extensions: ["php", "phtml"]),
        Language(id: .c,       name: "Scala",        extensions: ["scala", "sc"]),
        Language(id: .c,       name: "Dart",         extensions: ["dart"]),

        // Dedicated light lexers for the shell / config / markup / data families.
        Language(id: .shell,   name: "Shell Script", extensions: ["sh", "bash", "zsh", "fish", "ksh", "ash", "command", "zshrc", "bashrc"]),
        Language(id: .yaml,    name: "YAML",         extensions: ["yaml", "yml"]),
        Language(id: .config,  name: "TOML",         extensions: ["toml"]),
        Language(id: .config,  name: "INI",          extensions: ["ini", "conf", "cfg", "cnf", "properties", "desktop", "service", "prefs"]),
        Language(id: .config,  name: "Config",       extensions: ["env", "nginx", "htaccess", "http", "list", "repo"]),
        Language(id: .markup,  name: "HTML",         extensions: ["html", "htm", "xhtml", "vue", "svelte", "astro", "hbs", "ejs", "twig"]),
        Language(id: .markup,  name: "XML",          extensions: ["xml", "plist", "svg", "storyboard", "xib", "xsd", "xsl", "xslt", "rss", "atom", "xaml", "resx", "csproj", "wsdl"]),
        Language(id: .css,     name: "CSS",          extensions: ["css", "scss", "sass", "less", "styl", "pcss"]),
        Language(id: .sql,     name: "SQL",          extensions: ["sql", "ddl", "dml", "psql", "mysql"]),
        Language(id: .markdown, name: "Markdown",    extensions: ["md", "markdown", "mdown", "mkd", "mdx"]),

        // Baseline GenericLexer (strings, #/// comments, numbers) for the rest.
        Language(id: .generic, name: "Ruby",         extensions: ["rb", "rake", "gemspec"]),
        Language(id: .generic, name: "Perl",         extensions: ["pl", "pm"]),
        Language(id: .generic, name: "GraphQL",      extensions: ["graphql", "gql"]),
        Language(id: .generic, name: "Lua",          extensions: ["lua"]),
        Language(id: .generic, name: "R",            extensions: ["r"]),
        Language(id: .generic, name: "Makefile",     extensions: ["mk", "make"]),
        Language(id: .generic, name: "Plain Text",   extensions: []),
    ]

    // MARK: — Lookup helpers

    public static func forFileName(_ name: String) -> Language? {
        // Extension-less files with well-known names.
        switch name.lowercased() {
        case "makefile", "gnumakefile", "bsdmakefile":     return named("Makefile")
        case "dockerfile", "containerfile":                return named("Shell Script")
        case "gemfile", "rakefile", "podfile", "brewfile", "fastfile", "guardfile", "capfile":
            return named("Ruby")
        // Shell rc / profile / history / login files.
        case ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".zsh_history", ".zaliases",
             ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".bash_history",
             ".bash_aliases", ".aliases", ".functions", ".profile", ".kshrc", ".cshrc", ".login",
             ".xprofile", ".xinitrc", ".pam_environment", ".histfile":
            return named("Shell Script")
        // Version-control / tooling dotfiles + server configs (INI/Config family).
        case ".gitignore", ".gitconfig", ".gitattributes", ".gitmodules", ".editorconfig",
             ".env", ".npmrc", ".yarnrc", ".curlrc", ".wgetrc", ".netrc", ".inputrc",
             ".dockerignore", ".npmignore", ".eslintignore", ".prettierignore",
             "nginx.conf", "httpd.conf", "apache2.conf", ".htaccess", "my.cnf", "mysql.cnf",
             "hosts", "known_hosts", "authorized_keys", "crontab", "fstab", "sshd_config":
            return named("INI")
        default: break
        }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = String(name[name.index(after: dot)...]).lowercased()
        return forExtension(ext)
    }

    public static func forExtension(_ ext: String) -> Language? {
        let lower = ext.lowercased()
        return all.first { $0.extensions.contains(lower) }
    }

    /// Resolve a language from a shebang line (e.g. `#!/usr/bin/env python3`) — used for
    /// extension-less files and drafts. Returns nil when the line isn't a shebang.
    public static func forShebang(_ firstLine: String) -> Language? {
        guard firstLine.hasPrefix("#!") else { return nil }
        let lower = firstLine.lowercased()
        func has(_ s: String) -> Bool { lower.contains(s) }
        if has("python") { return named("Python") }
        if has("node")   { return named("JavaScript") }
        if has("ruby")   { return named("Ruby") }
        if has("perl")   { return named("Perl") }
        if has("php")    { return named("PHP") }
        if has("bash") || has("/sh") || has("zsh") || has("/dash") { return named("Shell Script") }
        if has("osascript") { return named("Plain Text") }
        return nil
    }

    /// First registered language with the given display name.
    public static func named(_ name: String) -> Language? {
        all.first { $0.name == name }
    }
}
