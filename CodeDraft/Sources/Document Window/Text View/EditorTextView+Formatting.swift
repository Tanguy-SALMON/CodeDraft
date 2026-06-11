//
//  EditorTextView+Formatting.swift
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

import AppKit
import Defaults
import OSLog
import TextEditing

extension EditorTextView {

    // MARK: Action Messages

    /// Re-indents / beautifies the whole document, routed by the current language.
    ///
    /// XML and JSON format natively (no install required); HTML/JS/CSS/PHP/… shell out
    /// to the matching beautifier resolved on the user's PATH. The whole reformat is a
    /// single undo-able edit, and every outcome — success, "already formatted", missing
    /// tool, or failure — produces visible feedback. Never a silent no-op.
    @IBAction func reformatCode(_ sender: Any?) {

        guard self.isEditable else { return }

        let source = self.string

        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let message = String(localized: "Reformat.hud.empty", defaultValue: "Nothing to reformat", table: "MainMenu")
            self.showFormatHUD(symbol: "wand.and.stars", message: message)
            return
        }

        let syntaxName = self.documentSyntaxName
        let strategy = CodeFormatter.strategy(forSyntax: syntaxName)
        Logger.formatter.info("Reformat requested for \(syntaxName, privacy: .public) (\(source.count) chars)")

        // Unsupported languages get an honest heads-up rather than a dead keypress.
        if case .unsupported(let language) = strategy {
            Logger.formatter.notice("No formatter for \(language, privacy: .public); skipping")
            let message = String(localized: "Reformat.hud.unsupported", defaultValue: "No formatter for \(language)", table: "MainMenu")
            self.showFormatHUD(symbol: "questionmark.circle", message: message)
            return
        }

        let config = Self.currentFormatConfig()

        Task { @MainActor in
            do {
                let result = try await Self.runFormatting(strategy: strategy, source: source, config: config)

                // The buffer may have changed while an external tool was running; never
                // clobber fresh edits with stale output.
                guard self.string == source else { return }

                guard result.text != source else {
                    self.showFormatHUD(symbol: "checkmark.seal",
                                       message: String(localized: "Reformat.hud.alreadyFormatted",
                                                       defaultValue: "Already formatted", table: "MainMenu"))
                    return
                }

                self.applyReformattedText(result.text)
                self.showFormatHUD(symbol: "wand.and.stars", message: result.message)
                Logger.formatter.info("Reformatted \(syntaxName, privacy: .public): \(source.count) → \(result.text.count) chars")

            } catch {
                Logger.formatter.error("Reformat of \(syntaxName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                self.presentFormatError(error)
            }
        }
    }


    // MARK: Private Methods

    /// The syntax name of the owning document, or `SyntaxName.none` when unavailable.
    private var documentSyntaxName: String {

        let document = (self.window?.windowController as? DocumentWindowController)?.fileDocument as? Document
        return document?.syntaxName ?? SyntaxName.none
    }


    /// Builds the formatting configuration from the user's preferences.
    private static func currentFormatConfig() -> FormatConfig {

        let defaults = UserDefaults.standard

        // `[String: String]` has no bare Defaults subscript; read it by key (empty when unset).
        let overrides = (defaults.dictionary(forKey: DefaultKeys.formatCommandOverrides.rawValue) as? [String: String]) ?? [:]

        return FormatConfig(indentWidth: max(1, defaults[.formatIndentWidth]),
                            useTabs: defaults[.formatUseTabs],
                            htmlPrintWidth: max(20, defaults[.formatHTMLPrintWidth]),
                            commandOverrides: overrides)
    }


    /// The outcome of a successful reformat: the new text and a one-line status.
    private struct FormatResult {
        var text: String
        var message: String
    }


    /// Resolves the strategy to formatted text, off the main actor for heavy work.
    private static func runFormatting(strategy: FormatStrategy, source: String, config: FormatConfig) async throws -> FormatResult {

        switch strategy {
            case .native(let formatter):
                switch formatter {
                    case .xml:
                        // In-process pretty-print first; fall back to the bundled `xmllint`
                        // for inputs Foundation's parser rejects but libxml2 tolerates.
                        if let text = try? await Self.detachedNativeFormat(formatter, source: source, config: config) {
                            return FormatResult(text: text, message: Self.nativeMessage(for: .xml))
                        }
                        let text = try await Self.formatXMLViaXmllint(source, config: config)
                        return FormatResult(text: text, message: Self.nativeMessage(for: .xml))

                    case .json:
                        let text = try await Self.detachedNativeFormat(formatter, source: source, config: config)
                        return FormatResult(text: text, message: Self.nativeMessage(for: .json))
                }

            case .tool(let spec):
                let text = try await FormatterTool.format(source, spec: spec, config: config)
                // A formatter that returns nothing for non-empty input has misbehaved;
                // never let that silently erase the document.
                guard !text.isEmpty else {
                    throw FormatError.toolFailed(tool: spec.tool,
                                                 message: String(localized: "Reformat.error.emptyOutput",
                                                                 defaultValue: "The formatter returned no output.", table: "MainMenu"))
                }
                let message = String(localized: "Reformat.hud.formattedWith",
                                     defaultValue: "Formatted with \(spec.tool)", table: "MainMenu")
                return FormatResult(text: text, message: message)

            case .unsupported(let language):
                throw FormatError.unsupported(language: language)
        }
    }


    /// Runs a native formatter off the main actor (XMLDocument / JSON parsing can be heavy).
    private static func detachedNativeFormat(_ formatter: NativeFormatter, source: String, config: FormatConfig) async throws -> String {

        try await Task.detached(priority: .userInitiated) {
            try formatter.format(source, config: config)
        }.value
    }


    /// Pretty-prints XML through the system `xmllint`, honoring the indentation preference.
    private static func formatXMLViaXmllint(_ source: String, config: FormatConfig) async throws -> String {

        let xmllint = "/usr/bin/xmllint"
        guard FileManager.default.isExecutableFile(atPath: xmllint) else {
            throw FormatError.invalidXML(String(localized: "Reformat.error.invalidXML",
                                                defaultValue: "The document is not well-formed XML.", table: "MainMenu"))
        }

        let indent = config.useTabs ? "\t" : String(repeating: " ", count: config.indentWidth)
        var environment = ProcessInfo.processInfo.environment
        environment["XMLLINT_INDENT"] = indent

        let result = await ProcessRunner.run(executable: xmllint,
                                             arguments: ["--format", "-"],
                                             stdin: source,
                                             environment: environment)

        guard result.exitCode == 0, !result.stdout.isEmpty else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw FormatError.invalidXML(detail.isEmpty
                ? String(localized: "Reformat.error.invalidXML",
                         defaultValue: "The document is not well-formed XML.", table: "MainMenu")
                : detail)
        }

        // xmllint appends a trailing newline; keep output tidy.
        return result.stdout.hasSuffix("\n") ? String(result.stdout.dropLast()) : result.stdout
    }


    private static func nativeMessage(for formatter: NativeFormatter) -> String {

        switch formatter {
            case .xml:
                String(localized: "Reformat.hud.formattedXML", defaultValue: "Formatted XML", table: "MainMenu")
            case .json:
                String(localized: "Reformat.hud.formattedJSON", defaultValue: "Formatted JSON", table: "MainMenu")
        }
    }


    /// Replaces the entire buffer in a single undo-able edit, preserving the caret.
    private func applyReformattedText(_ text: String) {

        let wholeRange = NSRange(location: 0, length: (self.string as NSString).length)
        let newLength = (text as NSString).length
        let caret = min(self.selectedRange().location, newLength)
        let context = EditingContext(strings: [text],
                                     ranges: [wholeRange],
                                     selectedRanges: [NSRange(location: caret, length: 0)])

        self.edit(with: context, actionName: String(localized: "Reformat Code", table: "MainMenu"))
    }


    /// Shows a transient frosted HUD over the editor.
    private func showFormatHUD(symbol: String, message: String, isError: Bool = false) {

        guard let host = self.window?.contentView else { return }
        RunnerHUD.show(in: host, symbol: symbol, message: message, isError: isError)
    }


    /// Surfaces a formatting failure as a document sheet (with the tool's own message),
    /// falling back to an error HUD when no document is available.
    private func presentFormatError(_ error: some Error) {

        if let document = (self.window?.windowController as? DocumentWindowController)?.fileDocument as? Document {
            document.presentErrorAsSheet(error)
        } else {
            self.showFormatHUD(symbol: "exclamationmark.triangle",
                               message: error.localizedDescription,
                               isError: true)
        }
    }
}
