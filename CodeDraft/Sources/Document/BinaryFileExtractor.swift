//
//  BinaryFileExtractor.swift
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
import PDFKit
import URLUtils

// MARK: - Result type

/// The outcome of an extraction attempt.
enum ExtractionResult {

    /// Extraction succeeded; `folderURL` is the `.extracted/` directory, `focusFileURL` is the file to open first.
    case success(folderURL: URL, focusFileURL: URL)

    /// Extraction failed gracefully; `failureNoteURL` points to a `_open_failed.txt` file.
    case failure(failureNoteURL: URL)
}


// MARK: - Extractor

/// Extracts binary files into a sibling `.extracted/` folder and picks a focus file.
///
/// All I/O is performed off the main thread; callers should `await` on a background context.
/// This type is `Sendable`-compatible: it has no mutable state.
struct BinaryFileExtractor {

    // MARK: Public Interface

    /// Extracts `url` into a `.extracted/` sibling folder (or a cache fallback) and returns the result.
    ///
    /// - If the destination folder already exists, extraction is **skipped** (reuse semantics).
    /// - Never modifies the source file.
    /// - Never throws; all errors are captured into `.failure(failureNoteURL:)`.
    func extract(_ url: URL, kind: BinaryKind) async -> ExtractionResult {

        // Anti-loop guard: an already-extracted folder opens directly.
        if url.pathExtension == "extracted", (try? url.isDirectory) == true {
            return successResult(in: url)
        }

        let destination = resolveDestination(for: url)

        // Reuse an existing extraction rather than redoing the work — unless the previous attempt
        // only produced a hex dump or a failure note, in which case re-extracting may now succeed.
        if (try? destination.isDirectory) == true {
            if isStaleExtraction(destination) {
                try? FileManager.default.removeItem(at: destination)
            } else {
                return successResult(in: destination)
            }
        }

        guard (try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)) != nil else {
            return failureResult(in: .temporaryDirectory, for: url,
                                 reason: "Could not create the extraction folder.", tried: [])
        }

        switch kind {
            case .zip:
                let archiveResult = await extractArchive(url: url, destination: destination, fallbackToTar: false)
                // Sub-classify the extracted ZIP contents and produce _readable/ artifacts.
                if case .success = archiveResult {
                    let ext = url.pathExtension.lowercased()
                    let docClass = BinaryFileDetector.classifyDocument(extractedFolder: destination, ext: ext)
                    if docClass != .genericZip && docClass != .none {
                        await OfficeDocumentReader.makeReadable(extractedFolder: destination, documentClass: docClass)
                    }
                    // Re-run focus selection so _readable/ artifacts win if present.
                    return successResult(in: destination)
                }
                return archiveResult
            case .gzip:
                return await extractGzip(url: url, destination: destination)
            case .bzip2, .tar, .sevenZip, .rar, .xar:
                return await extractArchive(url: url, destination: destination, fallbackToTar: true)
            case .pdf:
                return await extractPDF(url: url, destination: destination)
            case .image:
                return await writeBinaryDump(url: url, destination: destination, label: "image")
            case .unknownBinary:
                // Legacy OLE binary documents (.doc, .xls, .ppt) are not ZIP-based but may be
                // classified as .unknownBinary. Route them through textutil for best-effort extraction.
                let ext = url.pathExtension.lowercased()
                if ext == "doc" || ext == "xls" || ext == "ppt" {
                    await OfficeDocumentReader.readLegacy(sourceURL: url, extractedFolder: destination)
                    return successResult(in: destination)
                }
                return await writeBinaryDump(url: url, destination: destination, label: "binary")
            case .gitObject:
                // Git objects are decompressed inline by DocumentController and never routed here;
                // if one slips through (decompression failed upstream), fall back to a hex dump.
                return await writeBinaryDump(url: url, destination: destination, label: "git object")
            case .text:
                return successResult(in: destination)
        }
    }


    // MARK: Focus File Selection

    /// Picks the most-readable file inside `folderURL` according to PRP priority rules.
    ///
    /// Priority (PRP 15 extended):
    /// 0. `_readable/*.csv` (alphabetical) — spreadsheets
    /// 1. `_readable/document.md` — word with headings/lists
    /// 2. `_readable/document.txt` — word plain
    /// 3. `_readable/slides.txt` — presentations
    /// 4. `_readable/page_001.txt` — PDF pages
    /// 5. Any other file in `_readable/` (alphabetical)
    /// 6. README*, index.*, document.xml, content.opf, *.md, *.txt (legacy PRP 11 named patterns)
    /// 7. First file with a known text extension, sorted alphabetically
    /// 8. First non-binary file (Layer 2 check), sorted alphabetically
    /// 9. `_binary_content.txt` if present
    /// 10. `nil` (caller should open the folder itself)
    func pickFocusFile(in folderURL: URL) -> URL? {

        // ── Priority 0–5: _readable/ subfolder artifacts ──────────────────────
        let readableDir = folderURL.appending(component: "_readable")
        if (try? readableDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            var readableFiles: [URL] = []
            if let enumerator = FileManager.default.enumerator(
                at: readableDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            ) {
                for case let fileURL as URL in enumerator where (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    readableFiles.append(fileURL)
                }
            }

            let sortedReadable = readableFiles.sorted { $0.path < $1.path }

            // Priority 0: CSV files (alphabetical — first sheet wins)
            if let csv = sortedReadable.first(where: { $0.pathExtension.lowercased() == "csv" }) {
                return csv
            }

            // Priority 1: document.md (word with markup)
            if let md = sortedReadable.first(where: { $0.lastPathComponent == "document.md" }) {
                return md
            }

            // Priority 2: document.txt (plain word)
            if let txt = sortedReadable.first(where: { $0.lastPathComponent == "document.txt" }) {
                return txt
            }

            // Priority 3: slides.txt (presentations)
            if let slides = sortedReadable.first(where: { $0.lastPathComponent == "slides.txt" }) {
                return slides
            }

            // Priority 4: page_001.txt (PDF)
            if let page = sortedReadable.first(where: { $0.lastPathComponent == "page_001.txt" }) {
                return page
            }

            // Priority 5: any other file in _readable/ (e.g. _unsupported.txt, _textutil_failed.txt)
            if let anyReadable = sortedReadable.first {
                return anyReadable
            }
        }

        // ── Priorities 6–10: legacy PRP 11 fallbacks ──────────────────────────
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .nameKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var allFiles: [URL] = []
        for case let fileURL as URL in enumerator where (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            allFiles.append(fileURL)
        }

        let sorted = allFiles.sorted { $0.path < $1.path }

        // Priority 6 — named patterns
        if let found = matchPriority6File(in: sorted) { return found }

        // Priority 7 — known text extensions
        if let found = matchPriority7File(in: sorted) { return found }

        // Priority 8 — non-binary content (Layer 2 sample)
        if let found = sorted.first(where: { BinaryFileDetector.classify($0) == .text }) {
            return found
        }

        // Priority 9 — _binary_content.txt
        if let dump = sorted.first(where: { $0.lastPathComponent == "_binary_content.txt" }) {
            return dump
        }

        return nil
    }


    /// Picks the first file in `sorted` matching priority-6 named patterns (legacy fallback).
    private func matchPriority6File(in sorted: [URL]) -> URL? {

        let priority6Patterns: [(String) -> Bool] = [
            { $0.lowercased().hasPrefix("readme") },
            { $0.lowercased().hasPrefix("index.") },
            { $0.lowercased() == "document.xml" },
            { $0.lowercased() == "content.opf" },
            { $0.lowercased().hasSuffix(".md") },
            { $0.lowercased().hasSuffix(".txt") },
        ]
        for pattern in priority6Patterns {
            if let found = sorted.first(where: { pattern($0.lastPathComponent) }) {
                return found
            }
        }
        return nil
    }


    /// Picks the first file in `sorted` that has a known text extension (priority-7 fallback).
    private func matchPriority7File(in sorted: [URL]) -> URL? {

        let textExtensions: Set<String> = [
            "swift", "m", "h", "c", "cpp", "cc", "cs", "java", "kt", "py", "rb", "js", "ts",
            "jsx", "tsx", "html", "htm", "xml", "json", "yaml", "yml", "toml", "ini", "cfg",
            "conf", "sh", "bash", "zsh", "fish", "ps1", "bat", "cmd", "r", "go", "rs", "scala",
            "clj", "lisp", "ml", "hs", "lua", "pl", "php", "css", "scss", "sass", "less",
            "tex", "rst", "org", "csv", "tsv", "log", "text", "markdown",
        ]
        return sorted.first(where: { textExtensions.contains($0.pathExtension.lowercased()) })
    }


    // MARK: Private — Extraction Helpers

    /// Whether a previous extraction folder holds only failure artifacts (a hex dump or a failure
    /// note) and no real content — meaning the earlier attempt failed and re-extracting is worth a try.
    private func isStaleExtraction(_ folder: URL) -> Bool {

        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let realContent = names.filter {
            $0 != "_binary_content.txt" && $0 != "_open_failed.txt" && !$0.hasPrefix(".")
        }
        return realContent.isEmpty && !names.isEmpty
    }


    /// Resolves the primary extraction destination: a `.extracted/` sibling of `url`.
    /// If that location is not writable, falls back to a per-file cache directory.
    private func resolveDestination(for url: URL) -> URL {

        let sibling = url.deletingLastPathComponent()
            .appending(component: url.lastPathComponent + ".extracted")

        // Use a sibling `.extracted/` folder when writable, else a per-file cache folder.
        let parent = sibling.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: parent.path) ? sibling : cacheDestination(for: url)
    }


    /// Returns a stable cache-based destination for `url`, used when the sibling location is not writable.
    private func cacheDestination(for url: URL) -> URL {

        // Simple stable hash: CRC-32-like truncated to 8 hex chars
        let crc = url.path.data(using: .utf8).map { pathData in
            pathData.reduce(UInt32(0)) { ($0 << 5) &+ $0 &+ UInt32($1) }
        }
        let hash = crc.map { String(format: "%08x", $0) } ?? "unknown"

        let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let smartBinaryDir = cacheBase.appending(component: "SmartBinaryOpen")
        return smartBinaryDir.appending(component: hash)
    }


    /// Runs `ditto -xk` to unzip into `destination`, optionally falling back to `tar`.
    private func extractArchive(url: URL, destination: URL, fallbackToTar: Bool) async -> ExtractionResult {

        let ditto = await ProcessRunner.run(executable: "/usr/bin/ditto", arguments: ["-xk", url.path, destination.path])
        if ditto.exitCode == 0 { return successResult(in: destination) }

        if fallbackToTar {
            let tar = await ProcessRunner.run(executable: "/usr/bin/tar", arguments: ["-xf", url.path, "-C", destination.path])
            if tar.exitCode == 0 { return successResult(in: destination) }
        }

        let tried = fallbackToTar ? ["ditto", "tar"] : ["ditto"]
        return failureResult(in: destination, for: url, reason: ditto.stderr, tried: tried)
    }


    /// Decompresses a gzip file.
    ///
    /// A `.tar.gz`/`.tgz` is unpacked as a tar archive; a plain single-file gzip (e.g.
    /// `dump.sql.gz`) is gunzipped to its inner file — streamed straight to disk so a multi-GB
    /// result never buffers in memory. Running the subprocess also materializes a cloud
    /// on-demand file that the in-process header read couldn't see.
    private func extractGzip(url: URL, destination: URL) async -> ExtractionResult {

        let name = url.lastPathComponent.lowercased()

        // tar inside gzip → unpack the whole archive
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz") {
            let tar = await ProcessRunner.run(executable: "/usr/bin/tar", arguments: ["-xzf", url.path, "-C", destination.path])
            if tar.exitCode == 0 { return successResult(in: destination) }
            return failureResult(in: destination, for: url, reason: tar.stderr, tried: ["tar"])
        }

        // plain single-file gzip → gunzip to the inner filename (strip the trailing .gz)
        let innerName = url.deletingPathExtension().lastPathComponent
        let outURL = destination.appending(component: innerName.isEmpty ? "decompressed" : innerName)

        let result = await runStreamingToFile(executable: "/usr/bin/gzip", arguments: ["-dc", url.path], outputFile: outURL)
        if result.exitCode == 0 {
            return .success(folderURL: destination, focusFileURL: outURL)
        }
        try? FileManager.default.removeItem(at: outURL)  // discard a partial/failed decompress
        return failureResult(in: destination, for: url, reason: result.stderr, tried: ["gzip"])
    }


    /// Runs `executable` with its standard output written directly to `outputFile`, so large
    /// output is streamed to disk rather than buffered in memory. Returns the exit code and stderr.
    private func runStreamingToFile(executable: String, arguments: [String], outputFile: URL) async -> (exitCode: Int32, stderr: String) {

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                FileManager.default.createFile(atPath: outputFile.path, contents: nil)
                guard let outHandle = try? FileHandle(forWritingTo: outputFile) else {
                    return continuation.resume(returning: (-1, "Could not create the output file."))
                }
                defer { try? outHandle.close() }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.standardOutput = outHandle
                let stderrPipe = Pipe()
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    return continuation.resume(returning: (-1, error.localizedDescription))
                }

                // Draining stderr to EOF also waits for the process to finish.
                let stderr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, stderr))
            }
        }
    }


    /// Extracts PDF text page-by-page using PDFKit.
    private func extractPDF(url: URL, destination: URL) async -> ExtractionResult {

        guard let pdf = PDFDocument(url: url) else {
            return failureResult(in: destination, for: url,
                                 reason: "PDFKit could not open the file (it may be encrypted or corrupt).",
                                 tried: ["PDFKit"])
        }

        let pageCount = pdf.pageCount
        var totalWordCount = 0
        var wroteAnyPage = false

        for pageIndex in 0..<pageCount {
            guard let page = pdf.page(at: pageIndex) else { continue }
            let pageText = page.string ?? ""
            totalWordCount += pageText.split(separator: " ").count

            let pageNumber = String(format: "%03d", pageIndex + 1)
            let pageFile = destination.appending(component: "page_\(pageNumber).txt")

            // Skip pages that cannot be written; continue with the rest.
            if (try? pageText.write(to: pageFile, atomically: true, encoding: .utf8)) != nil {
                wroteAnyPage = true
            }
        }

        // Write _toc.txt summary
        let toc = """
            PDF: \(url.lastPathComponent)
            Pages: \(pageCount)
            Total words (approx): \(totalWordCount)
            Extracted: \(ISO8601DateFormatter().string(from: Date()))
            """
        let tocFile = destination.appending(component: "_toc.txt")
        try? toc.write(to: tocFile, atomically: true, encoding: .utf8)

        // If no pages were extracted (e.g. image-only PDF), produce hex dump
        if !wroteAnyPage {
            return await writeBinaryDump(url: url, destination: destination, label: "image-only PDF")
        }

        // Focus: _toc.txt first, then page_001.txt
        return .success(folderURL: destination, focusFileURL: tocFile)
    }


    /// Writes a `_binary_content.txt` hex+ASCII dump into `destination`.
    private func writeBinaryDump(url: URL, destination: URL, label: String) async -> ExtractionResult {

        let dumpFile = destination.appending(component: "_binary_content.txt")
        let headerData = readHeader(of: url, maxBytes: 4096)

        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { "\($0) bytes" } ?? "unknown"
        let magicHex = BinaryFileDetector.magicBytes(of: url).map { hexString($0) } ?? "n/a"

        let output = """
            File: \(url.lastPathComponent)
            Size: \(fileSize)
            Kind: \(label)
            Magic: \(magicHex)

            --- First \(headerData.count) bytes (hex + ASCII) ---
            \(hexDump(headerData))
            """

        try? output.write(to: dumpFile, atomically: true, encoding: .utf8)
        return .success(folderURL: destination, focusFileURL: dumpFile)
    }


    /// Reads up to `maxBytes` bytes from the start of `url`, or empty data on failure.
    private func readHeader(of url: URL, maxBytes: Int) -> Data {

        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxBytes)) ?? Data()
    }


    // MARK: Private — Utility Helpers

    /// Returns an `ExtractionResult.success` with the best focus file in `folderURL`.
    private func successResult(in folderURL: URL) -> ExtractionResult {

        .success(folderURL: folderURL, focusFileURL: pickFocusFile(in: folderURL) ?? folderURL)
    }


    /// Writes a `_open_failed.txt` note into `destination` and returns a `.failure` result.
    private func failureResult(in destination: URL, for url: URL, reason: String, tried: [String]) -> ExtractionResult {

        let note = destination.appending(component: "_open_failed.txt")
        let tools = tried.isEmpty ? "none" : tried.joined(separator: ", ")
        let magicHex = BinaryFileDetector.magicBytes(of: url).map { hexString($0) } ?? "n/a"

        let content = """
            Could not extract: \(url.lastPathComponent)
            Magic (first bytes): \(magicHex)
            Tried: \(tools)
            Reason: \(reason.isEmpty ? "unknown" : reason)

            To open this file, try:
              • The Unarchiver (free, Mac App Store) — supports RAR, 7z, and many more
              • Keka — another excellent free archiver
            """
        try? content.write(to: note, atomically: true, encoding: .utf8)
        return .failure(failureNoteURL: note)
    }


    // MARK: Private — Formatting

    /// Returns a short hex string for `data` (e.g. "50 4B 03 04").
    private func hexString(_ data: Data) -> String {

        data.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
    }


    /// Returns a hex+ASCII dump string for `data`, formatted like xxd.
    private func hexDump(_ data: Data) -> String {

        let bytesPerRow = 16
        var lines: [String] = []

        var offset = 0
        while offset < data.count {
            let end = min(offset + bytesPerRow, data.count)
            let row = data[data.startIndex + offset ..< data.startIndex + end]

            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = row.map { ($0 >= 0x20 && $0 < 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()

            let hexPadded = hex.padding(toLength: bytesPerRow * 3 - 1, withPad: " ", startingAt: 0)
            lines.append(String(format: "%04X:  %@  %@", offset, hexPadded, ascii))

            offset += bytesPerRow
        }

        return lines.joined(separator: "\n")
    }
}
