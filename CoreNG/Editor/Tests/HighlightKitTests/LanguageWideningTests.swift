import XCTest
@testable import HighlightKit

/// Locks the widened language table (recognition for ~70 languages) and the per-language
/// keyword colouring for the curly-brace family (Go/Rust/TS/… no longer borrow C's keywords).
final class LanguageWideningTests: XCTestCase {

    // MARK: Recognition — a broad sweep of newly-added extensions

    func testWidenedExtensionsResolve() {
        let cases: [(String, String)] = [
            ("go", "Go"), ("rs", "Rust"), ("kt", "Kotlin"), ("cs", "C#"), ("php", "PHP"),
            ("dart", "Dart"), ("scala", "Scala"), ("groovy", "Groovy"), ("gradle", "Groovy"),
            ("sol", "Solidity"), ("zig", "Zig"), ("proto", "Proto"), ("glsl", "GLSL"),
            ("metal", "Metal"), ("prisma", "Prisma"), ("v", "Verilog"), ("d", "D"),
            ("ex", "Elixir"), ("erl", "Erlang"), ("hs", "Haskell"), ("ml", "OCaml"),
            ("fs", "F#"), ("clj", "Clojure"), ("elm", "Elm"), ("jl", "Julia"), ("nim", "Nim"),
            ("cr", "Crystal"), ("tcl", "Tcl"), ("f90", "Fortran"), ("pas", "Pascal"),
            ("adb", "Ada"), ("rkt", "Racket"), ("nix", "Nix"), ("ps1", "PowerShell"),
            ("bat", "Batch"), ("vim", "Vim Script"), ("vhd", "VHDL"), ("tf", "Terraform"),
            ("hcl", "Terraform"), ("lua", "Lua"), ("r", "R"), ("scss", "CSS"), ("tsx", "TypeScript"),
            ("ipynb", "JSON"), ("cmake", "CMake"), ("tex", "LaTeX"), ("rst", "reStructuredText"),
            ("bicep", "Bicep"), ("nu", "Nushell"), ("cue", "CUE"), ("jsonnet", "Jsonnet"),
        ]
        for (ext, name) in cases {
            XCTAssertEqual(Language.forExtension(ext)?.name, name, "\(ext) should resolve to \(name)")
        }
    }

    func testSpecialFilenamesWidened() {
        XCTAssertEqual(Language.forFileName("CMakeLists.txt")?.name, "CMake")
        XCTAssertEqual(Language.forFileName("Vagrantfile")?.name, "Ruby")
        XCTAssertEqual(Language.forFileName("Jenkinsfile")?.name, "Groovy")
        XCTAssertEqual(Language.forFileName("justfile")?.name, "Makefile")
        XCTAssertEqual(Language.forFileName(".clang-format")?.name, "YAML")
        XCTAssertEqual(Language.forFileName(".prettierrc")?.name, "JSON")
        XCTAssertEqual(Language.forFileName("Cargo.lock")?.name, "TOML")
    }

    func testBackupSuffixesResolveToBaseType() {
        // A tool/editor backup suffix must not shadow the real language.
        XCTAssertEqual(Language.forFileName(".zprofile.pysave")?.name, "Shell Script")
        XCTAssertEqual(Language.forFileName("main.c.bak")?.name, "C")
        XCTAssertEqual(Language.forFileName("app.py.orig")?.name, "Python")
        XCTAssertEqual(Language.forFileName("styles.css.save")?.name, "CSS")
        XCTAssertEqual(Language.forFileName("index.ts~")?.name, "TypeScript")     // emacs/vim ~
        XCTAssertEqual(Language.forFileName("schema.sql.bak.old")?.name, "SQL")   // stacked
        XCTAssertEqual(Language.forFileName("Makefile.bak")?.name, "Makefile")    // base is a special name
        XCTAssertNil(Language.forFileName(".pysave"), "a lone backup suffix has no base type")
    }

    func testShebangsWidened() {
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env deno")?.name, "TypeScript")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/pwsh")?.name, "PowerShell")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env Rscript")?.name, "R")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env lua")?.name, "Lua")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/env julia")?.name, "Julia")
        XCTAssertEqual(Language.forShebang("#!/usr/bin/tclsh")?.name, "Tcl")
    }

    // MARK: Keyword colouring — each brace language colours ITS OWN keywords

    /// Substrings the highlighter colours as `.keyword` for a given language.
    private func coloredKeywords(_ langName: String, _ src: String) -> Set<String> {
        guard let lang = Language.named(langName) else { return [] }
        let bytes = Array(src.utf8)
        let spans = makeHighlighter(for: lang).tokenize(bytes)
        var out = Set<String>()
        for s in spans where s.token == .keyword {
            out.insert(String(bytes: bytes[s.range], encoding: .utf8) ?? "")
        }
        return out
    }

    func testGoKeywords() {
        let kw = coloredKeywords("Go", "package main\nfunc add(a int) int { return a }\n")
        XCTAssertTrue(kw.isSuperset(of: ["package", "func", "return"]), "got \(kw)")
    }

    func testRustKeywords() {
        let kw = coloredKeywords("Rust", "fn main() { let mut x = 1; impl Foo for Bar {} }")
        XCTAssertTrue(kw.isSuperset(of: ["fn", "let", "mut", "impl"]), "got \(kw)")
    }

    func testTypeScriptKeywords() {
        let kw = coloredKeywords("TypeScript", "interface P { x: number } type T = P; enum E {}")
        XCTAssertTrue(kw.isSuperset(of: ["interface", "type", "enum"]), "got \(kw)")
    }

    func testPHPKeywords() {
        let kw = coloredKeywords("PHP", "function f() { echo $x; foreach ($a as $b) {} }")
        XCTAssertTrue(kw.isSuperset(of: ["function", "echo", "foreach"]), "got \(kw)")
    }

    /// Regression: a language-specific keyword must NOT leak into a language that lacks it —
    /// Go's `func` is not a C keyword, and C's `struct` is, so this proves the sets are distinct.
    func testKeywordSetsAreDistinct() {
        XCTAssertTrue(coloredKeywords("Go", "func x() {}").contains("func"))
        XCTAssertFalse(coloredKeywords("C", "func x() {}").contains("func"),
                       "plain C has no `func` keyword — it must not be coloured as one")
    }
}
