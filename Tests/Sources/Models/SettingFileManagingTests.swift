//
//  SettingFileManagingTests.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2026-03-28.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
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
import UniformTypeIdentifiers
import Testing
import SyntaxFormat
@testable import CotEditor

@MainActor struct SettingFileManagingTests {
    
    @Test func importLegacyYAMLSyntaxConvertsAndSavesInNativeFormat() throws {
        
        let manager = TestSyntaxManager()
        let name = "Legacy YAML \(UUID().uuidString)"
        
        try self.cleanUp(manager)
        defer { try? self.cleanUp(manager) }
        
        let url = try self.createYAMLFile(text: """
            kind: code
            extensions:
              - keyString: legacy
            keywords:
              - beginString: foo
            """)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        
        try manager.importSetting(.url(url), name: name, type: .yaml, overwrite: true)
        
        manager.cachedSettings.removeAll()
        
        let setting = try manager.setting(name: name)
        let savedURL = try #require(manager.urlForUserSetting(name: name))
        
        #expect(setting.kind == .code)
        #expect(setting.fileMap.extensions == ["legacy"])
        #expect(setting.highlights[.keywords] == [.init(begin: "foo")])
        #expect(savedURL.pathExtension == UTType.cotSyntax.preferredFilenameExtension)
    }
    
    
    @Test func importNativeSyntaxPackageSucceedsWithContentType() throws {
        
        let manager = TestSyntaxManager()
        let name = "Native Syntax \(UUID().uuidString)"
        
        try self.cleanUp(manager)
        defer { try? self.cleanUp(manager) }
        
        let importedSetting = Syntax(
            kind: .code,
            fileMap: .init(extensions: ["native"]),
            highlights: [.keywords: [.init(begin: "foo")]]
        )
        let url = try self.createNativeSyntaxFile(setting: importedSetting)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        
        try manager.importSetting(.url(url), name: name, type: type, overwrite: true)
        
        manager.cachedSettings.removeAll()
        
        let setting = try manager.setting(name: name)
        let savedURL = try #require(manager.urlForUserSetting(name: name))
        
        #expect(setting == importedSetting)
        #expect(savedURL.pathExtension == UTType.cotSyntax.preferredFilenameExtension)
    }
    
    
    @Test func importThemeSucceedsWithContentType() throws {
        
        let manager = TestThemeManager()
        let name = "Theme Import \(UUID().uuidString)"
        
        try self.cleanUp(manager)
        defer { try? self.cleanUp(manager) }
        
        let url = try self.createThemeFile(named: "Future Neon — Deep City")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        
        try manager.importSetting(.url(url), name: name, type: type, overwrite: true)
        
        manager.cachedSettings.removeAll()
        
        let setting = try manager.setting(name: name)
        let savedURL = try #require(manager.urlForUserSetting(name: name))
        
        #expect(setting.metadata?.author == "CotEditor Fork")
        #expect(savedURL.pathExtension == UTType.cotTheme.preferredFilenameExtension)
    }
    
    
    @Test func importReservedSyntaxNameThrowsInvalidNameError() throws {
        
        let manager = TestSyntaxManager()
        let url = try self.createYAMLFile(text: """
            kind: code
            extensions:
              - keyString: reserved
            """)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        
        let error = #expect(throws: InvalidNameError.self) {
            try manager.importSetting(.url(url), name: SyntaxName.none, type: .yaml, overwrite: true)
        }
        
        let invalidNameError = try #require(error)
        guard case .reserved(let name) = invalidNameError else {
            Issue.record("Expected reserved name error, but got \(invalidNameError).")
            return
        }
        
        #expect(name == SyntaxName.none)
        #expect(!manager.settingNames.contains(SyntaxName.none))
    }
    
    
    @Test func loadFailedRecoverySuggestionKeepsDecodingError() throws {
        
        let decodingError = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Broken setting"))
        let error = SettingFileError(.loadFailed, name: "Broken", underlyingError: decodingError)
        
        let recoverySuggestion = try #require(error.recoverySuggestion)
        
        #expect(recoverySuggestion.hasPrefix("Decoding Error:"))
    }
    
    
    // MARK: Private Methods
    
    private func createYAMLFile(text: String) throws -> URL {
        
        try self.createTemporaryFile(type: .yaml, data: Data(text.utf8))
    }
    
    
    private func createNativeSyntaxFile(setting: Syntax) throws -> URL {
        
        let directoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        
        let fileURL = directoryURL.appendingPathComponent("Imported", conformingTo: .cotSyntax)
        try setting.fileWrapper.write(to: fileURL, options: .atomic, originalContentsURL: nil)
        
        return fileURL
    }
    
    
    private func createThemeFile(named name: String) throws -> URL {
        
        guard let sourceURL = Bundle.main.url(forResource: name, withExtension: UTType.cotTheme.preferredFilenameExtension, subdirectory: "Themes") else {
            throw CocoaError(.fileNoSuchFile)
        }
        
        let data = try Data(contentsOf: sourceURL)
        
        return try self.createTemporaryFile(type: .cotTheme, data: data)
    }
    
    
    private func createTemporaryFile(type: UTType, data: Data) throws -> URL {
        
        let directoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        
        let fileURL = directoryURL.appendingPathComponent("Imported", conformingTo: type)
        try data.write(to: fileURL)
        
        return fileURL
    }
    
    
    /// Removes the test manager's temporary user-domain directory.
    ///
    /// - Parameter manager: The test manager that owns the temporary directory.
    /// - Throws: An error if cleanup fails.
    private func cleanUp<Manager: SettingFileManaging>(_ manager: Manager) throws {
        
        let directoryURL = URL.applicationSupportDirectory(component: Manager.directoryName)
        var isDirectory: ObjCBool = false
        
        guard
            FileManager.default.fileExists(atPath: directoryURL.path(percentEncoded: false), isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return }
        
        try FileManager.default.removeItem(at: directoryURL)
        
        manager.cachedSettings.removeAll()
        manager.settingNames = manager.listAvailableSettings()
    }
}


@MainActor private final class TestThemeManager: SettingFileManaging {
    
    typealias Setting = Theme
    
    static let directoryName = "TestThemes-\(UUID().uuidString)"
    static let constantSettings: [String: Setting] = [:]
    
    let reservedNames: [String] = []
    let bundledSettingNames: [String] = []
    var settingNames: [String] = []
    var cachedSettings: [String: Setting] = [:]
    
    
    init() {
        
        self.settingNames = self.listAvailableSettings()
    }
    
    
    nonisolated func listAvailableSettings() -> [String] {
        
        self.userSettingFileURLs
            .map(Self.settingName(from:))
            .sorted(using: .localizedStandard)
    }
}


@MainActor private final class TestSyntaxManager: SettingFileManaging {
    
    typealias Setting = Syntax
    
    static let directoryName = "TestSyntaxes-\(UUID().uuidString)"
    static let constantSettings: [String: Setting] = [SyntaxName.none: .none]
    
    let reservedNames: [String] = [SyntaxName.none]
    let bundledSettingNames: [String] = []
    var settingNames: [String] = []
    var cachedSettings: [String: Setting] = [:]
    
    
    init() {
        
        self.settingNames = self.listAvailableSettings()
    }
    
    
    nonisolated func listAvailableSettings() -> [String] {
        
        self.userSettingFileURLs
            .map(Self.settingName(from:))
            .sorted(using: .localizedStandard)
    }
}
