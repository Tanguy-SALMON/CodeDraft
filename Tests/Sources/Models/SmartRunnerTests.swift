//
//  SmartRunnerTests.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import Testing
@testable import CotEditor


// MARK: - ScriptCatalog.command(forExtension:)

struct ScriptCatalogCommandTests {

    @Test func pyExtensionReturnsCommand() {
        #expect(ScriptCatalog.command(forExtension: "py") == "python3 $FILE")
    }

    @Test func pyExtensionWithLeadingDot() {
        #expect(ScriptCatalog.command(forExtension: ".py") == "python3 $FILE")
    }

    @Test func pyExtensionUppercase() {
        #expect(ScriptCatalog.command(forExtension: "PY") == "python3 $FILE")
    }

    @Test func pyExtensionMixedCase() {
        #expect(ScriptCatalog.command(forExtension: "Py") == "python3 $FILE")
    }

    @Test func shExtensionReturnsCommand() {
        #expect(ScriptCatalog.command(forExtension: "sh") == "bash $FILE")
    }

    @Test func mjsExtensionReturnsCommand() {
        #expect(ScriptCatalog.command(forExtension: "mjs") == "node $FILE")
    }

    @Test func rbExtensionReturnsCommand() {
        #expect(ScriptCatalog.command(forExtension: "rb") == "ruby $FILE")
    }

    @Test func txtExtensionReturnsNil() {
        #expect(ScriptCatalog.command(forExtension: "txt") == nil)
    }

    @Test func htmlExtensionReturnsNil() {
        #expect(ScriptCatalog.command(forExtension: "html") == nil)
    }

    @Test func emptyExtensionReturnsNil() {
        #expect(ScriptCatalog.command(forExtension: "") == nil)
    }
}


// MARK: - ScriptCatalog.hasShebang(_:)

struct ScriptCatalogShebangTests {

    @Test func standardShebangIsTrue() {
        #expect(ScriptCatalog.hasShebang("#!/usr/bin/env python3") == true)
    }

    @Test func shebangWithLeadingSpacesIsTrue() {
        #expect(ScriptCatalog.hasShebang("  #!/bin/sh") == true)
    }

    @Test func regularCodeIsFalse() {
        #expect(ScriptCatalog.hasShebang("print('hi')") == false)
    }

    @Test func emptyStringIsFalse() {
        #expect(ScriptCatalog.hasShebang("") == false)
    }

    @Test func nilIsFalse() {
        #expect(ScriptCatalog.hasShebang(nil) == false)
    }
}


// MARK: - SmartRunner.resolveAction(url:firstLine:defaultAppIsSelf:)

struct SmartRunnerResolveActionTests {

    @Test func shebangAlwaysRunsDirectly() {
        let url = URL(string: "file:///tmp/tool")!
        let action = SmartRunner.resolveAction(url: url, firstLine: "#!/usr/bin/env python3", defaultAppIsSelf: false)
        #expect(action == .run(command: "chmod +x $FILE && $FILE"))
    }

    @Test func knownScriptExtensionRunsWithInterpreter() {
        let url = URL(string: "file:///tmp/main.py")!
        let action = SmartRunner.resolveAction(url: url, firstLine: nil, defaultAppIsSelf: false)
        #expect(action == .run(command: "python3 $FILE"))
    }

    @Test func unknownExtensionDefaultAppNotSelfOpensExternally() {
        let url = URL(string: "file:///tmp/page.html")!
        let action = SmartRunner.resolveAction(url: url, firstLine: nil, defaultAppIsSelf: false)
        #expect(action == .openExternally(url))
    }

    @Test func unknownExtensionDefaultAppIsSelfRevealsInFinder() {
        let url = URL(string: "file:///tmp/page.html")!
        let action = SmartRunner.resolveAction(url: url, firstLine: nil, defaultAppIsSelf: true)
        // The reason string is localized — only pattern-match the case and the associated URL.
        if case .revealInFinder(let resolvedURL, reason: _) = action {
            #expect(resolvedURL == url)
        } else {
            Issue.record("Expected .revealInFinder but got \(action)")
        }
    }
}


// MARK: - SmartRunner.originalURL(forExtractedURL:)

struct SmartRunnerOriginalURLTests {

    @Test func extractedFileInsideFolderResolvesToOriginal() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Create report.docx (the original archive)
        let original = tmp.appending(component: "report.docx")
        try Data().write(to: original)

        // Create report.docx.extracted/ containing focus.txt
        let extractedFolder = tmp.appending(component: "report.docx.extracted")
        try FileManager.default.createDirectory(at: extractedFolder, withIntermediateDirectories: true)
        let focusFile = extractedFolder.appending(component: "focus.txt")
        try Data().write(to: focusFile)

        let result = SmartRunner.originalURL(forExtractedURL: focusFile)
        #expect(result?.standardizedFileURL.path == original.standardizedFileURL.path)
    }

    @Test func extractedFolderItselfResolvesToOriginal() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let original = tmp.appending(component: "report.docx")
        try Data().write(to: original)

        let extractedFolder = tmp.appending(component: "report.docx.extracted")
        try FileManager.default.createDirectory(at: extractedFolder, withIntermediateDirectories: true)

        let result = SmartRunner.originalURL(forExtractedURL: extractedFolder)
        #expect(result?.standardizedFileURL.path == original.standardizedFileURL.path)
    }

    @Test func extractedFolderWithNoOriginalSiblingReturnsNil() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Create only the .extracted folder — no sibling original
        let extractedFolder = tmp.appending(component: "ghost.docx.extracted")
        try FileManager.default.createDirectory(at: extractedFolder, withIntermediateDirectories: true)
        let innerFile = extractedFolder.appending(component: "data.txt")
        try Data().write(to: innerFile)

        let result = SmartRunner.originalURL(forExtractedURL: innerFile)
        #expect(result == nil)
    }
}
