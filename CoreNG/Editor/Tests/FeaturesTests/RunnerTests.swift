import XCTest
@testable import Features

final class RunnerTests: XCTestCase {

    // MARK: - NGScriptCatalog

    func testCommandForKnownExtension() {
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "py"), "python3 $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "js"), "node $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "sh"), "bash $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "swift"), "swift $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "go"), "go run $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "ts"), "npx -y tsx $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "rb"), "ruby $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "php"), "php $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "lua"), "lua $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "r"), "Rscript $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "pl"), "perl $FILE")
    }

    func testCommandForExtensionIsCaseInsensitive() {
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "PY"), "python3 $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "JS"), "node $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: "SH"), "bash $FILE")
    }

    func testCommandForExtensionStripsLeadingDot() {
        XCTAssertEqual(NGScriptCatalog.command(forExtension: ".py"), "python3 $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forExtension: ".js"), "node $FILE")
    }

    func testCommandForUnknownExtensionIsNil() {
        XCTAssertNil(NGScriptCatalog.command(forExtension: "pdf"))
        XCTAssertNil(NGScriptCatalog.command(forExtension: "png"))
        XCTAssertNil(NGScriptCatalog.command(forExtension: ""))
    }

    func testCommandForSyntaxName() {
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "Python"), "python3 $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "Shell Script"), "bash $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "JavaScript"), "node $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "TypeScript"), "npx -y tsx $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "Swift"), "swift $FILE")
        XCTAssertEqual(NGScriptCatalog.command(forSyntaxName: "Go"), "go run $FILE")
    }

    func testCommandForUnknownSyntaxIsNil() {
        XCTAssertNil(NGScriptCatalog.command(forSyntaxName: "PDF"))
        XCTAssertNil(NGScriptCatalog.command(forSyntaxName: nil))
        XCTAssertNil(NGScriptCatalog.command(forSyntaxName: ""))
    }

    // MARK: - Shebang detection

    func testHasShebang() {
        XCTAssertTrue(NGScriptCatalog.hasShebang("#!/usr/bin/env python3"))
        XCTAssertTrue(NGScriptCatalog.hasShebang("#!/bin/bash"))
        XCTAssertTrue(NGScriptCatalog.hasShebang("  #!/usr/bin/env node"))  // leading whitespace ok
    }

    func testNoShebang() {
        XCTAssertFalse(NGScriptCatalog.hasShebang("# This is a comment"))
        XCTAssertFalse(NGScriptCatalog.hasShebang("def main():"))
        XCTAssertFalse(NGScriptCatalog.hasShebang(""))
        XCTAssertFalse(NGScriptCatalog.hasShebang(nil))
    }

    // MARK: - NGSmartRunner routing table

    func testShebangTakesHighestPriority() {
        let url = URL(fileURLWithPath: "/tmp/script.py")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: "#!/usr/bin/env python3",
            defaultAppIsSelf: false, syntaxName: nil)
        XCTAssertEqual(action, .run(command: "chmod +x $FILE && $FILE"))
    }

    func testExtensionFallback() {
        let url = URL(fileURLWithPath: "/tmp/script.py")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: "# ordinary comment",
            defaultAppIsSelf: false, syntaxName: nil)
        XCTAssertEqual(action, .run(command: "python3 $FILE"))
    }

    func testSyntaxNameFallbackWhenExtensionUnknown() {
        let url = URL(fileURLWithPath: "/tmp/myscript.draft")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: nil,
            defaultAppIsSelf: false, syntaxName: "Python")
        XCTAssertEqual(action, .run(command: "python3 $FILE"))
    }

    func testRevealInFinderWhenDefaultAppIsSelf() {
        let url = URL(fileURLWithPath: "/tmp/doc.txt")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: nil,
            defaultAppIsSelf: true, syntaxName: nil)
        if case .revealInFinder(let u, _) = action {
            XCTAssertEqual(u, url)
        } else {
            XCTFail("Expected revealInFinder, got \(action)")
        }
    }

    func testOpenExternallyWhenUnknownAndSelfIsNotDefault() {
        let url = URL(fileURLWithPath: "/tmp/image.png")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: nil,
            defaultAppIsSelf: false, syntaxName: nil)
        XCTAssertEqual(action, .openExternally(url))
    }

    func testShebangOverridesExtension() {
        // Even though .py maps to python3, a shebang takes precedence.
        let url = URL(fileURLWithPath: "/tmp/script.py")
        let action = NGSmartRunner.resolveAction(
            url: url, firstLine: "#!/usr/bin/env node",
            defaultAppIsSelf: false, syntaxName: nil)
        XCTAssertEqual(action, .run(command: "chmod +x $FILE && $FILE"))
    }

    func testMultipleScriptExtensions() {
        let cases: [(String, String)] = [
            ("test.sh", "bash $FILE"),
            ("test.js", "node $FILE"),
            ("test.ts", "npx -y tsx $FILE"),
            ("test.rb", "ruby $FILE"),
            ("test.go", "go run $FILE"),
        ]
        for (filename, expectedCommand) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(filename)")
            let action = NGSmartRunner.resolveAction(
                url: url, firstLine: nil,
                defaultAppIsSelf: false, syntaxName: nil)
            XCTAssertEqual(action, .run(command: expectedCommand),
                           "Failed for \(filename)")
        }
    }

    // MARK: - RunnerSettings

    func testDefaultTerminalChoiceIsAutomatic() {
        let defaults = UserDefaults(suiteName: "RunnerTestsSuite-\(UUID().uuidString)")!
        let settings = RunnerSettings(defaults: defaults)
        XCTAssertEqual(settings.terminalChoice, .automatic)
    }

    func testPersistsTerminalChoice() {
        let defaults = UserDefaults(suiteName: "RunnerTestsSuite-\(UUID().uuidString)")!
        let settings = RunnerSettings(defaults: defaults)
        settings.terminalChoice = .iterm
        XCTAssertEqual(settings.terminalChoice, .iterm)
    }

    func testResolvedTerminalNeverAutomatic() {
        let defaults = UserDefaults(suiteName: "RunnerTestsSuite-\(UUID().uuidString)")!
        let settings = RunnerSettings(defaults: defaults)
        settings.terminalChoice = .automatic
        let resolved = settings.resolvedTerminal
        XCTAssertNotEqual(resolved, .automatic)
    }

    func testTerminalChoiceRoundTrip() {
        for choice in TerminalChoice.allCases {
            XCTAssertNotNil(TerminalChoice(rawValue: choice.rawValue))
        }
    }
}
