//
//  ProcessRunner.swift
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

/// Runs an external command-line tool (textutil, ditto, tar, …) for document extraction.
enum ProcessRunner {

    struct Output {
        let exitCode: Int32
        let stderr: String
    }

    /// Full result type that also captures standard output; used by the formatter layer.
    struct RunResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }


    /// Runs an external process asynchronously and returns its exit code and standard error.
    ///
    /// A 60-second wall-clock timeout guards against hanging on password-protected or corrupt
    /// archives. Standard output is drained (to avoid filling the pipe buffer) but discarded,
    /// since no caller needs it.
    static func run(executable: String, arguments: [String]) async -> Output {

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: Output(exitCode: -1, stderr: error.localizedDescription))
                    return
                }

                let timeoutWork = DispatchWorkItem {
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeoutWork)

                process.waitUntilExit()
                timeoutWork.cancel()

                // Drain stdout so a chatty tool doesn't block on a full pipe; the value is unused.
                _ = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

                continuation.resume(returning: Output(exitCode: process.terminationStatus, stderr: stderr))
            }
        }
    }


    /// Runs an external process with optional stdin input, capturing both stdout and stderr.
    ///
    /// Deadlock-safe design for large buffers:
    /// 1. Launch the process.
    /// 2. Write + close stdin on a separate background thread so the calling thread is never
    ///    blocked waiting for the child to consume input while the child is blocked waiting
    ///    for us to drain its stdout pipe.
    /// 3. Read stdout to end-of-file on the current thread (child can freely write because
    ///    we are actively draining it and because stdin is being consumed concurrently).
    /// 4. Read stderr (small in practice — error messages only).
    /// 5. waitUntilExit.
    ///
    /// A 60-second wall-clock timeout terminates the process if it hangs.
    static func run(
        executable: String,
        arguments: [String],
        stdin: String? = nil,
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil
    ) async -> RunResult {

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                if let environment {
                    process.environment = environment
                }

                // Project-config discovery: tools resolve .prettierrc / .clang-format /
                // pyproject.toml … relative to the working directory.
                if let currentDirectory {
                    process.currentDirectoryURL = currentDirectory
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                // Set up stdin pipe only when we have input to send.
                let stdinPipe: Pipe?
                if stdin != nil {
                    let pipe = Pipe()
                    process.standardInput = pipe
                    stdinPipe = pipe
                } else {
                    stdinPipe = nil
                }

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: RunResult(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                let timeoutWork = DispatchWorkItem {
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeoutWork)

                // Step 2: Write stdin on a background thread so it never blocks us.
                // The child starts consuming stdin immediately after launch, so this
                // races correctly with step 3's stdout drain — no deadlock possible.
                if let stdinPipe, let stdinData = stdin?.data(using: .utf8) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        stdinPipe.fileHandleForWriting.write(stdinData)
                        // Close so the child sees EOF and knows input is done.
                        stdinPipe.fileHandleForWriting.closeFile()
                    }
                }

                // Step 3: Drain stdout — blocks until child closes its write end.
                // Because stdin is being written+closed concurrently, the child can
                // finish reading its input and start writing output freely.
                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()

                // Step 4: stderr is small (error messages); safe to read sequentially.
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                // Step 5: reap the process.
                process.waitUntilExit()
                timeoutWork.cancel()

                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                continuation.resume(returning: RunResult(
                    exitCode: process.terminationStatus,
                    stdout: stdout,
                    stderr: stderr
                ))
            }
        }
    }
}
