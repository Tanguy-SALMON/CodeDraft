//
//  ChatHistoryStore.swift
//  CodeDraft
//
//  Persists the AI-chat prompt history to a single plain file in $HOME, shared by every build
//  and relaunch. The in-memory `ChatSession.history` is per-process, so without this the ↑/↓
//  recall list starts empty on every launch (and every local rebuild). Mirrors zsh's `.zhistory`:
//  one prompt per line, append-only, capped to the last `cap` entries. Newlines inside a prompt
//  are escaped (`\n`) so every entry stays on a single line.
//

import Foundation

enum ChatHistoryStore {

    /// Max entries kept on disk.
    private static let cap = 500

    /// `~/.local/CodeDraft/chat-history` — alongside the draft archive (see `DraftManager`).
    private static let fileURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: ".local/CodeDraft/chat-history", directoryHint: .notDirectory)

    /// The persisted prompts, oldest first, capped to the last `cap`.
    static func load() -> [String] {

        guard let text = try? String(contentsOf: self.fileURL, encoding: .utf8) else { return [] }
        let lines = text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).replacingOccurrences(of: "\\n", with: "\n") }
        return Array(lines.suffix(self.cap))
    }

    /// Append one prompt (skipping a consecutive duplicate), trimming the file to the last `cap`.
    static func append(_ prompt: String) {

        let entry = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { return }

        var lines = self.load()
        guard lines.last != entry else { return }
        lines.append(entry)
        if lines.count > self.cap { lines = Array(lines.suffix(self.cap)) }

        let encoded = lines
            .map { $0.replacingOccurrences(of: "\n", with: "\\n") }
            .joined(separator: "\n")
        let directory = self.fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (encoded + "\n").write(to: self.fileURL, atomically: true, encoding: .utf8)
    }
}
