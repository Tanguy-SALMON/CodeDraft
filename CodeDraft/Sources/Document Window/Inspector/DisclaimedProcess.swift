//
//  DisclaimedProcess.swift
//  CodeDraft
//
//  A minimal, `Process`-shaped subprocess launcher that **disclaims TCC
//  responsibility** for the child it spawns.
//
//  Why this exists
//  ---------------
//  This build runs with the App Sandbox disabled so the AI Chat panel can spawn
//  the `claude` CLI. macOS attributes every privacy (TCC) request made by a
//  child — or any of its descendants (tools, MCP servers, runner scripts) — to
//  the *responsible* top-level GUI app. So when some descendant touches the
//  media library / Photos / a protected folder, the consent dialog appears in
//  **CodeDraft's name** ("CodeDraft.app would like to access Apple Music…"),
//  which is alarming and nonsensical for a text editor.
//
//  Spawning with the libSystem `responsibility_spawnattrs_setdisclaim` attribute
//  makes the child its **own** responsible process: such requests are then
//  attributed to the CLI/`node` itself (which was never granted access, so they
//  fail quietly) instead of prompting under the editor's identity.
//
//  `Foundation.Process` offers no hook for posix_spawn attributes, so we go one
//  level down to `posix_spawn`. This type intentionally mirrors only the small
//  slice of `Process` the chat service uses, so its call sites barely change.
//

import Foundation
import Darwin

/// A `Process`-like launcher that disclaims TCC responsibility for its child.
///
/// Mirrors only what `ClaudeService` needs: the three standard streams, an
/// executable + arguments + environment + working directory, `run()`,
/// `waitUntilExit()`, `terminationStatus`, `isRunning`, and `terminate()`.
final class DisclaimedProcess {

    var executableURL: URL?
    var arguments: [String]?
    var currentDirectoryURL: URL?
    var environment: [String: String]?
    var standardInput: Pipe?
    var standardOutput: Pipe?
    var standardError: Pipe?

    private(set) var terminationStatus: Int32 = 0

    private var pid: pid_t = -1
    private var hasExited = false

    /// True once launched and not yet reaped. Mirrors `Process.isRunning`.
    var isRunning: Bool { self.pid > 0 && !self.hasExited }

    enum LaunchError: LocalizedError {
        case noExecutable
        case spawnFailed(Int32)

        var errorDescription: String? {
            switch self {
                case .noExecutable:
                    "No executable URL set."
                case .spawnFailed(let code):
                    "posix_spawn failed (\(code): \(String(cString: strerror(code))))."
            }
        }
    }


    /// Launches the subprocess. Throws `LaunchError` on failure (matching the
    /// `try process.run()` contract the call sites already handle).
    func run() throws {

        guard let executableURL else { throw LaunchError.noExecutable }
        let path = executableURL.path

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        // Wire each assigned pipe to the child's standard fd, and close the
        // parent-only end inside the child. Unset streams inherit the parent's
        // (matching `Process`, which leaves unset streams connected).
        if let stdinPipe = self.standardInput {
            posix_spawn_file_actions_adddup2(&fileActions, stdinPipe.fileHandleForReading.fileDescriptor, 0)
            posix_spawn_file_actions_addclose(&fileActions, stdinPipe.fileHandleForWriting.fileDescriptor)
        }
        if let stdoutPipe = self.standardOutput {
            posix_spawn_file_actions_adddup2(&fileActions, stdoutPipe.fileHandleForWriting.fileDescriptor, 1)
            posix_spawn_file_actions_addclose(&fileActions, stdoutPipe.fileHandleForReading.fileDescriptor)
        }
        if let stderrPipe = self.standardError {
            posix_spawn_file_actions_adddup2(&fileActions, stderrPipe.fileHandleForWriting.fileDescriptor, 2)
            posix_spawn_file_actions_addclose(&fileActions, stderrPipe.fileHandleForReading.fileDescriptor)
        }
        if let dir = self.currentDirectoryURL {
            posix_spawn_file_actions_addchdir(&fileActions, dir.path)
        }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // The whole point: the child becomes its own TCC-responsible process.
        // Best-effort — if the private symbol is unavailable we fall back to the
        // old behaviour rather than failing the launch.
        _ = Self.disclaimFn?(&attr, 1)

        // argv: [path, args…, NULL]
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(path)]
        argv += (self.arguments ?? []).map { strdup($0) }
        argv.append(nil)
        defer { for case let arg? in argv { free(arg) } }

        // envp: the explicit environment, or inherit the parent's full set.
        let envDict = self.environment ?? ProcessInfo.processInfo.environment
        var envp: [UnsafeMutablePointer<CChar>?] = envDict.map { strdup("\($0.key)=\($0.value)") }
        envp.append(nil)
        defer { for case let entry? in envp { free(entry) } }

        var newPID: pid_t = 0
        let rc = posix_spawn(&newPID, path, &fileActions, &attr, argv, envp)
        guard rc == 0 else { throw LaunchError.spawnFailed(rc) }
        self.pid = newPID

        // Close the child-side ends in the parent so reads see EOF and the
        // write end isn't held open by us (which would deadlock the reader).
        try? self.standardInput?.fileHandleForReading.close()
        try? self.standardOutput?.fileHandleForWriting.close()
        try? self.standardError?.fileHandleForWriting.close()
    }


    /// Blocks until the child exits, then records `terminationStatus`.
    func waitUntilExit() {

        guard self.pid > 0, !self.hasExited else { return }

        var status: Int32 = 0
        while waitpid(self.pid, &status, 0) == -1 && errno == EINTR { continue }

        if (status & 0x7f) == 0 {
            self.terminationStatus = (status >> 8) & 0xff          // normal exit
        } else {
            self.terminationStatus = 128 + (status & 0x7f)         // killed by signal
        }
        self.hasExited = true
    }


    /// Sends `SIGTERM` to the running child (mirrors `Process.terminate()`).
    func terminate() {

        guard self.pid > 0, !self.hasExited else { return }
        kill(self.pid, SIGTERM)
    }


    // MARK: - Disclaim symbol

    private typealias DisclaimFn = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>?, Int32) -> Int32

    /// `responsibility_spawnattrs_setdisclaim` is a private libSystem symbol, so
    /// we resolve it at runtime (trying both the bare and `_np` spellings) and
    /// degrade gracefully to `nil` if it ever disappears.
    private static let disclaimFn: DisclaimFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        for name in ["responsibility_spawnattrs_setdisclaim", "responsibility_spawnattrs_setdisclaim_np"] {
            if let symbol = dlsym(rtldDefault, name) {
                return unsafeBitCast(symbol, to: DisclaimFn.self)
            }
        }
        return nil
    }()
}
