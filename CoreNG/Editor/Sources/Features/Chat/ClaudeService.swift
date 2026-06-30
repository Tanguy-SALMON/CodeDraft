import Foundation

// MARK: - ClaudeEvent

/// One streamed event from a `claude` CLI turn. (#20)
public enum ClaudeEvent: Sendable, Equatable {
    /// Append this text fragment to the in-progress assistant message.
    case delta(String)
    /// Claude invoked a tool.
    case toolStarted(id: String, name: String, summary: String, filePath: String?)
    /// A tool returned.
    case toolFinished(id: String, resultSummary: String, isError: Bool)
    /// Best-effort token/cost snapshot, parsed from the result event.
    case usage(ClaudeUsage)
    /// Turn finished successfully.
    case done(sessionID: String)
    /// User-facing error string.
    case failed(String)
    /// Usage/quota limit hit; `resetAt` parsed from the CLI message when present.
    case quotaExceeded(resetAt: Date?)
}


// MARK: - ClaudeUsage

/// A best-effort snapshot of session usage, parsed from the CLI's terminal `result` event.
///
/// `contextTokens` sums the turn's input, cache-read, cache-creation and output tokens — because
/// the session is resumed each turn, that total tracks how full the context window currently is.
/// `costUSD` is this turn's cost; the chat view accumulates it into a session total.
public struct ClaudeUsage: Sendable, Equatable {

    /// Approximate tokens occupying the context window after this turn.
    public var contextTokens: Int

    /// The model's context-window size (best-effort; 200k default, 1M when the id flags it).
    public var contextWindow: Int

    /// Cost in USD reported for this turn, if any.
    public var costUSD: Double?

    /// A short, human display name for the model used (e.g. "Sonnet"), if known.
    public var model: String?

    public init(contextTokens: Int, contextWindow: Int, costUSD: Double? = nil, model: String? = nil) {
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.costUSD = costUSD
        self.model = model
    }

    /// Fraction of the context window in use, clamped to `0...1`.
    public var fraction: Double {
        guard self.contextWindow > 0 else { return 0 }
        return min(1, max(0, Double(self.contextTokens) / Double(self.contextWindow)))
    }
}


// MARK: - ClaudeStreamParser

/// The pure, Sendable state machine that turns the `claude --output-format stream-json` line
/// protocol into `ClaudeEvent`s. Lifted out of the actor so it can be unit-tested on fixture
/// strings without spawning the real binary.
public enum ClaudeStreamParser {

    /// Parses one raw stdout line into zero or more events.
    ///
    /// Returns `(events, finished)` — `finished` is `true` once a terminal `result` line is seen,
    /// signalling the caller to stop reading. `sessionID` from a successful result is carried in
    /// the `.done` event so the caller can persist it for the next resume.
    public static func parseLine(_ line: String) -> (events: [ClaudeEvent], finished: Bool) {

        guard !line.isEmpty,
              let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String
        else { return ([], false) }

        switch type {
        case "stream_event":
            guard
                let event = obj["event"] as? [String: Any],
                event["type"] as? String == "content_block_delta",
                let delta = event["delta"] as? [String: Any],
                delta["type"] as? String == "text_delta",
                let text = delta["text"] as? String
            else { return ([], false) }
            return ([.delta(text)], false)

        case "result":
            var events: [ClaudeEvent] = []
            if let usage = parseUsage(obj) { events.append(.usage(usage)) }
            let isError = obj["is_error"] as? Bool ?? false
            if isError {
                let message = obj["result"] as? String ?? "Claude returned an error"
                if isQuotaLimit(message) {
                    events.append(.quotaExceeded(resetAt: parseResetDate(from: message)))
                } else {
                    events.append(.failed(message))
                }
            } else {
                let sessionID = obj["session_id"] as? String ?? ""
                events.append(.done(sessionID: sessionID))
            }
            return (events, true)

        case "assistant":
            guard
                let message = obj["message"] as? [String: Any],
                let content = message["content"] as? [[String: Any]]
            else { return ([], false) }
            var events: [ClaudeEvent] = []
            for block in content where block["type"] as? String == "tool_use" {
                let id = block["id"] as? String ?? ""
                let name = block["name"] as? String ?? "Tool"
                let input = block["input"] as? [String: Any] ?? [:]
                let (summary, filePath) = toolSummary(name: name, input: input)
                events.append(.toolStarted(id: id, name: name, summary: summary, filePath: filePath))
            }
            return (events, false)

        case "user":
            guard
                let message = obj["message"] as? [String: Any],
                let content = message["content"] as? [[String: Any]]
            else { return ([], false) }
            var events: [ClaudeEvent] = []
            for block in content where block["type"] as? String == "tool_result" {
                let id = block["tool_use_id"] as? String ?? ""
                let isError = block["is_error"] as? Bool ?? false
                let text = toolResultText(block["content"])
                events.append(.toolFinished(id: id, resultSummary: resultSummary(from: text), isError: isError))
            }
            return (events, false)

        default:
            // Ignore: system, rate_limit_event, etc.
            return ([], false)
        }
    }

    // MARK: Quota / usage-limit parsing

    /// True when a CLI error message indicates the Claude usage/quota limit was hit.
    static func isQuotaLimit(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("usage limit") || m.contains("quota") || (m.contains("rate limit") && m.contains("reach"))
    }

    /// Parses the reset time from a usage-limit message. Claude Code emits
    /// `Claude AI usage limit reached|<unix-seconds>`; also tolerates a bare epoch in the text.
    static func parseResetDate(from message: String) -> Date? {
        func epoch(_ value: TimeInterval) -> Date? {
            (value > 1_000_000_000 && value < 4_000_000_000) ? Date(timeIntervalSince1970: value) : nil
        }
        if let tail = message.split(separator: "|").last,
           let value = TimeInterval(tail.trimmingCharacters(in: .whitespaces)),
           let date = epoch(value) {
            return date
        }
        if let range = message.range(of: #"\b1[0-9]{9}\b"#, options: .regularExpression),
           let value = TimeInterval(message[range]), let date = epoch(value) {
            return date
        }
        return nil
    }

    // MARK: Usage parsing

    /// Extracts a best-effort `ClaudeUsage` from a `result` event, or `nil` when no token data is present.
    static func parseUsage(_ obj: [String: Any]) -> ClaudeUsage? {
        guard let usage = obj["usage"] as? [String: Any] else { return nil }
        let input = usage["input_tokens"] as? Int ?? 0
        let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let output = usage["output_tokens"] as? Int ?? 0
        let contextTokens = input + cacheCreate + cacheRead + output
        guard contextTokens > 0 else { return nil }

        let cost = obj["total_cost_usd"] as? Double
        let modelID = (obj["modelUsage"] as? [String: Any])?.keys.min()
            ?? (obj["model"] as? String)

        return ClaudeUsage(
            contextTokens: contextTokens,
            contextWindow: contextWindow(forModel: modelID),
            costUSD: cost,
            model: shortModelName(modelID)
        )
    }

    /// The context-window size for a model id — 1M when the id flags the long-context variant.
    static func contextWindow(forModel model: String?) -> Int {
        guard let model = model?.lowercased() else { return 200_000 }
        return model.contains("[1m]") || model.contains("-1m") ? 1_000_000 : 200_000
    }

    /// A short, human-friendly model name ("Opus" / "Sonnet" / "Haiku"), or the raw id when unknown.
    static func shortModelName(_ model: String?) -> String? {
        guard let model = model?.lowercased() else { return nil }
        if model.contains("opus") { return "Opus" }
        if model.contains("sonnet") { return "Sonnet" }
        if model.contains("haiku") { return "Haiku" }
        return model
    }

    // MARK: Tool formatting

    /// Builds a compact one-liner for a tool invocation plus the file it targets (if any).
    static func toolSummary(name: String, input: [String: Any]) -> (summary: String, filePath: String?) {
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
            return (truncate(input["command"] as? String ?? "", to: 60), nil)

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

    /// Condenses a tool-result payload into a short status string.
    static func resultSummary(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "done" }
        let lines = trimmed.components(separatedBy: "\n")
        return lines.count > 1 ? "\(lines.count) lines" : truncate(trimmed, to: 60)
    }

    /// Extracts text from a `tool_result` content field (plain string or array of text blocks).
    static func toolResultText(_ content: Any?) -> String {
        if let string = content as? String { return string }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    /// Truncates a single-line string to `limit` characters, appending an ellipsis when shortened.
    static func truncate(_ string: String, to limit: Int) -> String {
        let oneLine = string.replacingOccurrences(of: "\n", with: " ")
        return oneLine.count > limit ? oneLine.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : oneLine
    }
}


// MARK: - ClaudeService

/// Bridges a chat panel to the locally-installed `claude` CLI (Claude Code).
/// Spawns the CLI as a subprocess per user message and streams the response back token-by-token.
/// One instance per chat tab; holds the resumable session id internally so multi-turn works.
///
/// GLUE: this is a cold-path seam — a turn spawns a subprocess and streams. Spawning the `claude`
/// child needs App Sandbox OFF (a Wave 4 packaging/entitlement concern, not this feature's job).
public actor ClaudeService {

    // MARK: Private state

    private var sessionID: String?
    private var runningProcess: Process?

    /// Cached result of resolving `claude` + the user's PATH via their login shell — resolved once.
    private var resolvedEnvironment: (binary: URL, path: String)?

    public init() {}

    // MARK: Public interface

    /// Streams one turn. Auto-resumes the prior session if one exists.
    public func send(_ prompt: String, documentContext: String?, workingDirectory: URL?) -> AsyncStream<ClaudeEvent> {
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
                Task { await self.cancel() }
            }
        }
    }

    /// Terminates any in-flight subprocess for this session.
    public func cancel() {
        if let process = runningProcess, process.isRunning {
            process.terminate()
        }
        runningProcess = nil
    }

    // MARK: Private helpers

    private func runTurn(
        prompt: String,
        documentContext: String?,
        workingDirectory: URL?,
        priorSessionID: String?,
        continuation: AsyncStream<ClaudeEvent>.Continuation
    ) async {
        // 1. Resolve the claude binary + the user's PATH via their login shell (package-agnostic).
        guard let resolved = await self.resolveEnvironment() else {
            continuation.yield(.failed("Claude Code CLI not found. Install it from https://claude.com/claude-code"))
            continuation.finish()
            return
        }

        // 2. Build the full prompt (prepend document context if any).
        let fullPrompt: String
        if let ctx = documentContext, !ctx.isEmpty {
            fullPrompt = ctx + "\n\n" + prompt
        } else {
            fullPrompt = prompt
        }

        // 3. Configure the subprocess.
        let process = Process()
        process.executableURL = resolved.binary

        // `--permission-mode acceptEdits` lets Claude edit the open file without an interactive
        // permission prompt (impossible in this headless `--print` context). Bash stays gated.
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

        // A GUI app launched from Finder inherits only a minimal environment. Give the subprocess
        // HOME (so the CLI finds ~/.claude credentials) and the user's real login-shell PATH.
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

        runningProcess = process

        // 4. Launch.
        do {
            try process.run()
        } catch {
            runningProcess = nil
            continuation.yield(.failed("Failed to launch Claude: \(error.localizedDescription)"))
            continuation.finish()
            return
        }

        // 5. Write prompt to stdin, then close.
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: Data(fullPrompt.utf8))
            try stdinPipe.fileHandleForWriting.close()
        } catch {
            // Non-fatal for very large prompts that fill the pipe buffer; callers cap so this is rare.
        }

        // 6. Read stdout asynchronously, line by line, through the pure parser.
        var finished = false

        do {
            let stdoutHandle = stdoutPipe.fileHandleForReading
            for try await line in stdoutHandle.bytes.lines {
                let (events, isTerminal) = ClaudeStreamParser.parseLine(line)
                for event in events {
                    // Persist the session id from a successful terminal event for the next turn.
                    if case .done(let sid) = event, !sid.isEmpty {
                        self.sessionID = sid
                    }
                    continuation.yield(event)
                }
                if isTerminal { finished = true; break }
            }
        } catch {
            if !finished {
                continuation.yield(.failed("Stream read error: \(error.localizedDescription)"))
                finished = true
            }
        }

        // 7. Wait for the process and handle non-zero exit.
        process.waitUntilExit()
        runningProcess = nil

        if !finished {
            let exitCode = process.terminationStatus
            if exitCode != 0 {
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrText = String(data: stderrData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let message = stderrText.isEmpty
                    ? "Claude exited with code \(exitCode)."
                    : "Claude exited with code \(exitCode): \(stderrText)"
                if ClaudeStreamParser.isQuotaLimit(stderrText) {
                    continuation.yield(.quotaExceeded(resetAt: ClaudeStreamParser.parseResetDate(from: stderrText)))
                } else {
                    continuation.yield(.failed(message))
                }
            } else {
                continuation.yield(.failed("Claude exited without producing a result."))
            }
        }

        continuation.finish()
    }

    // MARK: Environment resolution

    /// Resolves the `claude` binary and the user's PATH via their login shell, caching the result.
    /// Package-manager-agnostic: works with the official installer, npm, mise, asdf, etc.
    private func resolveEnvironment() async -> (binary: URL, path: String)? {
        if let resolvedEnvironment { return resolvedEnvironment }
        let result = await Self.loginShellLookup()
        self.resolvedEnvironment = result
        return result
    }

    /// Asks the user's login shell for the path to `claude` and `$PATH` in one invocation.
    /// Returns nil if `claude` can't be found. NEVER hardcodes a package-manager path.
    private static func loginShellLookup() async -> (binary: URL, path: String)? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let marker = "==CODEDRAFT_ENV=="
        let script = "printf '%s%s\\t%s' '\(marker)' \"$(command -v claude 2>/dev/null || true)\" \"$PATH\""

        let output: String? = await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            // -i (interactive) loads .zshrc/.bashrc PATH; -l (login) loads .zprofile; -c runs+exits.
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

        guard let output, let range = output.range(of: marker) else { return nil }
        let payload = output[range.upperBound...]
        let fields = payload.components(separatedBy: "\t")
        let claudePath = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""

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
