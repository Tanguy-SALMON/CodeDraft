//
//  PluginHost.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  Services plugin→host JSON-RPC requests against the live editor. Main-actor
//  isolated because every method touches documents / text views / UI. Every
//  privileged method is gated on the plugin's declared capabilities, and buffer
//  edits land in a single undo group with stale-version protection.
//
//  Positions on the wire are 0-based, UTF-16 code units (LSP convention); the
//  conversions to/from `NSRange` live here and are the most correctness-sensitive
//  part of the host (PRP 32, trap #9).
//

import AppKit

@MainActor
final class PluginHost {

    static let shared = PluginHost()

    /// Per-document protocol version + a content fingerprint captured when that
    /// version was issued. Lets `applyEdit` reject edits computed against text
    /// that has since changed, without hooking the text storage delegate.
    private var documentState: [ObjectIdentifier: (version: Int, fingerprint: Int)] = [:]

    private init() {}

    // MARK: - Dispatch

    func handle(method: String, params: JSONValue?, capabilities: PluginManifest.Capabilities, pluginName: String) async throws -> JSONValue {
        switch method {
            case "buffer/getText":        return try self.getText(params, capabilities)
            case "buffer/applyEdit":      return try self.applyEdit(params, capabilities, pluginName: pluginName)
            case "editor/getSelection":   return try self.getSelection(params, capabilities)
            case "ui/showMessage":        return self.showMessage(params)
            case "host/getDocumentList":  return try self.documentList(capabilities)
            default:
                throw JSONRPCError(code: JSONRPCError.methodNotFound, message: "Unknown host method: \(method)")
        }
    }

    /// URI of the frontmost document, for command arguments. Empty if none.
    func currentDocumentURI() -> String {
        guard let document = NSDocumentController.shared.currentDocument as? Document else { return "" }
        return self.uri(for: document)
    }

    // MARK: - Handlers

    private func getText(_ params: JSONValue?, _ capabilities: PluginManifest.Capabilities) throws -> JSONValue {
        try Self.requireReadBuffer(capabilities)
        let document = try self.resolveDocument(params, allowingCurrent: true)
        let text = document.textStorage.string
        let version = self.issueVersion(for: document, text: text)
        return .object(["text": .string(text), "version": .number(Double(version))])
    }

    private func applyEdit(_ params: JSONValue?, _ capabilities: PluginManifest.Capabilities, pluginName: String) throws -> JSONValue {
        try Self.requireModifyBuffer(capabilities)
        let document = try self.resolveDocument(params, allowingCurrent: false)
        let requestedVersion = params?["version"]?.intValue ?? -1

        let text = document.textStorage.string
        let identifier = ObjectIdentifier(document)

        // Stale-version guard: the plugin must have read this exact version, and
        // the text must not have changed since (trap #8).
        guard let state = self.documentState[identifier],
              state.version == requestedVersion,
              state.fingerprint == text.hashValue
        else {
            return .object(["applied": .bool(false)])
        }

        let nsString = text as NSString
        var edits: [(range: NSRange, replacement: String)] = []
        for entry in params?["edits"]?.arrayValue ?? [] {
            guard let range = entry["range"],
                  let start = range["start"], let end = range["end"],
                  let startLine = start["line"]?.intValue, let startChar = start["character"]?.intValue,
                  let endLine = end["line"]?.intValue, let endChar = end["character"]?.intValue,
                  let replacement = entry["newText"]?.stringValue
            else {
                throw JSONRPCError(code: JSONRPCError.invalidParams, message: "Malformed edit in buffer/applyEdit.")
            }
            let startOffset = Self.utf16Offset(line: startLine, character: startChar, in: nsString)
            let endOffset = Self.utf16Offset(line: endLine, character: endChar, in: nsString)
            let location = min(startOffset, endOffset)
            let length = max(startOffset, endOffset) - location
            edits.append((NSRange(location: location, length: length), replacement))
        }

        guard !edits.isEmpty else { return .object(["applied": .bool(true)]) }

        // `replace(with:ranges:…)` applies ranges in reverse, which is only
        // offset-safe when they're sorted ascending and non-overlapping.
        edits.sort { $0.range.location < $1.range.location }
        guard let textView = document.textView as? EditorTextView else {
            return .object(["applied": .bool(false)])
        }
        let applied = textView.replace(
            with: edits.map(\.replacement),
            ranges: edits.map(\.range),
            selectedRanges: nil,
            actionName: "\(pluginName) Edit"
        )

        if applied {
            let updated = document.textStorage.string
            self.documentState[identifier] = (state.version + 1, updated.hashValue)
        }
        return .object(["applied": .bool(applied)])
    }

    private func getSelection(_ params: JSONValue?, _ capabilities: PluginManifest.Capabilities) throws -> JSONValue {
        try Self.requireReadBuffer(capabilities)
        let document = try self.resolveDocument(params, allowingCurrent: true)
        guard let textView = document.textView else {
            return .object(["selections": .array([])])
        }
        let nsString = document.textStorage.string as NSString
        let ranges = (textView.selectedRanges as? [NSValue])?.map(\.rangeValue) ?? [textView.selectedRange]
        let selections = ranges.map { Self.rangeObject($0, in: nsString) }
        return .object(["selections": .array(selections)])
    }

    private func showMessage(_ params: JSONValue?) -> JSONValue {
        let level = params?["level"]?.stringValue ?? "info"
        let text = params?["text"]?.stringValue ?? ""
        let isError = (level == "error")
        let symbol: String
        switch level {
            case "error": symbol = "exclamationmark.triangle"
            case "warn":  symbol = "exclamationmark.circle"
            default:      symbol = "puzzlepiece.extension"
        }
        if !text.isEmpty, let host = NSApp.keyWindow?.contentView {
            RunnerHUD.show(in: host, symbol: symbol, message: text, isError: isError)
        }
        return .object([:])   // ACK — the SDK awaits a reply.
    }

    private func documentList(_ capabilities: PluginManifest.Capabilities) throws -> JSONValue {
        try Self.requireReadBuffer(capabilities)
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? Document }
        let list = documents.map { document in
            JSONValue.object([
                "uri": .string(self.uri(for: document)),
                "displayName": .string(document.displayName ?? "Untitled"),
                "syntaxName": .string(document.syntaxName),
            ])
        }
        return .array(list)
    }

    // MARK: - Document resolution

    private func uri(for document: Document) -> String {
        if let url = document.fileURL { return url.absoluteString }
        return "untitled://\(UInt(bitPattern: ObjectIdentifier(document).hashValue))"
    }

    private func resolveDocument(_ params: JSONValue?, allowingCurrent: Bool) throws -> Document {
        let uri = params?["uri"]?.stringValue ?? ""
        if !uri.isEmpty {
            for case let document as Document in NSDocumentController.shared.documents where self.uri(for: document) == uri {
                return document
            }
        }
        if allowingCurrent, let current = NSDocumentController.shared.currentDocument as? Document {
            return current
        }
        throw JSONRPCError(code: JSONRPCError.invalidParams, message: "No open document for uri “\(uri)”.")
    }

    private func issueVersion(for document: Document, text: String) -> Int {
        let identifier = ObjectIdentifier(document)
        let fingerprint = text.hashValue
        if let state = self.documentState[identifier] {
            if state.fingerprint != fingerprint {
                let bumped = state.version + 1
                self.documentState[identifier] = (bumped, fingerprint)
                return bumped
            }
            return state.version
        }
        self.documentState[identifier] = (0, fingerprint)
        return 0
    }

    // MARK: - Capability gates

    private static func requireReadBuffer(_ capabilities: PluginManifest.Capabilities) throws {
        guard capabilities.readBuffer else {
            throw JSONRPCError(code: JSONRPCError.capabilityDenied,
                               message: "Denied: add \"readBuffer\": true to this plugin's capabilities.")
        }
    }

    private static func requireModifyBuffer(_ capabilities: PluginManifest.Capabilities) throws {
        guard capabilities.modifyBuffer else {
            throw JSONRPCError(code: JSONRPCError.capabilityDenied,
                               message: "Denied: add \"modifyBuffer\": true to this plugin's capabilities.")
        }
    }

    // MARK: - Position math (0-based, UTF-16 code units)

    /// Converts a `{line, character}` position to a UTF-16 offset in `string`.
    /// Clamps out-of-range positions to the document bounds.
    static func utf16Offset(line: Int, character: Int, in string: NSString) -> Int {
        guard line > 0 else { return min(max(character, 0), string.length) }
        var index = 0
        var currentLine = 0
        while currentLine < line, index < string.length {
            let lineRange = string.lineRange(for: NSRange(location: index, length: 0))
            let next = lineRange.location + lineRange.length
            if next <= index { break }   // no progress — reached the end
            index = next
            currentLine += 1
        }
        return min(index + max(character, 0), string.length)
    }

    /// Converts a UTF-16 offset back to a `{line, character}` position.
    static func position(forOffset offset: Int, in string: NSString) -> (line: Int, character: Int) {
        let clamped = min(max(offset, 0), string.length)
        var index = 0
        var line = 0
        while true {
            let lineRange = string.lineRange(for: NSRange(location: index, length: 0))
            let next = lineRange.location + lineRange.length
            if next > index, next <= clamped {
                index = next
                line += 1
            } else {
                break
            }
        }
        return (line, clamped - index)
    }

    private static func positionObject(forOffset offset: Int, in string: NSString) -> JSONValue {
        let position = Self.position(forOffset: offset, in: string)
        return .object(["line": .number(Double(position.line)), "character": .number(Double(position.character))])
    }

    private static func rangeObject(_ range: NSRange, in string: NSString) -> JSONValue {
        .object([
            "start": Self.positionObject(forOffset: range.location, in: string),
            "end": Self.positionObject(forOffset: range.location + range.length, in: string),
        ])
    }
}
