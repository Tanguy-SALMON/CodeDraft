import Foundation

// MARK: - FormatterError

public enum FormatterError: Error, CustomStringConvertible {
    case toolNotFound(String)
    case exitFailure(Int32, stderr: String)
    case outputDecodingFailed
    case nativeParseError(String)

    public var description: String {
        switch self {
        case .toolNotFound(let name):
            return "Formatter '\(name)' not found. Install it and try again."
        case .exitFailure(let code, let stderr):
            return "Formatter exited with code \(code): \(stderr.isEmpty ? "(no output)" : stderr)"
        case .outputDecodingFailed:
            return "Formatter output could not be decoded as UTF-8."
        case .nativeParseError(let detail):
            return "Parse error: \(detail)"
        }
    }
}

// MARK: - ExternalFormatter

/// Runs external formatter tools (prettier, clang-format, php-cs-fixer) via Foundation.Process.
/// Binary resolution uses `$SHELL -ilc 'command -v ...'` — never hardcodes /opt/homebrew or any prefix.
public enum ExternalFormatter {

    // MARK: - Public entry point

    /// Format `source` using the given strategy. Returns the formatted string or throws `FormatterError`.
    public static func format(_ source: String, strategy: FormatterStrategy) async throws -> String {
        switch strategy {
        case .nativeXML:
            return try formatXML(source)
        case .nativeJSON:
            return try formatJSON(source)
        case .prettier(let args):
            return try await runPrettier(source: source, extraArgs: args)
        case .clangFormat:
            return try await runClangFormat(source: source)
        case .phpCsFixer:
            return try await runPhpCsFixer(source: source)
        case .unsupported(let reason):
            throw FormatterError.toolNotFound(reason)
        }
    }

    // MARK: - Native formatters

    static func formatXML(_ source: String) throws -> String {
        // Round-trip via XMLDocument for pretty-printing
        guard let data = source.data(using: .utf8) else {
            throw FormatterError.nativeParseError("Could not encode source as UTF-8.")
        }
        do {
            let doc = try XMLDocument(data: data, options: [.nodePrettyPrint])
            return doc.xmlString(options: [.nodePrettyPrint])
        } catch {
            throw FormatterError.nativeParseError(error.localizedDescription)
        }
    }

    static func formatJSON(_ source: String) throws -> String {
        guard let data = source.data(using: .utf8) else {
            throw FormatterError.nativeParseError("Could not encode source as UTF-8.")
        }
        do {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            guard let result = String(data: pretty, encoding: .utf8) else {
                throw FormatterError.outputDecodingFailed
            }
            return result
        } catch let fe as FormatterError {
            throw fe
        } catch {
            throw FormatterError.nativeParseError(error.localizedDescription)
        }
    }

    // MARK: - External tool: prettier

    static func runPrettier(source: String, extraArgs: [String]) async throws -> String {
        let binary = try await resolveBinary("prettier")
        // prettier reads from stdin when given --stdin-filepath (determines parser by filename).
        // We pass parser explicitly via extraArgs so no temp file is needed.
        var args = ["--stdin-filepath", "input"] + extraArgs
        return try await runProcess(binary: binary, args: args, stdin: source)
    }

    // MARK: - External tool: clang-format

    static func runClangFormat(source: String) async throws -> String {
        let binary = try await resolveBinary("clang-format")
        return try await runProcess(binary: binary, args: [], stdin: source)
    }

    // MARK: - External tool: php-cs-fixer

    static func runPhpCsFixer(source: String) async throws -> String {
        // php-cs-fixer can't read from stdin; write to a temp file, fix in place, read back.
        let binary = try await resolveBinary("php-cs-fixer")
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("reformat-\(UUID().uuidString).php")
        try source.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let args = ["fix", tmp.path, "--using-cache=no", "--rules=@PSR12", "--quiet"]
        _ = try await runProcess(binary: binary, args: args, stdin: nil)
        guard let result = try? String(contentsOf: tmp, encoding: .utf8) else {
            throw FormatterError.outputDecodingFailed
        }
        return result
    }

    // MARK: - Binary resolution

    /// Resolves a tool name via the user's interactive login shell
    /// (`$SHELL -ilc 'command -v <name>'`). Never hardcodes /opt/homebrew or any prefix.
    static func resolveBinary(_ name: String) async throws -> String {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: shell)
        probe.arguments = ["-ilc", "command -v \(name)"]

        let outPipe = Pipe()
        probe.standardOutput = outPipe
        probe.standardError = Pipe()   // suppress interactive-shell noise

        do { try probe.run() } catch {
            throw FormatterError.toolNotFound(name)
        }
        let data = try outPipe.fileHandleForReading.readToEnd() ?? Data()
        probe.waitUntilExit()

        let resolved = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !resolved.isEmpty else {
            throw FormatterError.toolNotFound(name)
        }
        return resolved
    }

    // MARK: - Process runner

    /// Runs a process with optional stdin, returns stdout as String.
    static func runProcess(binary: String, args: [String], stdin: String?) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()

        if let input = stdin, let data = input.data(using: .utf8) {
            inPipe.fileHandleForWriting.write(data)
        }
        try? inPipe.fileHandleForWriting.close()

        let outData = try outPipe.fileHandleForReading.readToEnd() ?? Data()
        let errData = try errPipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()

        let status = process.terminationStatus
        guard status == 0 else {
            let stderr = String(data: errData, encoding: .utf8) ?? ""
            throw FormatterError.exitFailure(status, stderr: stderr)
        }

        guard let result = String(data: outData, encoding: .utf8) else {
            throw FormatterError.outputDecodingFailed
        }
        return result
    }
}
