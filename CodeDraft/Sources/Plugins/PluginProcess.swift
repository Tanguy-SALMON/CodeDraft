//
//  PluginProcess.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  Spawns a plugin's interpreter as a child process and exposes a framed
//  (Content-Length) message stream over its stdio. Built on `DisclaimedProcess`
//  so a plugin's TCC prompts are attributed to the plugin's own interpreter,
//  not to CodeDraft (see DisclaimedProcess.swift). Interpreters are resolved via
//  a login-shell PATH lookup — never hard-coded — so `python3` / `node` resolve
//  the same way they do in the user's Terminal (GUI apps inherit a sparse PATH).
//

import Foundation

/// Launches one plugin process and bridges its stdio to the connection layer.
///
/// - stdout carries the JSON-RPC protocol (Content-Length framed); exposed as
///   `stdoutChunks`, an `AsyncStream<Data>` of raw read chunks the caller feeds
///   into a `Framing.FrameReader`.
/// - stdin is written via `sendFrame(_:)` (the payload is framed here).
/// - stderr is drained to `onStderr` (plugins log there; it must never pollute
///   the stdout protocol channel).
final class PluginProcess {

    let executableURL: URL
    let arguments: [String]
    let currentDirectoryURL: URL
    let environment: [String: String]

    /// Invoked (off the main thread) for each line the plugin writes to stderr.
    var onStderr: (@Sendable (String) -> Void)?

    private let process = DisclaimedProcess()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()

    private(set) var stdoutChunks: AsyncStream<Data>!

    init(executableURL: URL, arguments: [String], currentDirectoryURL: URL, environment: [String: String]) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.currentDirectoryURL = currentDirectoryURL
        self.environment = environment
    }

    var isRunning: Bool { self.process.isRunning }

    /// Launches the child and begins draining stdout/stderr.
    func launch() throws {
        self.process.executableURL = self.executableURL
        self.process.arguments = self.arguments
        self.process.currentDirectoryURL = self.currentDirectoryURL
        self.process.environment = self.environment
        self.process.standardInput = self.stdinPipe
        self.process.standardOutput = self.stdoutPipe
        self.process.standardError = self.stderrPipe

        try self.process.run()

        self.stdoutChunks = self.makeChunkStream(from: self.stdoutPipe.fileHandleForReading)
        self.startStderrDrain()
    }

    /// Frames `payload` (`Content-Length` header) and writes it to the child's stdin.
    /// Throws if the pipe is closed (the plugin has exited).
    func sendFrame(_ payload: Data) throws {
        try self.stdinPipe.fileHandleForWriting.write(contentsOf: Framing.encode(payload))
    }

    /// Sends SIGTERM. The child gets EOF on stdin once we tear the pipe down too.
    func terminate() {
        self.process.terminate()
        try? self.stdinPipe.fileHandleForWriting.close()
        self.stdoutPipe.fileHandleForReading.readabilityHandler = nil
        self.stderrPipe.fileHandleForReading.readabilityHandler = nil
    }

    // MARK: - Private

    private func makeChunkStream(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
            continuation.onTermination = { _ in
                handle.readabilityHandler = nil
            }
        }
    }

    private func startStderrDrain() {
        let handle = self.stderrPipe.fileHandleForReading
        var buffer = Data()
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            buffer.append(data)
            // Emit complete lines; keep any partial tail in the buffer.
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex ..< nl]
                buffer.removeSubrange(buffer.startIndex ... nl)
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                    self?.onStderr?(line)
                }
            }
        }
    }

    // MARK: - Interpreter resolution

    /// Resolves a plugin's interpreter (absolute path or bare name like `python3`)
    /// to an executable URL plus the environment to launch it with. The PATH is
    /// sourced from a login shell so it matches the user's Terminal; we never
    /// hard-code interpreter locations.
    static func resolveInterpreter(_ interpreter: String) async -> (executable: URL, environment: [String: String])? {
        let fileManager = FileManager.default
        var environment = ProcessInfo.processInfo.environment

        // One login-shell call resolves both the interpreter path and PATH.
        // Markers bracket the values so noisy rc-file output can't be mistaken
        // for the result.
        let shell = environment["SHELL"] ?? "/bin/zsh"
        let script = "printf '__CD_BIN__='; command -v \(interpreter) 2>/dev/null; printf '__CD_PATH__=%s' \"$PATH\""

        var resolvedBinary: String?
        if let output = await Self.capture(URL(fileURLWithPath: shell), ["-ilc", script]) {
            for line in output.components(separatedBy: "\n") {
                if line.hasPrefix("__CD_BIN__=") {
                    let value = String(line.dropFirst("__CD_BIN__=".count)).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { resolvedBinary = value }
                } else if line.hasPrefix("__CD_PATH__=") {
                    let value = String(line.dropFirst("__CD_PATH__=".count)).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { environment["PATH"] = value }
                }
            }
        }

        // Pick the executable: an explicit path, the shell's resolution, or a
        // manual scan of the resolved PATH as a last resort.
        var executable: URL?
        if interpreter.contains("/") {
            let url = URL(fileURLWithPath: interpreter)
            if fileManager.isExecutableFile(atPath: url.path) { executable = url }
        }
        if executable == nil, let resolvedBinary, fileManager.isExecutableFile(atPath: resolvedBinary) {
            executable = URL(fileURLWithPath: resolvedBinary)
        }
        if executable == nil {
            for dir in (environment["PATH"] ?? "").components(separatedBy: ":") where !dir.isEmpty {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(interpreter)
                if fileManager.isExecutableFile(atPath: candidate.path) { executable = candidate; break }
            }
        }

        guard let executable else { return nil }

        // Convenience for Python plugins: expose the shared SDK on PYTHONPATH so
        // plugins can `import codedraft_plugin` without vendoring it. No-op for
        // other languages. Install the SDK to ~/.local/CodeDraft/python-sdk.
        let sdkDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".local/CodeDraft/python-sdk", directoryHint: .isDirectory)
        if fileManager.fileExists(atPath: sdkDirectory.path) {
            if let existing = environment["PYTHONPATH"], !existing.isEmpty {
                environment["PYTHONPATH"] = "\(sdkDirectory.path):\(existing)"
            } else {
                environment["PYTHONPATH"] = sdkDirectory.path
            }
        }

        return (executable, environment)
    }

    /// Spawns a short-lived process, captures its full stdout, and returns it.
    /// Used only for the login-shell interpreter lookup above.
    private static func capture(_ executable: URL, _ arguments: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = DisclaimedProcess()
                process.executableURL = executable
                process.arguments = arguments
                let outPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = Pipe()
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
