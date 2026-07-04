// HighlightKit language registry — clean-room, model-free syntax highlighting.
//
// Everything is inline Swift data (no bundled grammar/`.cotsyntax`/tree-sitter files, no
// downloads, no network): as of 2026-07-04, **79 languages across 306 file extensions**,
// 12 dedicated lexers (Lexer.swift) + 15 curly-brace keyword sets (`braceKeywords`, Lexer.swift).
// Lexers scan raw UTF-8 bytes on the visible region only, so colour keeps up with typing and
// scales to gigabyte files. Keyword lists are facts from each language's own spec — nothing copied.
//
// ── How to add a language ─────────────────────────────────────────────────────────────────
//  1. Baseline colour (strings/comments/numbers): add ONE row to `Language.all` below, routed to
//     the closest lexer id — `.c` for `//`+`{}` languages, `.generic` for `#`/`//` languages,
//     or a light lexer (`.shell`/`.config`/`.markup`/`.css`/`.sql`/`.yaml`/`.markdown`/`.json`).
//     Add its extensions; optionally a shebang in `forShebang` and a special filename in `forFileName`.
//  2. Real keyword colour (curly-brace languages only): add a `Name: Set<String>` entry to
//     `braceKeywords` in Lexer.swift keyed by the exact display name — the factory injects it, no
//     new `LanguageID` case needed.
//  3. A full token model: write a dedicated `…Lexer: Highlighter` and wire a `LanguageID` case.
// Lock any addition with a test in `Tests/HighlightKitTests/LanguageWideningTests.swift`.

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
        // ── Dedicated lexers (full keyword/token models) ──────────────────────────────
        Language(id: .swift,   name: "Swift",        extensions: ["swift"]),
        Language(id: .json,    name: "JSON",         extensions: ["json", "jsonc", "json5", "geojson", "topojson", "webmanifest", "avsc", "arb", "har", "map", "ipynb"]),
        Language(id: .python,  name: "Python",       extensions: ["py", "pyw", "pyi", "pyx", "pxd", "sage", "gyp", "gypi"]),
        Language(id: .c,       name: "C",            extensions: ["c", "h"]),
        Language(id: .cpp,     name: "C++",          extensions: ["cpp", "cxx", "cc", "c++", "hpp", "hxx", "hh", "h++", "ipp", "tpp", "inl"]),
        Language(id: .objc,    name: "Objective-C",  extensions: ["m", "mm"]),

        // ── Curly-brace family — CLexer scanner + per-language keyword sets ────────────
        // (Names here matching a `braceKeywords` key get accurate keyword colouring.)
        Language(id: .c,       name: "JavaScript",   extensions: ["js", "mjs", "cjs", "jsx", "es", "es6"]),
        Language(id: .c,       name: "TypeScript",   extensions: ["ts", "tsx", "mts", "cts"]),
        Language(id: .c,       name: "Go",           extensions: ["go"]),
        Language(id: .c,       name: "Rust",         extensions: ["rs"]),
        Language(id: .c,       name: "Java",         extensions: ["java", "jav"]),
        Language(id: .c,       name: "Kotlin",       extensions: ["kt", "kts", "ktm"]),
        Language(id: .c,       name: "C#",           extensions: ["cs", "csx"]),
        Language(id: .c,       name: "PHP",          extensions: ["php", "phtml", "php3", "php4", "php5", "php7", "phps"]),
        Language(id: .c,       name: "Scala",        extensions: ["scala", "sc"]),
        Language(id: .c,       name: "Dart",         extensions: ["dart"]),
        Language(id: .c,       name: "Groovy",       extensions: ["groovy", "gradle", "gvy", "gy"]),
        Language(id: .c,       name: "Solidity",     extensions: ["sol"]),
        Language(id: .c,       name: "Zig",          extensions: ["zig"]),
        Language(id: .c,       name: "GLSL",         extensions: ["glsl", "vert", "frag", "geom", "comp", "tesc", "tese", "vsh", "fsh"]),
        Language(id: .c,       name: "HLSL",         extensions: ["hlsl", "fx", "cginc"]),
        Language(id: .c,       name: "Metal",        extensions: ["metal"]),
        Language(id: .c,       name: "Proto",        extensions: ["proto"]),
        // Extra `//`-comment / brace languages that ride the C scanner (default keyword set).
        Language(id: .c,       name: "D",            extensions: ["d", "di"]),
        Language(id: .c,       name: "Haxe",         extensions: ["hx", "hxsl"]),
        Language(id: .c,       name: "Vala",         extensions: ["vala", "vapi"]),
        Language(id: .c,       name: "Arduino",      extensions: ["ino", "pde"]),
        Language(id: .c,       name: "QML",          extensions: ["qml"]),
        Language(id: .c,       name: "Prisma",       extensions: ["prisma"]),
        Language(id: .c,       name: "Jsonnet",      extensions: ["jsonnet", "libsonnet"]),
        Language(id: .c,       name: "CUE",          extensions: ["cue"]),
        Language(id: .c,       name: "Verilog",      extensions: ["v", "sv", "svh", "vh"]),

        // ── Light lexers: shell / config / markup / data families ─────────────────────
        Language(id: .shell,   name: "Shell Script", extensions: ["sh", "bash", "zsh", "fish", "ksh", "ash", "dash", "command", "zshrc", "bashrc", "xsh", "envrc", "bats"]),
        Language(id: .yaml,    name: "YAML",         extensions: ["yaml", "yml", "cff"]),
        Language(id: .config,  name: "TOML",         extensions: ["toml"]),
        Language(id: .config,  name: "INI",          extensions: ["ini", "conf", "cfg", "cnf", "properties", "desktop", "service", "prefs", "dosini", "editorconfig"]),
        Language(id: .config,  name: "Terraform",    extensions: ["tf", "tfvars", "hcl"]),
        Language(id: .config,  name: "Config",       extensions: ["env", "nginx", "htaccess", "http", "list", "repo", "dockerignore", "gitignore"]),
        Language(id: .markup,  name: "HTML",         extensions: ["html", "htm", "xhtml", "vue", "svelte", "astro", "hbs", "handlebars", "mustache", "ejs", "njk", "twig", "jinja", "jinja2", "liquid", "pug", "jade", "haml", "erb", "cshtml", "razor"]),
        Language(id: .markup,  name: "XML",          extensions: ["xml", "plist", "svg", "storyboard", "xib", "xsd", "xsl", "xslt", "rss", "atom", "xaml", "resx", "csproj", "vbproj", "fsproj", "props", "targets", "nuspec", "wsdl", "pom", "iml", "kml", "graphml", "xliff"]),
        Language(id: .css,     name: "CSS",          extensions: ["css", "scss", "sass", "less", "styl", "pcss", "postcss"]),
        Language(id: .sql,     name: "SQL",          extensions: ["sql", "ddl", "dml", "psql", "pgsql", "plsql", "mysql", "hql", "cql"]),
        Language(id: .markdown, name: "Markdown",    extensions: ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdx", "mdc", "qmd", "rmd"]),

        // ── Baseline GenericLexer (strings, # and // comments, numbers) ────────────────
        Language(id: .generic, name: "Ruby",         extensions: ["rb", "rake", "gemspec", "ru", "podspec", "thor"]),
        Language(id: .generic, name: "AppleScript",  extensions: ["applescript", "scpt", "scptd"]),
        Language(id: .generic, name: "Perl",         extensions: ["pl", "pm", "pod", "perl"]),
        Language(id: .generic, name: "Lua",          extensions: ["lua"]),
        Language(id: .generic, name: "R",            extensions: ["r"]),
        Language(id: .generic, name: "GraphQL",      extensions: ["graphql", "gql"]),
        Language(id: .generic, name: "Elixir",       extensions: ["ex", "exs", "eex", "leex", "heex"]),
        Language(id: .generic, name: "Erlang",       extensions: ["erl", "hrl", "escript"]),
        Language(id: .generic, name: "Haskell",      extensions: ["hs", "lhs"]),
        Language(id: .generic, name: "OCaml",        extensions: ["ml", "mli", "mll", "mly"]),
        Language(id: .generic, name: "F#",           extensions: ["fs", "fsx", "fsi", "fsscript"]),
        Language(id: .generic, name: "Clojure",      extensions: ["clj", "cljs", "cljc", "cljx", "edn"]),
        Language(id: .generic, name: "Elm",          extensions: ["elm"]),
        Language(id: .generic, name: "Julia",        extensions: ["jl"]),
        Language(id: .generic, name: "Nim",          extensions: ["nim", "nims", "nimble"]),
        Language(id: .generic, name: "Crystal",      extensions: ["cr"]),
        Language(id: .generic, name: "Tcl",          extensions: ["tcl", "tk"]),
        Language(id: .generic, name: "Fortran",      extensions: ["f", "f90", "f95", "f03", "f08", "f77", "for"]),
        Language(id: .generic, name: "Pascal",       extensions: ["pas", "pp", "lpr", "dpr"]),
        Language(id: .generic, name: "Ada",          extensions: ["adb", "ads", "ada"]),
        Language(id: .generic, name: "Lisp",         extensions: ["lisp", "lsp", "cl", "el"]),
        Language(id: .generic, name: "Scheme",       extensions: ["scm", "ss"]),
        Language(id: .generic, name: "Racket",       extensions: ["rkt"]),
        Language(id: .generic, name: "Assembly",     extensions: ["asm", "s", "nasm", "a51"]),
        Language(id: .generic, name: "Nix",          extensions: ["nix"]),
        Language(id: .generic, name: "Dhall",        extensions: ["dhall"]),
        Language(id: .generic, name: "PowerShell",   extensions: ["ps1", "psm1", "psd1"]),
        Language(id: .generic, name: "Batch",        extensions: ["bat", "cmd"]),
        Language(id: .generic, name: "Vim Script",   extensions: ["vim"]),
        Language(id: .generic, name: "VHDL",         extensions: ["vhd", "vhdl"]),
        Language(id: .generic, name: "Nushell",      extensions: ["nu"]),
        Language(id: .generic, name: "reStructuredText", extensions: ["rst", "rest"]),
        Language(id: .generic, name: "LaTeX",        extensions: ["tex", "sty", "cls", "bib", "dtx"]),
        Language(id: .generic, name: "CMake",        extensions: ["cmake"]),
        Language(id: .generic, name: "Makefile",     extensions: ["mk", "make", "mak"]),
        Language(id: .generic, name: "Bicep",        extensions: ["bicep"]),
        Language(id: .generic, name: "Plain Text",   extensions: ["txt", "text", "log"]),
    ]

    // MARK: — Lookup helpers

    /// Editor / tool backup & swap suffixes that shadow a file's real type. Stripped before
    /// resolution so the underlying language still highlights (`.zprofile.pysave` → `.zprofile`,
    /// `main.c.bak` → `main.c`). Multiple stacked suffixes peel off via recursion.
    private static let backupSuffixes: Set<String> = [
        "pysave", "bak", "backup", "bk", "old", "orig", "save", "saved", "copy",
        "tmp", "temp", "swp", "swo", "swn",
        "dpkg-old", "dpkg-new", "dpkg-dist", "rpmsave", "rpmnew", "rpmorig", "ucf-old", "ucf-new",
    ]

    public static func forFileName(_ name: String) -> Language? {
        // Peel a trailing backup/swap suffix and re-resolve on the base name.
        if name.hasSuffix("~"), name.count > 1 {
            return forFileName(String(name.dropLast()))
        }
        if let dot = name.lastIndex(of: "."), dot != name.startIndex,
           backupSuffixes.contains(String(name[name.index(after: dot)...]).lowercased()) {
            return forFileName(String(name[..<dot]))
        }

        // Extension-less files with well-known names.
        switch name.lowercased() {
        case "makefile", "gnumakefile", "bsdmakefile", "justfile":  return named("Makefile")
        case "cmakelists.txt":                             return named("CMake")
        case "dockerfile", "containerfile":                return named("Shell Script")
        case "gemfile", "rakefile", "podfile", "brewfile", "fastfile", "guardfile", "capfile",
             "vagrantfile", "berksfile", "thorfile":
            return named("Ruby")
        case "jenkinsfile", "build.gradle", "settings.gradle":  return named("Groovy")
        case ".clang-format", ".clang-tidy", ".swiftlint.yml", ".swiftlint.yaml":
            return named("YAML")
        case ".prettierrc", ".eslintrc", ".babelrc", ".stylelintrc", ".swcrc":
            return named("JSON")
        case "cargo.lock", "gopkg.lock", "poetry.lock":   return named("TOML")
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
        if has("deno") || has("ts-node") || has("tsx") { return named("TypeScript") }
        if has("node")   { return named("JavaScript") }
        if has("ruby")   { return named("Ruby") }
        if has("perl")   { return named("Perl") }
        if has("php")    { return named("PHP") }
        if has("pwsh") || has("powershell") { return named("PowerShell") }
        if has("rscript") { return named("R") }
        if has("lua")    { return named("Lua") }
        if has("groovy") { return named("Groovy") }
        if has("scala")  { return named("Scala") }
        if has("julia")  { return named("Julia") }
        if has("elixir") { return named("Elixir") }
        if has("swift")  { return named("Swift") }
        if has("tclsh") || has("wish") { return named("Tcl") }
        if has("fish") || has("bash") || has("/sh") || has("zsh") || has("/dash") || has("/ksh") {
            return named("Shell Script")
        }
        if has("osascript") { return named("Plain Text") }
        return nil
    }

    /// First registered language with the given display name.
    public static func named(_ name: String) -> Language? {
        all.first { $0.name == name }
    }
}
