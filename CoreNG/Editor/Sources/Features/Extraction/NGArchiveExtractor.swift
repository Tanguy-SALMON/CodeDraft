import Foundation

// MARK: - NGExtractionResult

public enum NGExtractionResult: Sendable {
    /// Extraction succeeded. `folder` is the `.extracted/` dir; `focusFile` is the best file
    /// to open in the editor, or `nil` when no single file stands out (the folder tree is
    /// still shown in the navigator so the user can browse it).
    case success(folder: URL, focusFile: URL?)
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
        // Cloud files (iCloud / OneDrive File Provider) can be dataless placeholders. Force a
        // full download before we hand the path to a command-line tool that expects a complete
        // local file — otherwise gunzip/tar read a truncated stream and fail.
        Self.ensureDownloaded(url)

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
                // Plain .gz: decompress to a named file. We feed the bytes via stdin (see
                // runDecompressStdin) so the child never opens the source path — that both
                // avoids the pipe deadlock on a multi-GB dump and sidesteps TCC denials when
                // the file lives in a protected cloud folder (OneDrive/iCloud CloudStorage).
                let outURL = dest.appendingPathComponent(decompressedName(for: url, dropping: ".gz"))
                extractOK = await runDecompressStdin("/usr/bin/gzip", args: ["-dc"],
                                                     source: url, writingTo: outURL)
            }
        case .bzip2:
            if url.lastPathComponent.lowercased().contains(".tar.") ||
               url.pathExtension.lowercased() == "tbz" ||
               url.pathExtension.lowercased() == "tbz2" {
                extractOK = await runTar(source: url, destination: dest, flags: "xjf")
            } else {
                let outURL = dest.appendingPathComponent(decompressedName(for: url, dropping: ".bz2"))
                extractOK = await runDecompressStdin("/usr/bin/bzip2", args: ["-dc"],
                                                     source: url, writingTo: outURL)
            }
        case .tar:
            extractOK = await runTar(source: url, destination: dest, flags: "xf")
        case .xar:
            extractOK = await runDitto(source: url, destination: dest)
        case .rar:
            // Try unrar (Homebrew/user-installed) first; fall back to a descriptive note.
            extractOK = await runRar(source: url, destination: dest)
        case .sevenZip:
            // Try 7z (Homebrew/user-installed) first; fall back to a descriptive note.
            extractOK = await run7z(source: url, destination: dest)
        default:
            // Not an archive — shouldn't reach here
            extractOK = false
        }

        guard extractOK else {
            return .failure(note: writeNote(
                """
                Extraction failed for \(url.lastPathComponent).

                Diagnostics (what the app could actually see):
                \(Self.diagnose(url))

                If "open error" mentions permission, macOS is blocking the app from reading this
                cloud folder (~/Library/CloudStorage). Grant CodeDraft access under System Settings
                ▸ Privacy & Security ▸ Files and Folders (or Full Disk Access), or move/copy the
                archive to a local folder (e.g. ~/Downloads) and open it there.
                """,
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

    /// Repacks a `.extracted/` folder back into the original archive, **matching the original
    /// format** — a `.gz` recompresses as gzip, a `.tar.gz` as a gzipped tar, a `.zip` (and the
    /// office/xar family) as a ditto ZIP. This is what makes the round-trip lossless: repacking
    /// a `.gz` as a ZIP (the old behaviour) would silently corrupt the file.
    /// - Returns: `nil` on success, or a localised error string on failure.
    public func repack(extractedFolder: URL, to destination: URL) async -> String? {
        let name = destination.lastPathComponent.lowercased()

        // Tar families (compressed or not): pack the folder's *contents* back into a tarball.
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz") {
            return await repackTar(extractedFolder, to: destination, flags: "czf")
        }
        if name.hasSuffix(".tar.bz2") || name.hasSuffix(".tbz") || name.hasSuffix(".tbz2") {
            return await repackTar(extractedFolder, to: destination, flags: "cjf")
        }
        if name.hasSuffix(".tar") {
            return await repackTar(extractedFolder, to: destination, flags: "cf")
        }

        // Single-file compressors: the folder holds exactly the one decompressed file.
        if name.hasSuffix(".gz") {
            return await repackSingleFile(extractedFolder, to: destination, tool: "/usr/bin/gzip")
        }
        if name.hasSuffix(".bz2") {
            return await repackSingleFile(extractedFolder, to: destination, tool: "/usr/bin/bzip2")
        }

        // Default: ZIP-compatible family (zip / xar / docx / xlsx / …) via ditto.
        // --sequesterRsrc: preserve macOS resource forks (needed for .docx round-trips).
        // --keepParent: pack the folder itself so the archive mirrors the original structure.
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: ["-ck", "--sequesterRsrc", "--keepParent",
                        extractedFolder.path, destination.path])
        if r.exitCode == 0 { return nil }
        return r.stderr.isEmpty
            ? "ditto exited with code \(r.exitCode)"
            : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Recompress the single decompressed file inside a `.gz`/`.bz2` extraction back to the
    /// original path (`tool -c <file> > destination`).
    private func repackSingleFile(_ folder: URL, to destination: URL, tool: String) async -> String? {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        // The decompressed payload is the largest regular, non-note file.
        let files = items.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                && !$0.lastPathComponent.hasPrefix("_")
        }
        guard let src = files.max(by: { fileSize($0) < fileSize($1) }) else {
            return "No decompressed file was found to repack."
        }
        return await runProcess(tool, args: ["-c", src.path], writingTo: destination)
            ? nil
            : "\(URL(fileURLWithPath: tool).lastPathComponent) failed to recompress \(src.lastPathComponent)."
    }

    /// Repack a tar-family archive from the extracted folder's contents.
    private func repackTar(_ folder: URL, to destination: URL, flags: String) async -> String? {
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/tar",
            arguments: [flags, destination.path, "-C", folder.path, "."])
        return r.exitCode == 0
            ? nil
            : (r.stderr.isEmpty ? "tar exited with code \(r.exitCode)"
                                : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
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
        // Best-effort focus file for the editor (may be nil for e.g. a nested project zip).
        let focus = pickFocusFile(in: folder)
        // Succeed whenever extraction produced anything to browse — the navigator shows the
        // folder tree even when no single "focus" file stands out.
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        if !items.isEmpty {
            return .success(folder: folder, focusFile: focus)
        }
        return .failure(note: writeNote(
            "Nothing could be extracted from \(fallbackURL.lastPathComponent).", for: fallbackURL))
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

    /// Runs `executable args…` and streams its stdout straight into `output`.
    ///
    /// The stdout is redirected to the output file handle directly — NOT through an in-memory
    /// `Pipe`. A multi-GB SQL dump would either blow up memory or, worse, deadlock: the 64 KB
    /// pipe fills, the child blocks on write, and `waitUntilExit()` never returns. Streaming to
    /// the file removes both failure modes and keeps memory flat regardless of dump size.
    @discardableResult
    private func runProcess(_ executable: String, args: [String], writingTo output: URL) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                fm.createFile(atPath: output.path, contents: nil)
                guard let outHandle = try? FileHandle(forWritingTo: output) else {
                    cont.resume(returning: false); return
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                process.standardOutput = outHandle   // stream directly to disk
                // Leave stderr inheriting the app's — decompressor errors are one-liners.
                do {
                    try process.run()
                    process.waitUntilExit()
                } catch {
                    try? outHandle.close()
                    try? fm.removeItem(at: output)
                    cont.resume(returning: false); return
                }
                try? outHandle.close()
                let ok = process.terminationStatus == 0
                if !ok { try? fm.removeItem(at: output) }   // don't leave a partial file behind
                cont.resume(returning: ok)
            }
        }
    }

    /// The decompressed output filename for a single-file compressor. Strips the compression
    /// suffix when present (`magento_stg.sql.gz` → `magento_stg.sql`); for a *renamed* archive
    /// with an unrelated extension it falls back to the base name plus `.out`.
    private func decompressedName(for url: URL, dropping suffix: String) -> String {
        let name = url.lastPathComponent
        if name.lowercased().hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        let base = url.deletingPathExtension().lastPathComponent
        return base.isEmpty ? "\(name).out" : "\(base).out"
    }

    /// Runs a stream decompressor (`gzip -dc` / `bzip2 -dc`) reading the *source file from
    /// stdin* and writing the decompressed result straight to `output`.
    ///
    /// The app reads `source` itself (it holds the user's file grant) and pumps the bytes into
    /// the child's stdin on a background queue, while the child's stdout streams directly to the
    /// output file. Nothing is buffered in memory, there is no pipe-fill deadlock (stdout is a
    /// file, not a pipe), and the child never opens the protected path — so a TCC-guarded cloud
    /// folder can't deny it.
    @discardableResult
    private func runDecompressStdin(_ executable: String, args: [String],
                                    source: URL, writingTo output: URL) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                fm.createFile(atPath: output.path, contents: nil)
                guard let outHandle = try? FileHandle(forWritingTo: output),
                      let inHandle = try? FileHandle(forReadingFrom: source) else {
                    try? fm.removeItem(at: output)
                    cont.resume(returning: false); return
                }
                let stdinPipe = Pipe()
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                process.standardInput = stdinPipe
                process.standardOutput = outHandle

                // Pump source → child stdin on a background queue (1 MB chunks).
                let feeder = DispatchQueue(label: "ng.decompress.feeder")
                feeder.async {
                    let w = stdinPipe.fileHandleForWriting
                    while let chunk = try? inHandle.read(upToCount: 1 << 20), !chunk.isEmpty {
                        do { try w.write(contentsOf: chunk) }
                        catch { break }   // child exited early (bad stream) → stop feeding
                    }
                    try? w.close()
                    try? inHandle.close()
                }

                do { try process.run(); process.waitUntilExit() }
                catch {
                    try? outHandle.close(); feeder.sync {}
                    try? fm.removeItem(at: output)
                    cont.resume(returning: false); return
                }
                feeder.sync {}   // let the feeder finish / close stdin
                try? outHandle.close()
                let ok = process.terminationStatus == 0
                if !ok { try? fm.removeItem(at: output) }
                cont.resume(returning: ok)
            }
        }
    }

    /// A read-access probe used in the failure note — tells us whether the app could even open
    /// the file (distinguishes a TCC/cloud-permission denial from a real decompressor error).
    private static func diagnose(_ url: URL) -> String {
        let fm = FileManager.default
        var lines: [String] = []
        lines.append("exists: \(fm.fileExists(atPath: url.path))")
        lines.append("isReadable(access): \(fm.isReadableFile(atPath: url.path))")
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            lines.append("size: \((attrs[.size] as? Int) ?? -1) bytes")
        } else {
            lines.append("stat error: \(String(cString: strerror(errno)))")
        }
        do {
            let fh = try FileHandle(forReadingFrom: url)
            defer { try? fh.close() }
            let d = (try? fh.read(upToCount: 4)) ?? Data()
            lines.append("first bytes: \(d.map { String(format: "%02X", $0) }.joined(separator: " ")) "
                + "(1F 8B = valid gzip)")
        } catch {
            lines.append("open error: \(error.localizedDescription)")
        }
        if let v = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) {
            lines.append("cloud item: \(v.isUbiquitousItem ?? false), "
                + "download status: \(v.ubiquitousItemDownloadingStatus?.rawValue ?? "n/a")")
        }
        return lines.joined(separator: "\n")
    }

    /// Best-effort: fault a cloud placeholder fully onto disk before extraction.
    private static func ensureDownloaded(_ url: URL) {
        // iCloud hint (harmless / no-op for other providers).
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        // A coordinated read makes the File Provider (iCloud, OneDrive, Dropbox) materialise the
        // item. We stream through it in chunks to force a full download without buffering it all.
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            guard let fh = try? FileHandle(forReadingFrom: readURL) else { return }
            defer { try? fh.close() }
            while let chunk = try? fh.read(upToCount: 4 << 20), !chunk.isEmpty {}
        }
    }

    @discardableResult
    private func runRar(source: URL, destination: URL) async -> Bool {
        // Resolve unrar via common install paths (Homebrew arm64 / x86_64 / user-local)
        let candidates = [
            "/opt/homebrew/bin/unrar",
            "/usr/local/bin/unrar",
            "/usr/bin/unrar",
        ]
        if let unrar = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let r = await ExtractionProcessRunner.run(executable: unrar,
                                                      arguments: ["x", "-y", source.path, destination.path + "/"])
            if r.exitCode == 0 { return true }
        }
        // No unrar available — write a descriptive note and report failure
        let noteURL = destination.appendingPathComponent("_open_failed.txt")
        let magic = NGArchiveExtractor.magicHexString(of: source)
        let note = """
        Could not extract: \(source.lastPathComponent)
        Magic (first bytes): \(magic)
        Tried: unrar

        To open this RAR file, try:
          - Install unrar via Homebrew: brew install rar
          - The Unarchiver (free, Mac App Store) supports RAR and many more
          - Keka is another excellent free archiver
        """
        try? note.write(to: noteURL, atomically: true, encoding: .utf8)
        return false
    }

    @discardableResult
    private func run7z(source: URL, destination: URL) async -> Bool {
        // Resolve 7z via common install paths
        let candidates = [
            "/opt/homebrew/bin/7z",
            "/usr/local/bin/7z",
            "/opt/homebrew/bin/7za",
            "/usr/local/bin/7za",
        ]
        if let sevenZ = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let r = await ExtractionProcessRunner.run(executable: sevenZ,
                                                      arguments: ["x", source.path, "-o" + destination.path, "-y"])
            if r.exitCode == 0 { return true }
        }
        // No 7z available — write a descriptive note and report failure
        let noteURL = destination.appendingPathComponent("_open_failed.txt")
        let magic = NGArchiveExtractor.magicHexString(of: source)
        let note = """
        Could not extract: \(source.lastPathComponent)
        Magic (first bytes): \(magic)
        Tried: 7z

        To open this 7-Zip file, try:
          - Install p7zip via Homebrew: brew install p7zip
          - The Unarchiver (free, Mac App Store) supports 7z and many more
          - Keka is another excellent free archiver
        """
        try? note.write(to: noteURL, atomically: true, encoding: .utf8)
        return false
    }

    /// Returns the first 8 bytes of `url` as a hex string (e.g. "50 4B 03 04 ..."), or "n/a".
    private static func magicHexString(of url: URL) -> String {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "n/a" }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: 8)) ?? Data()
        return data.map { String(format: "%02X", $0) }.joined(separator: " ")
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
