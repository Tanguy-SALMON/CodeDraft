//
//  FormatterTool.swift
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
import OSLog

// MARK: - Tool resolver (actor-isolated cache)

/// Thread-safe, session-scoped cache for resolved (binaryPath, loginShellPATH) pairs.
/// A resolved entry is never invalidated during the app session — tools don't move at runtime.
private actor ToolResolver {

    static let shared = ToolResolver()

    /// Cached results: toolName → (binaryPath, loginShellPATH).
    /// A nil value means the tool was previously looked up and was not found.
    private var cache: [String: (binaryPath: String, shellPath: String)?] = [:]


    /// Returns the cached result if present (including a known-absent nil),
    /// otherwise calls `lookup` and caches the result.
    func resolve(toolName: String, lookup: () async -> (binaryPath: String, shellPath: String)?) async -> (binaryPath: String, shellPath: String)? {

        // A present entry — including a cached "known absent" (.some(nil)) — short-circuits.
        if let cached = cache[toolName] {
            return cached
        }
        let result = await lookup()
        cache[toolName] = result
        return result
    }


    /// Directly stores a resolution result (used when the caller supplies a command override).
    func store(toolName: String, result: (binaryPath: String, shellPath: String)?) {
        cache[toolName] = result
    }
}


// MARK: - FormatterTool

enum FormatterTool {

    // MARK: Public API

    /// Resolves and runs the formatter described by `spec`, returning the formatted text.
    ///
    /// - Parameters:
    ///   - source: The full document text to format.
    ///   - spec: The resolved formatter description (tool, language, mode).
    ///   - config: User formatting preferences (indent, width, project-config toggle, overrides).
    ///   - fileURL: The document's on-disk URL, or `nil` for an untitled scratch. When present,
    ///     its directory becomes the tool's working directory so project configs are discovered,
    ///     and (for prettier) its real path is passed to `--stdin-filepath`.
    ///   - selectedRange: A UTF-16 range to reformat, or `nil` for the whole document. Tools that
    ///     support ranges (prettier, clang-format) reformat only that span but still return the
    ///     full document; others ignore it and format the whole buffer.
    /// - Throws: `FormatError.toolNotFound` if no suitable binary can be found.
    /// - Throws: `FormatError.toolFailed` if the tool exits with an error.
    static func format(
        _ source: String,
        spec: FormatterSpec,
        config: FormatConfig,
        fileURL: URL?,
        selectedRange: NSRange?
    ) async throws -> String {

        // 1. Resolve: try spec.tool, then fallbacks, then prettier-via-npx special-case.
        let resolved = try await resolveFirstAvailable(
            primaryTool: spec.tool,
            fallbacks: spec.fallbackTools,
            overrides: config.commandOverrides
        )

        let binaryPath = resolved.binaryPath
        let resolvedToolName = resolved.toolName  // may differ from spec.tool if a fallback won
        let shellPath = resolved.shellPath
        let usingNpx = resolved.usingNpx

        Logger.formatter.info("Resolved \(spec.language, privacy: .public) → \(resolvedToolName, privacy: .public)\(usingNpx ? " (via npx)" : "", privacy: .public) at \(binaryPath, privacy: .public)")

        // 2. Build environment: merge ProcessInfo.processInfo.environment, then inject
        //    the login-shell PATH and HOME so tools that shell out themselves work correctly.
        var env = ProcessInfo.processInfo.environment
        if !shellPath.isEmpty { env["PATH"] = shellPath }
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }

        // 3. Working directory: the document's directory (so project configs resolve).
        //    Untitled scratch (nil fileURL) has no project — run in a neutral cwd.
        let workingDir = fileURL?.deletingLastPathComponent()

        // 4. Discover a project config for this tool (only meaningful for saved files).
        //    When the user prefers the project config and one exists, omit the app's
        //    indent/width flags so the project file wins.
        let projectConfig: ProjectConfigState
        if config.preferProjectConfig, let dir = workingDir {
            projectConfig = ProjectConfigState(
                hasConfig: hasProjectConfig(forTool: resolvedToolName, startingAt: dir),
                hasClangFormat: hasClangFormatFile(startingAt: dir)
            )
        } else {
            // preferProjectConfig OFF (or untitled) → always use the app flags; report no config.
            projectConfig = ProjectConfigState(hasConfig: false, hasClangFormat: false)
        }

        // 5. Build argv.
        let arguments = buildArguments(
            resolvedToolName: resolvedToolName,
            usingNpx: usingNpx,
            spec: spec,
            config: config,
            fileURL: fileURL,
            source: source,
            selectedRange: selectedRange,
            projectConfig: projectConfig
        )

        // 6. Execute.
        switch spec.mode {
            case .stdin:
                return try await runViaStdin(
                    source: source,
                    executable: binaryPath,
                    arguments: arguments,
                    env: env,
                    currentDirectory: workingDir,
                    resolvedToolName: resolvedToolName
                )

            case .tempFile:
                return try await runViaTempFile(
                    source: source,
                    executable: binaryPath,
                    arguments: arguments,
                    env: env,
                    currentDirectory: workingDir,
                    fileExtension: spec.fileExtension,
                    resolvedToolName: resolvedToolName
                )
        }
    }


    // MARK: - Installed-state query (for Settings status panel)

    /// Returns `true` if `toolName` resolves to an executable on the login-shell PATH.
    ///
    /// Uses the shared `ToolResolver` cache, so repeated queries are cheap. For the
    /// prettier family, an absent global binary still counts as installed when Node's
    /// `npx`/`node` is available (prettier can be run on demand via `npx -y prettier`).
    static func isInstalled(_ toolName: String) async -> Bool {

        // "native" pseudo-tools are always available (Foundation-only).
        if toolName == "native" { return true }

        if await resolveSingleTool(toolName, overrides: [:]) != nil {
            return true
        }

        // prettier counts as installed if Node can run it on the fly.
        if toolName == "prettier" {
            for npxCandidate in ["npx", "node"] {
                if await resolveSingleTool(npxCandidate, overrides: [:]) != nil {
                    return true
                }
            }
        }

        return false
    }


    // MARK: - Project-config discovery

    /// Captured project-config state used while building argv.
    private struct ProjectConfigState {
        /// A config recognised by *this tool* exists in the file's dir or an ancestor.
        let hasConfig: Bool
        /// A `.clang-format` file specifically exists (enables `-style=file`).
        let hasClangFormat: Bool
    }


    /// Searches `dir` upward to the home directory for any config file recognised by `tool`.
    private static func hasProjectConfig(forTool tool: String, startingAt dir: URL) -> Bool {
        switch tool {
            case "prettier":
                let names = [
                    ".prettierrc", ".prettierrc.json", ".prettierrc.yml", ".prettierrc.yaml",
                    ".prettierrc.json5", ".prettierrc.js", ".prettierrc.cjs", ".prettierrc.mjs",
                    ".prettierrc.toml", "prettier.config.js", "prettier.config.cjs", "prettier.config.mjs",
                ]
                if findAncestorFile(named: names, startingAt: dir) != nil { return true }
                // package.json with a "prettier" key also counts.
                return findAncestorFile(matching: { url in
                    url.lastPathComponent == "package.json" && packageJSONHasPrettierKey(url)
                }, startingAt: dir) != nil

            case "clang-format":
                return findAncestorFile(named: [".clang-format", "_clang-format"], startingAt: dir) != nil

            case "black":
                // black reads [tool.black] from pyproject.toml; setup.cfg is also honored.
                return findAncestorFile(named: ["pyproject.toml", "setup.cfg"], startingAt: dir) != nil

            case "rustfmt":
                return findAncestorFile(named: ["rustfmt.toml", ".rustfmt.toml"], startingAt: dir) != nil

            case "php-cs-fixer":
                return findAncestorFile(named: [
                    ".php-cs-fixer.php", ".php-cs-fixer.dist.php",
                    ".php_cs", ".php_cs.dist",
                ], startingAt: dir) != nil

            case "swift-format", "swiftformat":
                return findAncestorFile(named: [".swift-format", ".swiftformat"], startingAt: dir) != nil

            case "shfmt", "taplo", "gofmt":
                // .editorconfig is the only project config shfmt honors; taplo reads taplo.toml.
                if tool == "taplo" {
                    return findAncestorFile(named: ["taplo.toml", ".taplo.toml"], startingAt: dir) != nil
                }
                if tool == "shfmt" {
                    return findAncestorFile(named: [".editorconfig"], startingAt: dir) != nil
                }
                return false

            default:
                return false
        }
    }


    /// Whether a `.clang-format` (or `_clang-format`) exists in `dir` or an ancestor.
    private static func hasClangFormatFile(startingAt dir: URL) -> Bool {
        findAncestorFile(named: [".clang-format", "_clang-format"], startingAt: dir) != nil
    }


    /// Walks from `dir` up to (and including) the user's home directory looking for any of
    /// `names`. Returns the first match's URL, or nil. Stops at home to avoid scanning `/`.
    private static func findAncestorFile(named names: [String], startingAt dir: URL) -> URL? {
        findAncestorFile(matching: { names.contains($0.lastPathComponent) }, startingAt: dir)
    }


    /// Generalized ancestor search by predicate (checked against each candidate file URL).
    private static func findAncestorFile(matching predicate: (URL) -> Bool, startingAt dir: URL) -> URL? {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
        var current = dir.standardizedFileURL
        var guardCounter = 0

        while guardCounter < 64 {
            guardCounter += 1
            do {
                let entries = try fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants])
                if let hit = entries.first(where: predicate) {
                    return hit
                }
            } catch {
                // Unreadable directory — keep climbing.
            }

            // Stop once we've checked the home directory or reached the filesystem root.
            if current == home { break }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent == current { break }   // reached "/"
            current = parent
        }
        return nil
    }


    /// Best-effort check for a top-level "prettier" key in a package.json.
    private static func packageJSONHasPrettierKey(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return obj["prettier"] != nil
    }


    // MARK: - Resolution

    private struct ResolvedTool {
        let binaryPath: String
        let toolName: String    // name of the tool that actually resolved (may be a fallback)
        let shellPath: String
        let usingNpx: Bool      // true when prettier is being proxied through npx
    }


    /// Tries spec.tool, then spec.fallbackTools in order, then prettier-via-npx.
    private static func resolveFirstAvailable(
        primaryTool: String,
        fallbacks: [String],
        overrides: [String: String]
    ) async throws -> ResolvedTool {

        let candidates = [primaryTool] + fallbacks

        for toolName in candidates {
            if let resolved = await resolveSingleTool(toolName, overrides: overrides) {
                return ResolvedTool(
                    binaryPath: resolved.binaryPath,
                    toolName: toolName,
                    shellPath: resolved.shellPath,
                    usingNpx: false
                )
            }
        }

        // prettier special-case: if prettier/its fallbacks are not installed globally,
        // try running it through `npx` (or `node`). This covers the extremely common case
        // where prettier is a devDependency but not globally installed.
        let isPrettierFamily = candidates.contains("prettier")
        if isPrettierFamily {
            for npxCandidate in ["npx", "node"] {
                if let resolved = await resolveSingleTool(npxCandidate, overrides: overrides) {
                    return ResolvedTool(
                        binaryPath: resolved.binaryPath,
                        toolName: "prettier",   // argv builder still uses prettier rules
                        shellPath: resolved.shellPath,
                        usingNpx: true
                    )
                }
            }
        }

        // Nothing found — emit a helpful hint.
        Logger.formatter.error("No formatter binary found for '\(primaryTool, privacy: .public)' (tried: \(candidates.joined(separator: ", "), privacy: .public))")
        throw FormatError.toolNotFound(tool: primaryTool, hint: installHint(for: primaryTool))
    }


    /// Resolves a single tool name via the login-shell PATH, with override support.
    /// Returns nil if the binary cannot be found.
    private static func resolveSingleTool(
        _ toolName: String,
        overrides: [String: String]
    ) async -> (binaryPath: String, shellPath: String)? {

        // If the user gave an absolute-path override, trust it but still capture PATH.
        if let overridePath = overrides[toolName], !overridePath.isEmpty {
            return await ToolResolver.shared.resolve(toolName: "_override_\(toolName)") {
                await loginShellLookup(toolName: toolName, commandHint: overridePath)
            }
        }

        return await ToolResolver.shared.resolve(toolName: toolName) {
            await loginShellLookup(toolName: toolName, commandHint: nil)
        }
    }


    /// Mirrors `ClaudeService.loginShellLookup()` exactly.
    /// Runs `$SHELL -ilc` to find `toolName` on the user's real PATH and capture that PATH.
    /// When `commandHint` is non-nil it is used as the binary path (override case) but PATH
    /// is still captured from the shell so child processes inherit the correct environment.
    private static func loginShellLookup(
        toolName: String,
        commandHint: String?
    ) async -> (binaryPath: String, shellPath: String)? {

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let marker = "==CODEDRAFT_FMT_ENV=="
        let lookupExpr = "$(command -v \(toolName) 2>/dev/null || true)"
        let script = "printf '%s%s\\t%s' '\(marker)' \"\(lookupExpr)\" \"$PATH\""

        let output: String? = await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-ilc", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()  // discard shell startup chatter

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
        let foundPath = fields.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shellPath = fields.count > 1
            ? (fields[1].trimmingCharacters(in: .whitespacesAndNewlines))
            : ""

        // Determine which binary path to use.
        let binaryPath: String
        if let hint = commandHint, !hint.isEmpty {
            // User override — trust it if it looks executable; fall through to shell result otherwise.
            binaryPath = FileManager.default.isExecutableFile(atPath: hint) ? hint : foundPath
        } else {
            binaryPath = foundPath
        }

        guard !binaryPath.isEmpty, FileManager.default.isExecutableFile(atPath: binaryPath) else {
            return nil
        }
        return (binaryPath, shellPath)
    }


    // MARK: - Argument building

    private static func buildArguments(
        resolvedToolName: String,
        usingNpx: Bool,
        spec: FormatterSpec,
        config: FormatConfig,
        fileURL: URL?,
        source: String,
        selectedRange: NSRange?,
        projectConfig: ProjectConfigState
    ) -> [String] {

        var args: [String] = []

        // When running through npx, prepend the npx invocation for prettier.
        if usingNpx {
            args += ["-y", "prettier"]
        }

        // When the user prefers the project config AND one exists for this tool, omit the
        // app's indent/width flags so the project file wins. Untitled (no fileURL) always
        // uses the app flags because there's no project to honor.
        let omitAppStyleFlags = projectConfig.hasConfig

        switch resolvedToolName {
            case "prettier":
                // Pass the REAL file path so prettier finds the right .prettierrc and infers
                // the parser from the extension. Fall back to a synthetic buffer name when
                // the document is untitled.
                let stdinFilepath = fileURL?.path ?? "buffer.\(spec.fileExtension)"
                args += ["--stdin-filepath", stdinFilepath]

                if !omitAppStyleFlags {
                    args += [
                        "--tab-width", "\(config.indentWidth)",
                        "--print-width", "\(config.printWidth)",
                    ]
                    if config.useTabs {
                        args += ["--use-tabs"]
                    }
                }

                // Range formatting: prettier wants UTF-8 byte offsets into the source.
                if let range = selectedRange,
                   let byteRange = utf8ByteRange(for: range, in: source) {
                    args += [
                        "--range-start", "\(byteRange.lowerBound)",
                        "--range-end", "\(byteRange.upperBound)",
                    ]
                }

            case "clang-format":
                // Reads stdin → stdout. Prefer the project's .clang-format via -style=file;
                // otherwise fall back to an inline LLVM style honoring the app's indent.
                if projectConfig.hasClangFormat {
                    args += ["-style=file"]
                } else {
                    let useTab = config.useTabs ? "Always" : "Never"
                    args += [
                        "-style={BasedOnStyle: LLVM, IndentWidth: \(config.indentWidth), UseTab: \(useTab)}",
                    ]
                }

                // Range formatting: clang-format takes 1-based inclusive line ranges.
                if let range = selectedRange,
                   let lineRange = lineRange(for: range, in: source) {
                    args += ["--lines", "\(lineRange.start):\(lineRange.end)"]
                }

            case "gofmt":
                // No flags needed: gofmt reads stdin → stdout with no arguments.
                // Go formatting is opinionated and ignores indent config.
                break

            case "rustfmt":
                // --emit stdout tells rustfmt to write to stdout rather than a file.
                args += ["--emit", "stdout"]

            case "black":
                // -q suppresses "reformatted" messages; "-" means read from stdin.
                args += ["-q", "-"]

            case "swift-format":
                // Apple's swift-format: `format -` reads stdin and writes the result to stdout.
                // It honors a .swift-format JSON config discovered from the working directory.
                args += ["format", "-"]

            case "swiftformat":
                // Nick Lockwood's swiftformat: `swiftformat -` reads stdin → stdout.
                // Pass indent only when not deferring to a project .swiftformat config.
                args += ["-"]
                if !omitAppStyleFlags {
                    let indent = config.useTabs ? "tab" : "\(config.indentWidth)"
                    args += ["--indent", indent]
                }

            case "shfmt":
                // shfmt reads stdin → stdout by default. `-i N` sets indent to N spaces;
                // `-i 0` means tabs. So tabs = "-i 0", spaces = "-i <indentWidth>".
                // When deferring to .editorconfig, pass no indent flag.
                if !omitAppStyleFlags {
                    let indent = config.useTabs ? "0" : "\(config.indentWidth)"
                    args += ["-i", indent]
                }

            case "taplo":
                // taplo fmt - reads stdin → stdout. Honors taplo.toml from the working dir.
                args += ["fmt", "-"]

            case "php-cs-fixer":
                // Operates on a temp file; <TMPFILE> is substituted by the caller.
                args += [
                    "fix", "<TMPFILE>",
                    "--rules=@PSR12",
                    "--using-cache=no",
                    "--quiet",
                ]

            case "phpcbf":
                // Operates on a temp file; exits 1 when it fixed something (NOT an error).
                args += ["--standard=PSR12", "<TMPFILE>"]

            default:
                break
        }

        return args
    }


    // MARK: - Range conversion

    /// Converts a UTF-16 `NSRange` (TextKit's native coordinates) into a half-open
    /// UTF-8 byte range into `source`, as prettier's `--range-start/--range-end` expect.
    ///
    /// Returns nil for an invalid/out-of-bounds range. Multibyte- and emoji-safe: it maps
    /// the range to Swift `String.Index`es first, then measures the UTF-8 byte distances.
    static func utf8ByteRange(for range: NSRange, in source: String) -> Range<Int>? {
        guard range.location != NSNotFound,
              let swiftRange = Range(range, in: source)
        else { return nil }

        let utf8 = source.utf8
        let startByte = utf8.distance(from: utf8.startIndex, to: swiftRange.lowerBound.samePosition(in: utf8) ?? utf8.endIndex)
        let endByte = utf8.distance(from: utf8.startIndex, to: swiftRange.upperBound.samePosition(in: utf8) ?? utf8.endIndex)
        guard startByte <= endByte else { return nil }
        return startByte..<endByte
    }


    /// Converts a UTF-16 `NSRange` into a 1-based inclusive line range into `source`,
    /// as clang-format's `--lines start:end` expects.
    ///
    /// The end line is the line containing the last character of the selection; a selection
    /// that ends exactly at a line boundary does not pull in the following (empty) line.
    static func lineRange(for range: NSRange, in source: String) -> (start: Int, end: Int)? {
        guard range.location != NSNotFound,
              let swiftRange = Range(range, in: source)
        else { return nil }

        // 1-based line number of `index` = 1 + count of newlines strictly before it.
        func lineNumber(at index: String.Index) -> Int {
            var line = 1
            var i = source.startIndex
            while i < index {
                if source[i] == "\n" { line += 1 }
                i = source.index(after: i)
            }
            return line
        }

        let startLine = lineNumber(at: swiftRange.lowerBound)

        // For the end, use the last character *inside* the selection so a trailing newline
        // (selection ending at a line break) doesn't extend into the next line.
        let endLine: Int
        if swiftRange.isEmpty {
            endLine = startLine
        } else {
            let lastCharIndex = source.index(before: swiftRange.upperBound)
            endLine = lineNumber(at: lastCharIndex)
        }

        return (start: startLine, end: max(startLine, endLine))
    }


    // MARK: - Execution helpers

    private static func runViaStdin(
        source: String,
        executable: String,
        arguments: [String],
        env: [String: String],
        currentDirectory: URL?,
        resolvedToolName: String
    ) async throws -> String {

        let result = await ProcessRunner.run(
            executable: executable,
            arguments: arguments,
            stdin: source,
            environment: env,
            currentDirectory: currentDirectory
        )

        // A non-zero exit with no stdout is always an error.
        // A non-zero exit with stdout could mean the tool printed warnings to stderr
        // but succeeded — in practice the stdin-mode tools above exit 0 on success.
        if result.exitCode != 0 {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            Logger.formatter.error("\(resolvedToolName, privacy: .public) exited \(result.exitCode) — \(message, privacy: .public)")
            throw FormatError.toolFailed(
                tool: resolvedToolName,
                message: message.isEmpty ? "exited with code \(result.exitCode)" : message
            )
        }

        return result.stdout
    }


    private static func runViaTempFile(
        source: String,
        executable: String,
        arguments: [String],
        env: [String: String],
        currentDirectory: URL?,
        fileExtension: String,
        resolvedToolName: String
    ) async throws -> String {

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)

        // Write source to temp file (UTF-8).
        guard let data = source.data(using: .utf8) else {
            throw FormatError.toolFailed(tool: resolvedToolName, message: "source is not valid UTF-8")
        }
        do {
            try data.write(to: tmpURL, options: .atomic)
        } catch {
            throw FormatError.toolFailed(tool: resolvedToolName, message: "could not write temp file: \(error.localizedDescription)")
        }

        defer {
            try? FileManager.default.removeItem(at: tmpURL)
        }

        // Substitute <TMPFILE> placeholder in arguments.
        let tmpPath = tmpURL.path
        let resolvedArgs = arguments.map { $0 == "<TMPFILE>" ? tmpPath : $0 }

        let result = await ProcessRunner.run(
            executable: executable,
            arguments: resolvedArgs,
            stdin: nil,
            environment: env,
            currentDirectory: currentDirectory
        )

        // Exit-code semantics differ per tool:
        //   php-cs-fixer: 0 = nothing to fix, 8 = file was fixed, other = error.
        //                 In practice any exit 0-16 is fine if stderr is empty.
        //   phpcbf:       0 = nothing to fix, 1 = file was fixed, 2+ = error.
        let isError: Bool
        switch resolvedToolName {
            case "php-cs-fixer":
                // Treat exit 0 and 8 as success (8 = "fixes were applied").
                // Any other non-zero exit with a non-empty stderr is a real failure.
                isError = result.exitCode != 0 && result.exitCode != 8 &&
                          !result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case "phpcbf":
                // 0 = unchanged, 1 = fixed (success), 2+ = error.
                isError = result.exitCode >= 2
            default:
                isError = result.exitCode != 0
        }

        if isError {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            Logger.formatter.error("\(resolvedToolName, privacy: .public) exited \(result.exitCode) — \(message, privacy: .public)")
            throw FormatError.toolFailed(
                tool: resolvedToolName,
                message: message.isEmpty ? "exited with code \(result.exitCode)" : message
            )
        }

        // Read the (possibly modified) temp file back.
        do {
            return try String(contentsOf: tmpURL, encoding: .utf8)
        } catch {
            throw FormatError.toolFailed(
                tool: resolvedToolName,
                message: "could not read formatted output: \(error.localizedDescription)"
            )
        }
    }


    // MARK: - Install hints

    private static func installHint(for tool: String) -> String {
        switch tool {
            case "prettier":
                return "Install with: npm i -g prettier (or have Node so npx can run it)"
            case "php-cs-fixer":
                return "Install with: composer global require friendsofphp/php-cs-fixer"
            case "clang-format":
                return "Part of LLVM / Xcode command-line tools"
            case "gofmt":
                return "Comes with the Go toolchain"
            case "rustfmt":
                return "Install with: rustup component add rustfmt"
            case "black":
                return "Install with: pipx install black (or pip install black)"
            case "swift-format":
                return "Comes with Xcode/Swift toolchain (or: brew install swift-format)"
            case "swiftformat":
                return "Install with: brew install swiftformat"
            case "shfmt":
                return "Install with: brew install shfmt (or go install mvdan.cc/sh/v3/cmd/shfmt@latest)"
            case "taplo":
                return "Install with: brew install taplo (or cargo install taplo-cli)"
            default:
                return "Install \(tool) and ensure it is on your PATH"
        }
    }
}
