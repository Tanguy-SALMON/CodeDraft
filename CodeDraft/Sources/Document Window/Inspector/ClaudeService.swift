//
//  ClaudeService.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by Tanguy Salmon on 2026-06-10.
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

// MARK: - ClaudeEvent

/// One streamed event from a `claude` CLI turn.
enum ClaudeEvent: Sendable {
    case delta(String)            // append this text fragment to the in-progress assistant message
    case toolStarted(id: String, name: String, summary: String, filePath: String?)  // Claude invoked a tool
    case toolFinished(id: String, resultSummary: String, isError: Bool)              // a tool returned
    case usage(ClaudeUsage)       // best-effort token/cost snapshot, parsed from the result event
    case done(sessionID: String)  // turn finished successfully
    case failed(String)           // user-facing error string
    case quotaExceeded(resetAt: Date?)  // usage/quota limit hit; resetAt parsed from the CLI message when present
}


// MARK: - ClaudeUsage

/// A best-effort snapshot of session usage, parsed from the CLI's terminal `result` event.
///
/// `contextTokens` sums the turn's input, cache-read, cache-creation and output tokens — because
/// the session is resumed each turn, that total tracks how full the context window currently is.
/// `costUSD` is this turn's cost; the chat view accumulates it into a session total.
struct ClaudeUsage: Sendable, Equatable {

    /// Approximate tokens occupying the context window after this turn.
    var contextTokens: Int

    /// The model's context-window size (best-effort; 200k default, 1M when the id flags it).
    var contextWindow: Int

    /// Cost in USD reported for this turn, if any.
    var costUSD: Double?

    /// A short, human display name for the model used (e.g. "Sonnet"), if known.
    var model: String?

    /// Fraction of the context window in use, clamped to `0...1`.
    var fraction: Double {
        guard self.contextWindow > 0 else { return 0 }
        return min(1, max(0, Double(self.contextTokens) / Double(self.contextWindow)))
    }
}

// MARK: - ClaudeService

/// Bridges a chat panel to the locally-installed `claude` CLI (Claude Code).
/// Spawns the CLI as a subprocess per user message and streams the response
/// back token-by-token. One instance per chat tab; holds the resumable
/// session id internally so multi-turn conversations work.
actor ClaudeService {

    // MARK: Private state

    private var sessionID: String?
    private var runningProcess: DisclaimedProcess?

    /// Cached result of resolving `claude` and the user's PATH via their login
    /// shell — resolved once, then reused for every turn.
    private var resolvedEnvironment: (binary: URL, path: String)?

    // MARK: - Public interface

    /// Streams one turn. Auto-resumes the prior session if one exists.
    func send(_ prompt: String, documentContext: String?, workingDirectory: URL?) -> AsyncStream<ClaudeEvent> {
        // Capture actor state we need for the Task before we enter the stream producer.
        let sessionID = self.sessionID

        return AsyncStream<ClaudeEvent> { continuation in
            let task = Task {
                await self.runTurn(
                    prompt: prompt,
                    documentContext: documentContext,
                    workingDirectory: workingDirectory,
                    priorSessionID: sessionID,
                    continuation: continuation
                )
            }

            continuation.onTermination = { _ in
                task.cancel()
                // Terminate the subprocess if one is running; actor-isolated,
                // so we schedule a detached task to call cancel().
                Task {
                    await self.cancel()
                }
            }
        }
    }

    /// Terminates any in-flight subprocess for this session.
    func cancel() {
        if let process = runningProcess, process.isRunning {
            process.terminate()
        }
        runningProcess = nil
    }

    // MARK: - Private helpers

    private func runTurn(
        prompt: String,
        documentContext: String?,
        workingDirectory: URL?,
        priorSessionID: String?,
        continuation: AsyncStream<ClaudeEvent>.Continuation
    ) async {
        // ----------------------------------------------------------------
        // 1. Resolve the claude binary and the user's PATH via their login
        //    shell (package-manager-agnostic).
        // ----------------------------------------------------------------
        guard let resolved = await self.resolveEnvironment() else {
            continuation.yield(.failed("Claude Code CLI not found. Install it from https://claude.com/claude-code"))
            continuation.finish()
            return
        }

        // ----------------------------------------------------------------
        // 2. Build the full prompt string (prepend document context if any).
        // ----------------------------------------------------------------
        // The caller (the chat view) owns the framing of the document context,
        // so we simply prepend it verbatim when present.
        let fullPrompt: String
        if let ctx = documentContext, !ctx.isEmpty {
            fullPrompt = ctx + "\n\n" + prompt
        } else {
            fullPrompt = prompt
        }

        // ----------------------------------------------------------------
        // 3. Configure the subprocess.
        // ----------------------------------------------------------------
        // Spawned via DisclaimedProcess so the child is its own TCC-responsible
        // process — privacy prompts triggered by Claude's tools never appear in
        // CodeDraft's name. See DisclaimedProcess.swift.
        let process = DisclaimedProcess()
        process.executableURL = resolved.binary

        // `--permission-mode acceptEdits` lets Claude edit the open file with
        // its Edit/Write tools without an interactive permission prompt
        // (impossible in this headless `--print` context). Bash and other
        // tools remain gated, so it can code in the file but not run shell
        // commands unattended.
        var arguments = [
            "--print",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-mode", "acceptEdits",
        ]
        if let sid = priorSessionID {
            arguments += ["--resume", sid]
        }
        process.arguments = arguments

        if let dir = workingDirectory {
            process.currentDirectoryURL = dir
        }

        // A GUI app launched from Finder/`open` inherits only a minimal
        // environment. Give the subprocess HOME (so the CLI finds its
        // credentials in ~/.claude) and the user's real login-shell PATH (so
        // the CLI's own tools — git, node, etc. — resolve when it edits code),
        // resolved earlier without assuming any particular package manager.
        var environment = ProcessInfo.processInfo.environment
        if environment["HOME"]?.isEmpty ?? true {
            environment["HOME"] = NSHomeDirectory()
        }
        if !resolved.path.isEmpty {
            environment["PATH"] = resolved.path
        }
        process.environment = environment

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Store for cancellation.
        runningProcess = process

        // ----------------------------------------------------------------
        // 4. Launch.
        // ----------------------------------------------------------------
        do {
            try process.run()
        } catch {
            runningProcess = nil
            continuation.yield(.failed("Failed to launch Claude: \(error.localizedDescription)"))
            continuation.finish()
            return
        }

        // ----------------------------------------------------------------
        // 5. Write prompt to stdin, then close.
        // ----------------------------------------------------------------
        do {
            let data = Data(fullPrompt.utf8)
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
            try stdinPipe.fileHandleForWriting.close()
        } catch {
            // Non-fatal for very large prompts that fill the pipe buffer, but
            // callers cap at ~8KB so this is unexpected. Continue — we may
            // still get a partial response or an error from the process.
        }

        // ----------------------------------------------------------------
        // 6. Read stdout asynchronously, line by line.
        // ----------------------------------------------------------------
        var finished = false  // true once we've yielded .done or .failed from a result event

        do {
            let stdoutHandle = stdoutPipe.fileHandleForReading
            for try await line in stdoutHandle.bytes.lines {
                // Skip blank lines.
                guard !line.isEmpty else { continue }

                // Parse JSON.
                guard
                    let data = line.data(using: .utf8),
                    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let type = obj["type"] as? String
                else { continue }

                switch type {
                case "stream_event":
                    // Extract content_block_delta text deltas.
                    guard
                        let event = obj["event"] as? [String: Any],
                        let eventType = event["type"] as? String,
                        eventType == "content_block_delta",
                        let delta = event["delta"] as? [String: Any],
                        let deltaType = delta["type"] as? String,
                        deltaType == "text_delta",
                        let text = delta["text"] as? String
                    else { continue }
                    continuation.yield(.delta(text))

                case "result":
                    // Surface a best-effort usage snapshot before the terminal event so the
                    // context status line can update at the end of the turn.
                    if let usage = Self.parseUsage(obj) {
                        continuation.yield(.usage(usage))
                    }
                    let isError = obj["is_error"] as? Bool ?? false
                    if isError {
                        let message = obj["result"] as? String ?? "Claude returned an error"
                        if Self.isQuotaLimit(message) {
                            continuation.yield(.quotaExceeded(resetAt: Self.parseResetDate(from: message)))
                        } else {
                            continuation.yield(.failed(message))
                        }
                    } else {
                        let newSessionID = obj["session_id"] as? String ?? ""
                        // Persist for the next turn.
                        self.sessionID = newSessionID.isEmpty ? self.sessionID : newSessionID
                        continuation.yield(.done(sessionID: newSessionID))
                    }
                    finished = true
                    // Loop exit is handled by the `if finished { break }` guard below.

                case "assistant":
                    // Surface each tool the assistant invokes this turn. Text blocks are ignored
                    // here — they already stream via `stream_event` text deltas (avoid dupes).
                    guard
                        let message = obj["message"] as? [String: Any],
                        let content = message["content"] as? [[String: Any]]
                    else { continue }
                    for block in content where block["type"] as? String == "tool_use" {
                        let id = block["id"] as? String ?? ""
                        let name = block["name"] as? String ?? "Tool"
                        let input = block["input"] as? [String: Any] ?? [:]
                        let (summary, filePath) = self.toolSummary(name: name, input: input)
                        continuation.yield(.toolStarted(id: id, name: name, summary: summary, filePath: filePath))
                    }

                case "user":
                    // Surface tool results (success or failure) keyed back to their tool_use id.
                    guard
                        let message = obj["message"] as? [String: Any],
                        let content = message["content"] as? [[String: Any]]
                    else { continue }
                    for block in content where block["type"] as? String == "tool_result" {
                        let id = block["tool_use_id"] as? String ?? ""
                        let isError = block["is_error"] as? Bool ?? false
                        let text = Self.toolResultText(block["content"])
                        continuation.yield(.toolFinished(id: id, resultSummary: self.resultSummary(from: text), isError: isError))
                    }

                default:
                    // Ignore: system, rate_limit_event, etc.
                    break
                }

                // If we already got a result event, stop the loop.
                if finished { break }
            }
        } catch {
            // I/O error while reading stdout — treat as a failure if we
            // haven't already emitted a terminal event.
            if !finished {
                continuation.yield(.failed("Stream read error: \(error.localizedDescription)"))
                finished = true
            }
        }

        // ----------------------------------------------------------------
        // 7. Wait for the process and handle non-zero exit.
        // ----------------------------------------------------------------
        process.waitUntilExit()
        runningProcess = nil

        if !finished {
            let exitCode = process.terminationStatus
            if exitCode != 0 {
                // Collect stderr for a helpful error message.
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrText = String(data: stderrData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let message = stderrText.isEmpty
                    ? "Claude exited with code \(exitCode)."
                    : "Claude exited with code \(exitCode): \(stderrText)"
                if Self.isQuotaLimit(stderrText) {
                    continuation.yield(.quotaExceeded(resetAt: Self.parseResetDate(from: stderrText)))
                } else {
                    continuation.yield(.failed(message))
                }
            } else {
                // Process exited 0 but we never saw a result event — shouldn't
                // happen with the CLI, but handle gracefully.
                continuation.yield(.failed("Claude exited without producing a result."))
            }
        }

        continuation.finish()
    }

    // MARK: - Quota / usage-limit parsing

    /// True when a CLI error message indicates the Claude usage/quota limit was hit.
    private static func isQuotaLimit(_ message: String) -> Bool {

        let m = message.lowercased()
        return m.contains("usage limit") || m.contains("quota") || (m.contains("rate limit") && m.contains("reach"))
    }

    /// Parses the reset time from a usage-limit message. Claude Code emits
    /// `Claude AI usage limit reached|<unix-seconds>`; also tolerates a bare epoch in the text.
    /// Returns `nil` when no plausible timestamp is present (caller falls back to a default delay).
    private static func parseResetDate(from message: String) -> Date? {

        // plausible Unix-seconds range: ~2001 (1e9) .. ~2096 (4e9)
        func epoch(_ value: TimeInterval) -> Date? {
            (value > 1_000_000_000 && value < 4_000_000_000) ? Date(timeIntervalSince1970: value) : nil
        }
        // pipe-delimited epoch: "...reached|1700000000"
        if let tail = message.split(separator: "|").last,
           let value = TimeInterval(tail.trimmingCharacters(in: .whitespaces)),
           let date = epoch(value) {
            return date
        }
        // any 10-digit epoch elsewhere in the text
        if let range = message.range(of: #"\b1[0-9]{9}\b"#, options: .regularExpression),
           let value = TimeInterval(message[range]), let date = epoch(value) {
            return date
        }
        return nil
    }

    // MARK: - Usage parsing

    /// Extracts a best-effort `ClaudeUsage` from a `result` event, or `nil` when no token data is present.
    private static func parseUsage(_ obj: [String: Any]) -> ClaudeUsage? {

        guard let usage = obj["usage"] as? [String: Any] else { return nil }

        let input = usage["input_tokens"] as? Int ?? 0
        let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let output = usage["output_tokens"] as? Int ?? 0
        let contextTokens = input + cacheCreate + cacheRead + output
        guard contextTokens > 0 else { return nil }

        let cost = obj["total_cost_usd"] as? Double
        // `modelUsage` is keyed by the full model id; any one key identifies the model used.
        let modelID = (obj["modelUsage"] as? [String: Any])?.keys.min()
            ?? (obj["model"] as? String)

        return ClaudeUsage(
            contextTokens: contextTokens,
            contextWindow: Self.contextWindow(forModel: modelID),
            costUSD: cost,
            model: Self.shortModelName(modelID)
        )
    }


    /// The context-window size for a model id — 1M when the id flags the long-context variant,
    /// otherwise the 200k standard. Best-effort; the status line is explicitly approximate.
    private static func contextWindow(forModel model: String?) -> Int {

        guard let model = model?.lowercased() else { return 200_000 }
        return model.contains("[1m]") || model.contains("-1m") ? 1_000_000 : 200_000
    }


    /// A short, human-friendly model name ("Opus" / "Sonnet" / "Haiku"), or the raw id when unknown.
    private static func shortModelName(_ model: String?) -> String? {

        guard let model = model?.lowercased() else { return nil }
        if model.contains("opus") { return "Opus" }
        if model.contains("sonnet") { return "Sonnet" }
        if model.contains("haiku") { return "Haiku" }
        return model
    }


    // MARK: - Tool formatting

    /// Builds a compact, Sendable one-liner for a tool invocation plus the file it targets (if any).
    /// All formatting happens inside the actor so only value types cross into `ClaudeEvent`.
    private func toolSummary(name: String, input: [String: Any]) -> (summary: String, filePath: String?) {

        func fileName(_ key: String) -> String? {
            (input[key] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        }
        func lineCount(_ string: String?) -> Int {
            guard let string, !string.isEmpty else { return 0 }
            return string.components(separatedBy: "\n").count
        }

        switch name {
            case "Read", "Write":
                let file = fileName("file_path")
                return (file ?? "", file)

            case "Edit":
                let file = fileName("file_path")
                let added = lineCount(input["new_string"] as? String)
                let removed = lineCount(input["old_string"] as? String)
                let counts = "+\(added) −\(removed)"
                return (file.map { "\($0)  \(counts)" } ?? counts, file)

            case "MultiEdit":
                let file = fileName("file_path")
                var added = 0, removed = 0
                if let edits = input["edits"] as? [[String: Any]] {
                    for edit in edits {
                        added += lineCount(edit["new_string"] as? String)
                        removed += lineCount(edit["old_string"] as? String)
                    }
                }
                let counts = "+\(added) −\(removed)"
                return (file.map { "\($0)  \(counts)" } ?? counts, file)

            case "Bash":
                return (Self.truncate(input["command"] as? String ?? "", to: 60), nil)

            case "Grep":
                let pattern = input["pattern"] as? String ?? ""
                var summary = "\"\(pattern)\""
                if let path = input["path"] as? String { summary += " · \(URL(fileURLWithPath: path).lastPathComponent)" }
                else if let glob = input["glob"] as? String { summary += " · \(glob)" }
                return (summary, nil)

            case "Glob":
                return (input["pattern"] as? String ?? "", nil)

            default:
                return ("", nil)
        }
    }


    /// Condenses a tool-result payload into a short status string (e.g. "12 lines" or a truncated line).
    private func resultSummary(from text: String) -> String {

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "done" }

        let lines = trimmed.components(separatedBy: "\n")
        return lines.count > 1 ? "\(lines.count) lines" : Self.truncate(trimmed, to: 60)
    }


    /// Extracts text from a `tool_result` content field, which is either a plain string or an array of
    /// `{type:"text", text:…}` blocks (other block kinds, e.g. images, are skipped).
    private static func toolResultText(_ content: Any?) -> String {

        if let string = content as? String {
            return string
        }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }


    /// Truncates a single-line string to `limit` characters, appending an ellipsis when shortened.
    private static func truncate(_ string: String, to limit: Int) -> String {

        let oneLine = string.replacingOccurrences(of: "\n", with: " ")
        return oneLine.count > limit ? oneLine.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : oneLine
    }


    // MARK: - Environment resolution

    /// Resolves the `claude` binary and the user's PATH via their login shell,
    /// caching the result. Package-manager-agnostic: works whether the CLI was
    /// installed by the official installer (~/.local/bin), npm, mise, asdf, etc.
    private func resolveEnvironment() async -> (binary: URL, path: String)? {

        if let resolvedEnvironment { return resolvedEnvironment }
        let result = await Self.loginShellLookup()
        self.resolvedEnvironment = result
        return result
    }


    /// Asks the user's login shell for the path to `claude` and the value of
    /// `$PATH`, in a single invocation. Returns nil if `claude` can't be found.
    private static func loginShellLookup() async -> (binary: URL, path: String)? {

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        // A unique marker lets us pick our values out of any shell-startup noise.
        let marker = "==CODEDRAFT_ENV=="
        let script = "printf '%s%s\\t%s' '\(marker)' \"$(command -v claude 2>/dev/null || true)\" \"$PATH\""

        let output: String? = await withCheckedContinuation { continuation in
            let process = DisclaimedProcess()
            process.executableURL = URL(fileURLWithPath: shell)
            // -i (interactive) so PATH set in .zshrc/.bashrc is loaded;
            // -l (login) so .zprofile is loaded; -c runs and exits.
            process.arguments = ["-ilc", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()  // discard startup chatter

            do {
                try process.run()
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8))
            } catch {
                continuation.resume(returning: nil)
            }
        }

        // Extract the marker-delimited "<claudePath>\t<PATH>" payload.
        guard let output, let range = output.range(of: marker) else { return nil }
        let payload = output[range.upperBound...]
        let fields = payload.components(separatedBy: "\t")
        let claudePath = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""

        // Prefer what the shell found; fall back to the official installer path.
        var binaryPath = claudePath
        if binaryPath.isEmpty || !FileManager.default.isExecutableFile(atPath: binaryPath) {
            let installerPath = NSHomeDirectory() + "/.local/bin/claude"
            if FileManager.default.isExecutableFile(atPath: installerPath) {
                binaryPath = installerPath
            }
        }

        guard !binaryPath.isEmpty, FileManager.default.isExecutableFile(atPath: binaryPath) else {
            return nil
        }
        return (URL(fileURLWithPath: binaryPath), path)
    }
}
