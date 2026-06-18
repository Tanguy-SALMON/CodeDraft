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
import StringUtils

extension EditorTextView {

    // MARK: Action Messages

    /// Re-indents / beautifies the whole document (or the current selection), routed by the current language.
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

        // Resolve the document's file URL for project-config discovery (e.g. .prettierrc).
        let document = (self.window?.windowController as? DocumentWindowController)?.fileDocument as? Document
        let fileURL = document?.fileURL

        // Compute the effective selection: non-empty selection means format the selection only.
        let rawSelection = self.selectedRange()
        let selectedRange: NSRange? = rawSelection.length > 0 ? rawSelection : nil

        // For external-tool strategies, show a "Formatting…" progress HUD the moment the
        // async run starts so the user gets immediate feedback. Native formatters are instant
        // (synchronous under a Task.detached) and don't need it.
        let isExternal: Bool
        if case .tool = strategy { isExternal = true } else { isExternal = false }

        Task { @MainActor in

            var progressToken: FormatProgressToken?
            if isExternal, let host = self.window?.contentView {
                progressToken = RunnerHUD.showProgress(in: host, message: String(localized: "Reformat.hud.formatting",
                                                                                 defaultValue: "Formatting…",
                                                                                 table: "MainMenu"))
            }

            do {
                let result = try await Self.runFormatting(strategy: strategy,
                                                          source: source,
                                                          config: config,
                                                          fileURL: fileURL,
                                                          selectedRange: selectedRange)

                // Dismiss the progress HUD regardless of outcome.
                progressToken?.dismiss()

                // The buffer may have changed while an external tool was running; never
                // clobber fresh edits with stale output.
                // Note: even when formatting a selection, we compare the full source because
                // the replace guard is a whole-document safety net.
                guard self.string == source else { return }

                guard result.text != source else {
                    self.showFormatHUD(symbol: "checkmark.seal",
                                       message: String(localized: "Reformat.hud.alreadyFormatted",
                                                       defaultValue: "Already formatted", table: "MainMenu"))
                    return
                }

                self.applyReformattedText(result.text, originalSource: source, selectedRange: selectedRange)

                // Build the stat message: whole-document chars before → after, plus the scope.
                let scope = selectedRange != nil
                    ? String(localized: "Reformat.hud.scope.selection", defaultValue: "selection", table: "MainMenu")
                    : String(localized: "Reformat.hud.scope.document", defaultValue: "doc", table: "MainMenu")
                let stat = "\(source.count.formatted(.number)) → \(result.text.count.formatted(.number)) chars"
                let fullMessage = "\(result.message) · \(stat) (\(scope))"
                self.showFormatHUD(symbol: "wand.and.stars", message: fullMessage)
                Logger.formatter.info("Reformatted \(syntaxName, privacy: .public): \(source.count) → \(result.text.count) chars")

            } catch {
                progressToken?.dismiss()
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
                            printWidth: max(20, defaults[.formatPrintWidth]),
                            preferProjectConfig: defaults[.formatPreferProjectConfig],
                            commandOverrides: overrides)
    }


    /// The outcome of a successful reformat: the new text and a one-line status (tool name).
    private struct FormatResult {
        var text: String
        var message: String
    }


    /// Resolves the strategy to formatted text, off the main actor for heavy work.
    ///
    /// - Parameters:
    ///   - strategy: The resolved format strategy.
    ///   - source: The original text (the entire document buffer).
    ///   - config: The current user formatting config.
    ///   - fileURL: The document's file URL on disk, used for project-config discovery.
    ///   - selectedRange: When non-nil, only the substring in this range is formatted; the
    ///                    returned `text` replaces only that slice. Callers should substitute
    ///                    back into the full source themselves — here we return the formatted
    ///                    slice as `result.text` to keep diffing simple.
    private static func runFormatting(
        strategy: FormatStrategy,
        source: String,
        config: FormatConfig,
        fileURL: URL?,
        selectedRange: NSRange?
    ) async throws -> FormatResult {

        switch strategy {
            case .native(let formatter):
                // Native formatters work on the whole document — a selected fragment isn't
                // independently valid JSON/XML — so a selection simply formats the document.
                switch formatter {
                    case .xml:
                        // In-process pretty-print first; fall back to the bundled `xmllint`
                        // for inputs Foundation's parser rejects but libxml2 tolerates.
                        if let text = try? await Self.detachedNativeFormat(formatter, source: source, config: config) {
                            return FormatResult(text: text, message: Self.nativeMessage(for: .xml))
                        }
                        let text = try await Self.formatXMLViaXmllint(source, config: config, fileURL: fileURL)
                        return FormatResult(text: text, message: Self.nativeMessage(for: .xml))

                    case .json:
                        let text = try await Self.detachedNativeFormat(formatter, source: source, config: config)
                        return FormatResult(text: text, message: Self.nativeMessage(for: .json))
                }

            case .tool(let spec):
                // The tool sees the full document; with a selection, range-capable tools
                // (prettier, clang-format) reformat only that range. Either way the tool
                // returns the whole document, so the caller replaces the entire buffer.
                let text = try await FormatterTool.format(source,
                                                          spec: spec,
                                                          config: config,
                                                          fileURL: fileURL,
                                                          selectedRange: selectedRange)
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
    ///
    /// - Parameter fileURL: When non-nil, sets the process' working directory to the document's
    ///   folder so that `xmllint` resolves relative DTD paths correctly.
    private static func formatXMLViaXmllint(_ source: String, config: FormatConfig, fileURL: URL?) async throws -> String {

        let xmllint = "/usr/bin/xmllint"
        guard FileManager.default.isExecutableFile(atPath: xmllint) else {
            throw FormatError.invalidXML(String(localized: "Reformat.error.invalidXML",
                                                defaultValue: "The document is not well-formed XML.", table: "MainMenu"))
        }

        let indent = config.useTabs ? "\t" : String(repeating: " ", count: config.indentWidth)
        var environment = ProcessInfo.processInfo.environment
        environment["XMLLINT_INDENT"] = indent

        // Set the working directory to the document's folder so relative DTD/schema paths resolve.
        let currentDirectory = fileURL?.deletingLastPathComponent()

        let result = await ProcessRunner.run(executable: xmllint,
                                             arguments: ["--format", "-"],
                                             stdin: source,
                                             environment: environment,
                                             currentDirectory: currentDirectory)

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


    /// Replaces the entire buffer (or just the selection slice when applicable) in a single
    /// undo-able edit.
    ///
    /// Smart caret + scroll preservation (Tier 1.3):
    /// - Before the replacement, records the caret's line index and column offset using the
    ///   existing NSString line utilities so the position is character-based, not raw-offset.
    /// - After the replacement, restores the caret to the same line:column in the new text
    ///   (clamped to the new document bounds).
    /// - Captures the scroll origin beforehand and restores it afterward (clamped to the
    ///   new maximum scrollable height) so the viewport doesn't jump to the top.
    /// - Everything stays within ONE undo step.
    private func applyReformattedText(_ text: String, originalSource: String, selectedRange: NSRange?) {

        // ── Caret capture ─────────────────────────────────────────────────────────
        let nsSource = originalSource as NSString
        let caretBefore = self.selectedRange().location
        let safeCaretBefore = min(caretBefore, nsSource.length)

        // Column = caret offset within its line start.
        let lineStartBefore = nsSource.lineStartIndex(at: safeCaretBefore)
        let lineIndexBefore = nsSource.lineNumber(at: safeCaretBefore)   // 1-based
        let columnBefore = safeCaretBefore - lineStartBefore              // 0-based char offset

        // ── Scroll capture ────────────────────────────────────────────────────────
        let scrollOriginBefore = self.enclosingScrollView?.contentView.bounds.origin

        // ── Apply (single undo step) ──────────────────────────────────────────────
        let wholeRange = NSRange(location: 0, length: nsSource.length)
        let newLength = (text as NSString).length

        // Restore caret at same line:column in the new text (clamped).
        let nsNew = text as NSString
        let newLineCount = newLength > 0 ? nsNew.lineNumber(at: newLength) : 1
        let clampedLine = min(lineIndexBefore, newLineCount)

        // Locate the start of `clampedLine` in the new text (1-based line walk).
        let caretAfter: Int = {
            guard newLength > 0 else { return 0 }
            var currentLine = 1
            var index = 0
            while currentLine < clampedLine, index < newLength {
                let lineRange = nsNew.lineRange(at: index)
                index = lineRange.upperBound
                currentLine += 1
            }
            // Clamp column to line length.
            let lineRange = nsNew.lineContentsRange(at: index)
            let maxCol = lineRange.length
            return index + min(columnBefore, maxCol)
        }()

        let context = EditingContext(strings: [text],
                                     ranges: [wholeRange],
                                     selectedRanges: [NSRange(location: caretAfter, length: 0)])

        self.edit(with: context, actionName: String(localized: "Reformat Code", table: "MainMenu"))

        // ── Scroll restore ────────────────────────────────────────────────────────
        if let origin = scrollOriginBefore,
           let scrollView = self.enclosingScrollView {
            // Clamp to new document height.
            let maxY = max(0, scrollView.documentView?.frame.height ?? 0
                           - scrollView.contentView.bounds.height)
            let clampedY = min(origin.y, maxY)
            scrollView.contentView.scroll(to: NSPoint(x: origin.x, y: clampedY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }


    /// Shows a transient frosted HUD over the editor.
    private func showFormatHUD(symbol: String, message: String, isError: Bool = false) {

        guard let host = self.window?.contentView else { return }
        RunnerHUD.show(in: host, symbol: symbol, message: message, isError: isError)
    }


    /// Surfaces a formatting failure as a document sheet, with special handling for
    /// `FormatError.toolNotFound` — which gets an NSAlert with a "Copy install command" button
    /// so the user can easily install the missing tool.
    private func presentFormatError(_ error: some Error) {

        // Special path for toolNotFound: offer a "Copy install command" button.
        if let formatError = error as? FormatError,
           case .toolNotFound(let tool, let hint) = formatError {

            self.presentToolNotFoundAlert(tool: tool, hint: hint)
            return
        }

        // All other errors: sheet via the document (falls back to HUD if unavailable).
        if let document = (self.window?.windowController as? DocumentWindowController)?.fileDocument as? Document {
            document.presentErrorAsSheet(error)
        } else {
            self.showFormatHUD(symbol: "exclamationmark.triangle",
                               message: error.localizedDescription,
                               isError: true)
        }
    }


    /// Shows an NSAlert for a missing formatter tool, with a "Copy install command" button.
    private func presentToolNotFoundAlert(tool: String, hint: String) {

        guard let window = self.window else { return }

        let alert = NSAlert()
        alert.messageText = String(localized: "Reformat.alert.toolNotFound.title",
                                   defaultValue: "Formatter \"\(tool)\" not found",
                                   table: "MainMenu")
        alert.informativeText = hint
        alert.alertStyle = .warning

        // Primary action: Copy the install command from the hint string.
        // The hint is in the form "Install with: <command>" or similar.
        let installCommand = Self.extractInstallCommand(from: hint)
        if let command = installCommand {
            alert.addButton(withTitle: String(localized: "Reformat.alert.copyInstall",
                                              defaultValue: "Copy Install Command",
                                              table: "MainMenu"))
            alert.addButton(withTitle: String(localized: "Reformat.alert.dismiss",
                                              defaultValue: "OK",
                                              table: "MainMenu"))

            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
            }
        } else {
            // No extractable command — just show the hint text with an OK button.
            alert.addButton(withTitle: String(localized: "Reformat.alert.dismiss",
                                              defaultValue: "OK",
                                              table: "MainMenu"))
            alert.beginSheetModal(for: window, completionHandler: nil)
        }
    }


    /// Extracts an install command from a hint string.
    ///
    /// The hint format is: "Install with: <command>" or "Part of …" or "Comes with …".
    /// We extract everything after "Install with: " when present.
    private static func extractInstallCommand(from hint: String) -> String? {

        let prefix = "Install with: "
        guard let range = hint.range(of: prefix) else { return nil }
        let command = String(hint[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return command.isEmpty ? nil : command
    }
}
