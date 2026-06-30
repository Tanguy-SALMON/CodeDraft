import Foundation

// MARK: - NGExtractionResult

public enum NGExtractionResult: Sendable {
    /// Extraction succeeded. `folder` is the `.extracted/` dir; `focusFile` is the best file to open.
    case success(folder: URL, focusFile: URL)
    /// Extraction failed. `note` is a temp `.txt` file describing the error.
    case failure(note: URL)
}

// MARK: - NGArchiveExtractor

/// Extracts archives to a sibling `.extracted/` folder, picks the best focus file.
/// Stateless and Sendable — safe to call from any concurrency context.
public struct NGArchiveExtractor: Sendable {

    public init() {}

    // MARK: - Public API

    public func extract(_ url: URL, kind: NGBinaryKind) async -> NGExtractionResult {
        let dest = destinationFolder(for: url)

        // Reuse semantics: skip if non-stale extraction exists
        if isNonStale(dest) {
            return pickResult(in: dest, fallbackURL: url)
        }

        // Remove stale (failure-only) destination
        if FileManager.default.fileExists(atPath: dest.path) {
            try? FileManager.default.removeItem(at: dest)
        }

        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        } catch {
            return .failure(note: writeNote(
                "Could not create extraction folder: \(error.localizedDescription)", for: url))
        }

        // Extract by kind
        let extractOK: Bool
        switch kind {
        case .zip:
            extractOK = await runDitto(source: url, destination: dest)
        case .gzip:
            if url.lastPathComponent.lowercased().hasSuffix(".tar.gz") ||
               url.lastPathComponent.lowercased().hasSuffix(".tgz") {
                extractOK = await runTar(source: url, destination: dest, flags: "xzf")
            } else {
                // Plain .gz: gunzip to a named file
                let outName = url.lastPathComponent.hasSuffix(".gz")
                    ? String(url.lastPathComponent.dropLast(3))
                    : url.deletingPathExtension().lastPathComponent
                let outURL = dest.appendingPathComponent(outName)
                extractOK = await runProcess("/usr/bin/gunzip", args: ["-c", url.path], writingTo: outURL)
            }
        case .bzip2:
            if url.lastPathComponent.lowercased().contains(".tar.") ||
               url.pathExtension.lowercased() == "tbz" ||
               url.pathExtension.lowercased() == "tbz2" {
                extractOK = await runTar(source: url, destination: dest, flags: "xjf")
            } else {
                let outName = url.lastPathComponent.hasSuffix(".bz2")
                    ? String(url.lastPathComponent.dropLast(4))
                    : url.deletingPathExtension().lastPathComponent
                let outURL = dest.appendingPathComponent(outName)
                extractOK = await runProcess("/usr/bin/bzip2", args: ["-dc", url.path], writingTo: outURL)
            }
        case .tar:
            extractOK = await runTar(source: url, destination: dest, flags: "xf")
        case .xar:
            extractOK = await runDitto(source: url, destination: dest)
        case .rar, .sevenZip:
            // ditto first (handles some formats), tar as last resort
            let dittoOK = await runDitto(source: url, destination: dest)
            if dittoOK {
                extractOK = true
            } else {
                extractOK = await runTar(source: url, destination: dest, flags: "xf")
            }
        default:
            // Not an archive — shouldn't reach here
            extractOK = false
        }

        guard extractOK else {
            return .failure(note: writeNote(
                "Extraction failed for \(url.lastPathComponent). The format may be unsupported.",
                for: url))
        }

        return pickResult(in: dest, fallbackURL: url)
    }

    // MARK: - Repack support (used by P21)

    /// True when `url` is inside a `*.extracted/` folder — repack is available.
    public static func canRepack(_ url: URL?) -> Bool {
        guard let url else { return false }
        return pathContainsExtracted(url)
    }

    /// Finds the nearest `*.extracted/` ancestor of `url`.
    public static func extractedFolder(for url: URL) -> URL? {
        var current = url.deletingLastPathComponent()
        while current.pathComponents.count > 1 {
            if current.lastPathComponent.hasSuffix(".extracted") { return current }
            current = current.deletingLastPathComponent()
        }
        return nil
    }

    /// Returns the original archive URL from a `*.extracted/` folder.
    public static func originalArchiveURL(for extractedFolder: URL) -> URL {
        let name = String(extractedFolder.lastPathComponent.dropLast(".extracted".count))
        return extractedFolder.deletingLastPathComponent().appendingPathComponent(name)
    }

    // MARK: - Repack

    /// Repacks a `.extracted/` folder back into the original archive using ditto.
    /// - Parameters:
    ///   - extractedFolder: The `*.extracted/` directory to compress.
    ///   - destination: The target archive URL (the original file, overwritten).
    /// - Returns: `nil` on success, or a localised error string on failure.
    public func repack(extractedFolder: URL, to destination: URL) async -> String? {
        // Use ditto -ck to create a ZIP-compatible archive.
        // --sequesterRsrc: preserve macOS resource forks (needed for .docx round-trips).
        // --keepParent: pack the folder itself so the archive mirrors the original structure.
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: [
                "-ck",
                "--sequesterRsrc",
                "--keepParent",
                extractedFolder.path,
                destination.path,
            ]
        )
        if r.exitCode == 0 { return nil }
        return r.stderr.isEmpty
            ? "ditto exited with code \(r.exitCode)"
            : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Destination

    private func destinationFolder(for url: URL) -> URL {
        let siblingName = url.lastPathComponent + ".extracted"
        let parentDir = url.deletingLastPathComponent()

        // Try sibling first (writable parent dir)
        if FileManager.default.isWritableFile(atPath: parentDir.path) {
            return parentDir.appendingPathComponent(siblingName, isDirectory: true)
        }

        // Fall back to caches
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let hash = url.path.data(using: .utf8).map {
            $0.map { String(format: "%02x", $0) }.joined()
        } ?? UUID().uuidString
        return caches
            .appendingPathComponent("SmartBinaryOpen", isDirectory: true)
            .appendingPathComponent(hash, isDirectory: true)
    }

    // MARK: - Staleness

    /// A destination is non-stale if it contains files other than failure-note `.txt` files.
    private func isNonStale(_ folder: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path) else { return false }
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        let hasRealContent = items.contains { url in
            !url.lastPathComponent.hasPrefix("_") || !url.pathExtension.lowercased().contains("txt")
        }
        return hasRealContent && !items.isEmpty
    }

    // MARK: - Focus file selection (10-priority chain)

    private func pickResult(in folder: URL, fallbackURL: URL) -> NGExtractionResult {
        if let focus = pickFocusFile(in: folder) {
            return .success(folder: folder, focusFile: focus)
        }
        return .failure(note: writeNote(
            "No readable file found in \(fallbackURL.lastPathComponent).", for: fallbackURL))
    }

    public func pickFocusFile(in folder: URL) -> URL? {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return nil }

        let files = all.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        let readable = folder.appendingPathComponent("_readable", isDirectory: true)

        // Priority 1: _readable/*.csv
        if let csv = firstMatchIn(readable, extensions: ["csv"]) { return csv }

        // Priority 2: _readable/document.md
        let docMD = readable.appendingPathComponent("document.md")
        if fm.fileExists(atPath: docMD.path) { return docMD }

        // Priority 3: _readable/*.txt
        if let txt = firstMatchIn(readable, extensions: ["txt"]) { return txt }

        // Priority 4: _readable/slides.txt
        let slides = readable.appendingPathComponent("slides.txt")
        if fm.fileExists(atPath: slides.path) { return slides }

        // Priority 5: any _readable file
        if fm.fileExists(atPath: readable.path),
           let any = (try? fm.contentsOfDirectory(
               at: readable, includingPropertiesForKeys: nil,
               options: .skipsHiddenFiles))?.first { return any }

        // Priority 6: README / index / known text filenames
        let knownNames = ["README.md", "README.txt", "README", "index.html", "index.htm",
                          "MANIFEST.MF", "content.opf", "package.json", "Cargo.toml", "go.mod"]
        for name in knownNames {
            if let match = files.first(where: { $0.lastPathComponent == name }) { return match }
        }

        // Priority 7: known text extensions
        let textExts: Set<String> = [
            "md", "txt", "swift", "py", "js", "ts", "go", "rs", "c", "cpp",
            "h", "java", "kt", "rb", "php", "sh", "json", "yaml", "yml",
            "toml", "xml", "html", "css", "sql", "csv",
        ]
        if let match = files.first(where: { textExts.contains($0.pathExtension.lowercased()) }) {
            return match
        }

        // Priority 8: first non-binary file
        if let match = files.first(where: { !BinaryProbe.isBinary($0) }) { return match }

        // Priority 9: _binary_content.txt failure note (last resort readable artifact)
        let binaryNote = folder.appendingPathComponent("_binary_content.txt")
        if fm.fileExists(atPath: binaryNote.path) { return binaryNote }

        // Priority 10: first file of any kind
        return files.first
    }

    private func firstMatchIn(_ folder: URL, extensions exts: [String]) -> URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles) else { return nil }
        return items.first { exts.contains($0.pathExtension.lowercased()) }
    }

    // MARK: - Process helpers

    @discardableResult
    private func runDitto(source: URL, destination: URL) async -> Bool {
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", source.path, destination.path])
        return r.exitCode == 0
    }

    @discardableResult
    private func runTar(source: URL, destination: URL, flags: String) async -> Bool {
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/tar",
            arguments: [flags, source.path, "-C", destination.path])
        return r.exitCode == 0
    }

    @discardableResult
    private func runProcess(_ executable: String, args: [String], writingTo output: URL) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                let outPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = Pipe()
                do {
                    try process.run()
                    process.waitUntilExit()
                } catch {
                    cont.resume(returning: false); return
                }
                if process.terminationStatus != 0 { cont.resume(returning: false); return }
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                cont.resume(returning: (try? data.write(to: output)) != nil)
            }
        }
    }

    // MARK: - Failure note

    private func writeNote(_ message: String, for url: URL) -> URL {
        let note = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-fail-\(UUID().uuidString).txt")
        let content = """
        Archive: \(url.lastPathComponent)
        Path: \(url.path)

        \(message)
        """
        try? content.write(to: note, atomically: true, encoding: .utf8)
        return note
    }

    // MARK: - Helpers

    private static func pathContainsExtracted(_ url: URL) -> Bool {
        url.pathComponents.contains(where: { $0.hasSuffix(".extracted") })
    }
}

// MARK: - Notification name

extension Notification.Name {
    public static let ngArchiveExtracted = Notification.Name("NGArchiveExtracted")
    public static let ngRepackComplete = Notification.Name("NGRepackComplete")
}
