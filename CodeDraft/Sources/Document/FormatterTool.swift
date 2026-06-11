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
    /// - Throws: `FormatError.toolNotFound` if no suitable binary can be found.
    /// - Throws: `FormatError.toolFailed` if the tool exits with an error.
    static func format(_ source: String, spec: FormatterSpec, config: FormatConfig) async throws -> String {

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

        // 3. Build argv.
        let arguments = buildArguments(
            resolvedToolName: resolvedToolName,
            usingNpx: usingNpx,
            spec: spec,
            config: config
        )

        // 4. Execute.
        switch spec.mode {
            case .stdin:
                return try await runViaStdin(
                    source: source,
                    executable: binaryPath,
                    arguments: arguments,
                    env: env,
                    resolvedToolName: resolvedToolName
                )

            case .tempFile:
                return try await runViaTempFile(
                    source: source,
                    executable: binaryPath,
                    arguments: arguments,
                    env: env,
                    fileExtension: spec.fileExtension,
                    resolvedToolName: resolvedToolName
                )
        }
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
        config: FormatConfig
    ) -> [String] {

        var args: [String] = []

        // When running through npx, prepend the npx invocation for prettier.
        if usingNpx {
            args += ["-y", "prettier"]
        }

        switch resolvedToolName {
            case "prettier":
                // Reads from stdin when --stdin-filepath is provided.
                args += [
                    "--stdin-filepath", "buffer.\(spec.fileExtension)",
                    "--tab-width", "\(config.indentWidth)",
                    "--print-width", "\(config.htmlPrintWidth)",
                ]
                if config.useTabs {
                    args += ["--use-tabs"]
                }

            case "clang-format":
                // Reads stdin → stdout; -style inline JSON controls indent.
                let useTab = config.useTabs ? "Always" : "Never"
                args += [
                    "-style={BasedOnStyle: LLVM, IndentWidth: \(config.indentWidth), UseTab: \(useTab)}",
                ]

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


    // MARK: - Execution helpers

    private static func runViaStdin(
        source: String,
        executable: String,
        arguments: [String],
        env: [String: String],
        resolvedToolName: String
    ) async throws -> String {

        let result = await ProcessRunner.run(
            executable: executable,
            arguments: arguments,
            stdin: source,
            environment: env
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
            environment: env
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
            default:
                return "Install \(tool) and ensure it is on your PATH"
        }
    }
}
