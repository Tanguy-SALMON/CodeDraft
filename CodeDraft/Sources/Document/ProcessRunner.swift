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
}
