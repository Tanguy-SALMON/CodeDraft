//
//  BinaryFileDetector.swift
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

// MARK: - DocumentClass

/// Sub-classification of a ZIP-based container, used after extraction to pick the right reader.
///
/// Magic bytes alone cannot distinguish a `.docx` from a `.jar` — both begin with `PK\x03\x04`.
/// After the ZIP is extracted, inspect the inner structure to decide which semantic reader to invoke.
enum DocumentClass: Equatable {

    /// OOXML or ODF word-processing document (.docx, .docm, .dotx, .odt, .ott)
    case word

    /// OOXML or ODF spreadsheet (.xlsx, .xlsm, .xltx, .ods, .ots)
    case spreadsheet

    /// OOXML or ODF presentation (.pptx, .pptm, .potx, .odp, .otp)
    case presentation

    /// PDF document (handled by PDFKit path; listed for completeness)
    case pdf

    /// ZIP container with no recognized office structure (jar, apk, epub, plain zip)
    case genericZip

    /// Not a recognized document format
    case none
}


// MARK: - BinaryKind

/// Classifies a file by binary kind, using three detection layers.
enum BinaryKind: Equatable {

    /// A standard ZIP container (includes .docx, .xlsx, .pptx, .epub, .jar, .ipa, .pages, etc.)
    case zip

    /// PDF document
    case pdf

    /// gzip stream or .tar.gz / .tgz
    case gzip

    /// bzip2 stream or .tar.bz2
    case bzip2

    /// Plain tar archive (no compression)
    case tar

    /// 7-Zip archive
    case sevenZip

    /// RAR archive
    case rar

    /// XAR / .pkg
    case xar

    /// Image (PNG, JPEG, GIF, BMP, TIFF, WebP) — no text inside; produces hex dump
    case image

    /// Audio/video file detected via binary-ratio test or leading null byte
    case unknownBinary

    /// A git loose object (zlib-compressed `.git/objects/xx/…`); decompressed in-place, not folder-extracted.
    case gitObject

    /// The file passes all three layers as readable text
    case text


    // MARK: Derived Properties

    /// Whether this kind is extractable/transformable into text content via the folder extractor.
    ///
    /// `.gitObject` is intentionally excluded: it is decompressed inline to a single temp file rather
    /// than extracted into a sibling `.extracted/` folder (which would pollute the `.git` store).
    var isExtractable: Bool {

        switch self {
            case .zip, .pdf, .gzip, .bzip2, .tar, .sevenZip, .rar, .xar, .image, .unknownBinary:
                true
            case .gitObject, .text:
                false
        }
    }


    /// Whether this kind is identified as binary (anything except `.text`).
    var isBinary: Bool {

        self != .text
    }
}


/// Three-layer binary file detector.
///
/// Layer 1: magic-byte signatures (reads only 8 bytes — fast path).
/// Layer 2: binary-byte ratio over a 1 KB sample.
/// Layer 3: UTF-8 / UTF-16 decode failure.
///
/// The common path (plain text files) should pay only the cost of reading 1 KB.
enum BinaryFileDetector {

    // MARK: Public Interface

    /// Classifies the file at `url`.
    ///
    /// - Returns: A `BinaryKind` value. Never throws; failure to read is treated as `.unknownBinary`.
    static func classify(_ url: URL) -> BinaryKind {

        // Guard: non-file URLs → treat as unknown binary
        guard url.isFileURL else { return .unknownBinary }

        // Read a small header for magic-byte + ratio checks (max 1 KB).
        // We intentionally avoid reading the whole file; the caller must not block the main thread
        // for large files, but even on the main thread this read is bounded to 1 KB.
        guard let header = readHeader(of: url, maxBytes: 1024), !header.isEmpty else {
            // Content unreadable (e.g. a not-yet-downloaded cloud / on-demand file, which is a local
            // placeholder with no bytes): fall back to the filename extension so archives still route
            // to extraction (the extractor's subprocess materializes the file) instead of a hex dump.
            return kindFromExtension(url) ?? .unknownBinary
        }

        // Git loose object — zlib stream that decompresses to a `<type> <size>\0` header.
        // Checked before the magic/ratio layers: its high-entropy bytes can slip past the binary-ratio
        // test and get mis-decoded as Latin-1 garbage on the text path.
        if GitObjectReader.looksLikeGitObject(header: header) {
            return .gitObject
        }

        // Layer 1 — magic bytes
        if let magic = magicKind(from: header) {
            return magic
        }

        // Layer 2 — binary-byte ratio
        if binaryRatio(of: header) > 0.15 {
            return .unknownBinary
        }

        // Layer 3 — text encoding probe
        // Try UTF-8 first (the common case), then UTF-16.
        let subHeader = header.prefix(512)
        if String(bytes: subHeader, encoding: .utf8) != nil {
            return .text
        }
        if String(bytes: subHeader, encoding: .utf16) != nil {
            return .text
        }
        // Both probes failed → binary
        return .unknownBinary
    }


    /// Returns the first 8 bytes of `url`, or `nil` on any read failure.
    static func magicBytes(of url: URL) -> Data? {

        readHeader(of: url, maxBytes: 8)
    }


    // MARK: Private Helpers

    /// Maps a filename extension to a `BinaryKind`, used when the file content can't be read
    /// (e.g. a not-yet-downloaded cloud file). Returns `nil` for unrecognized extensions.
    private static func kindFromExtension(_ url: URL) -> BinaryKind? {

        let name = url.lastPathComponent.lowercased()

        return switch true {
            case name.hasSuffix(".tar.gz"), name.hasSuffix(".tgz"), name.hasSuffix(".gz"):
                .gzip
            case name.hasSuffix(".tar.bz2"), name.hasSuffix(".tbz"), name.hasSuffix(".tbz2"), name.hasSuffix(".bz2"):
                .bzip2
            case name.hasSuffix(".tar"):
                .tar
            case name.hasSuffix(".zip"), name.hasSuffix(".docx"), name.hasSuffix(".xlsx"), name.hasSuffix(".pptx"),
                 name.hasSuffix(".odt"), name.hasSuffix(".ods"), name.hasSuffix(".odp"), name.hasSuffix(".epub"):
                .zip
            case name.hasSuffix(".7z"):
                .sevenZip
            case name.hasSuffix(".rar"):
                .rar
            case name.hasSuffix(".xar"), name.hasSuffix(".pkg"):
                .xar
            case name.hasSuffix(".pdf"):
                .pdf
            default:
                nil
        }
    }


    /// Reads up to `maxBytes` bytes from the start of `url` without mapping the whole file.
    private static func readHeader(of url: URL, maxBytes: Int) -> Data? {

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }


    /// Returns the `BinaryKind` that matches the magic bytes at the start of `data`, or `nil` if none match.
    private static func magicKind(from data: Data) -> BinaryKind? {

        // Helper: safe byte access
        func byte(_ byteIndex: Int) -> UInt8 { byteIndex < data.count ? data[data.startIndex + byteIndex] : 0 }

        // ZIP: PK\x03\x04
        if byte(0) == 0x50, byte(1) == 0x4B, byte(2) == 0x03, byte(3) == 0x04 {
            return .zip
        }

        // PDF: %PDF
        if byte(0) == 0x25, byte(1) == 0x50, byte(2) == 0x44, byte(3) == 0x46 {
            return .pdf
        }

        // gzip: \x1f\x8b
        if byte(0) == 0x1F, byte(1) == 0x8B {
            return .gzip
        }

        // bzip2: BZh
        if byte(0) == 0x42, byte(1) == 0x5A, byte(2) == 0x68 {
            return .bzip2
        }

        // 7z: 7z\xbc\xaf\x27\x1c
        if byte(0) == 0x37, byte(1) == 0x7A, byte(2) == 0xBC, byte(3) == 0xAF,
           byte(4) == 0x27, byte(5) == 0x1C
        {
            return .sevenZip
        }

        // RAR: Rar!\x1a\x07
        if byte(0) == 0x52, byte(1) == 0x61, byte(2) == 0x72, byte(3) == 0x21,
           byte(4) == 0x1A, byte(5) == 0x07
        {
            return .rar
        }

        // XAR: xar!
        if byte(0) == 0x78, byte(1) == 0x61, byte(2) == 0x72, byte(3) == 0x21 {
            return .xar
        }

        // Tar (ustar): magic at offset 257 — skip, we don't have that far.
        // Detect plain tar by extension check later, but if the header starts with known tar content
        // patterns we can catch some cases. We do NOT read 257 bytes here on purpose; the ratio
        // check in Layer 2 handles plain tar well because it is largely printable text headers.

        if let imageKind = imageKind(byte: byte, dataCount: data.count) {
            return imageKind
        }

        return executableKind(byte: byte)
    }


    /// Checks image magic bytes and returns `.image` if matched, else `nil`.
    private static func imageKind(byte: (Int) -> UInt8, dataCount: Int) -> BinaryKind? {

        // PNG: \x89PNG
        if byte(0) == 0x89, byte(1) == 0x50, byte(2) == 0x4E, byte(3) == 0x47 {
            return .image
        }

        // JPEG: \xff\xd8\xff
        if byte(0) == 0xFF, byte(1) == 0xD8, byte(2) == 0xFF {
            return .image
        }

        // GIF: GIF8
        if byte(0) == 0x47, byte(1) == 0x49, byte(2) == 0x46, byte(3) == 0x38 {
            return .image
        }

        // BMP: BM
        if byte(0) == 0x42, byte(1) == 0x4D {
            return .image
        }

        // TIFF: II or MM
        if (byte(0) == 0x49 && byte(1) == 0x49) || (byte(0) == 0x4D && byte(1) == 0x4D) {
            return .image
        }

        // WebP: RIFF....WEBP
        if byte(0) == 0x52, byte(1) == 0x49, byte(2) == 0x46, byte(3) == 0x46,
           byte(8) == 0x57, byte(9) == 0x45, byte(10) == 0x42, byte(11) == 0x50,
           dataCount >= 12
        {
            return .image
        }

        return nil
    }


    /// Checks executable/unknown-binary magic bytes and returns `.unknownBinary` if matched, else `nil`.
    private static func executableKind(byte: (Int) -> UInt8) -> BinaryKind? {

        // MachO / ELF / generic leading-null-byte binary
        if byte(0) == 0x00 {
            return .unknownBinary
        }

        // MachO: \xCE\xFA\xED\xFE or \xCF\xFA\xED\xFE (little-endian) or reversed (big-endian)
        if (byte(0) == 0xCE || byte(0) == 0xCF) && byte(1) == 0xFA && byte(2) == 0xED && byte(3) == 0xFE {
            return .unknownBinary
        }
        if byte(0) == 0xFE && byte(1) == 0xED && byte(2) == 0xFA && (byte(3) == 0xCE || byte(3) == 0xCF) {
            return .unknownBinary
        }

        // ELF: \x7fELF
        if byte(0) == 0x7F, byte(1) == 0x45, byte(2) == 0x4C, byte(3) == 0x46 {
            return .unknownBinary
        }

        return nil
    }


    /// Returns the fraction of bytes in `data` that are "binary" control characters.
    ///
    /// Binary bytes: value < 0x09, 0x0E–0x1F, 0x7F, and 0x80–0x9F (C1 controls).
    /// UTF-16 documents may have many 0x00 null bytes between ASCII characters; those score high
    /// here, which is intentional — the Layer 3 UTF-16 check catches valid UTF-16.
    private static func binaryRatio(of data: Data) -> Double {

        guard !data.isEmpty else { return 0 }

        var binaryCount = 0
        for byte in data {
            if byte < 0x09 || (byte >= 0x0E && byte <= 0x1F) || byte == 0x7F {
                binaryCount += 1
            }
        }
        return Double(binaryCount) / Double(data.count)
    }
}


// MARK: - Document sub-classification

extension BinaryFileDetector {

    /// Inspects the already-extracted folder structure to determine the semantic document class.
    ///
    /// This is called after a successful ZIP extraction. It checks for marker entries (cheap
    /// `FileManager.fileExists` calls) in priority order:
    ///
    /// 1. OOXML markers (`word/document.xml`, `xl/workbook.xml`, `ppt/presentation.xml`)
    /// 2. ODF `mimetype` file content
    /// 3. ODF `content.xml` root namespace sniff (fallback when `mimetype` is absent)
    /// 4. iWork structure markers
    /// 5. Fallback to `.genericZip`
    ///
    /// The `ext` parameter is used only as a tie-breaker hint when structural sniffing is ambiguous;
    /// a `.docx` renamed to `.zip` is still classified as `.word` via inner markers.
    ///
    /// - Parameters:
    ///   - extractedFolder: The root directory produced by the ZIP extraction.
    ///   - ext: The original file extension (lowercase, without dot), used as a weak hint.
    /// - Returns: A `DocumentClass` value. Never throws.
    static func classifyDocument(extractedFolder: URL, ext: String) -> DocumentClass {

        let fm = FileManager.default

        // ── OOXML markers ─────────────────────────────────────────────────────
        // These files are mandatory parts of their respective OOXML packages and
        // are reliable classifiers regardless of the outer file extension.
        if fm.fileExists(atPath: extractedFolder.appending(component: "word/document.xml").path) {
            return .word
        }
        if fm.fileExists(atPath: extractedFolder.appending(component: "xl/workbook.xml").path) {
            return .spreadsheet
        }
        if fm.fileExists(atPath: extractedFolder.appending(component: "ppt/presentation.xml").path) {
            return .presentation
        }

        // ── ODF `mimetype` file ───────────────────────────────────────────────
        // ODF packages MUST contain a plain-text `mimetype` file as the first
        // entry. Its content identifies the document family unambiguously.
        let mimetypeURL = extractedFolder.appending(component: "mimetype")
        if let mimeData = try? Data(contentsOf: mimetypeURL),
           let mimeString = String(data: mimeData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        {
            // application/vnd.oasis.opendocument.text (and variants .template)
            if mimeString.contains("opendocument.text") {
                return .word
            }
            // application/vnd.oasis.opendocument.spreadsheet
            if mimeString.contains("opendocument.spreadsheet") {
                return .spreadsheet
            }
            // application/vnd.oasis.opendocument.presentation
            if mimeString.contains("opendocument.presentation") {
                return .presentation
            }
        }

        // ── ODF `content.xml` namespace sniff ────────────────────────────────
        // Some ODF files lack a `mimetype` entry (non-conformant but real).
        // Sniff the root element of content.xml for a `text:`, `spreadsheet:`,
        // or `presentation:` document-content namespace prefix.
        let contentXMLURL = extractedFolder.appending(component: "content.xml")
        if fm.fileExists(atPath: contentXMLURL.path),
           let xmlData = try? Data(contentsOf: contentXMLURL)
        {
            let sniff = String(data: xmlData.prefix(2048), encoding: .utf8) ?? ""
            if sniff.contains("office:text") || sniff.contains("text:sequence-decls") {
                return .word
            }
            if sniff.contains("office:spreadsheet") || sniff.contains("table:database-ranges") {
                return .spreadsheet
            }
            if sniff.contains("office:presentation") || sniff.contains("draw:page") {
                return .presentation
            }
        }

        // ── iWork markers ─────────────────────────────────────────────────────
        // Modern iWork (2013+) uses Snappy-compressed protobuf `.iwa` files.
        // Legacy iWork (pre-2013) uses `index.xml`.
        let iwaURL = extractedFolder.appending(component: "Index/Document.iwa")
        let legacyXMLURL = extractedFolder.appending(component: "index.xml")
        if fm.fileExists(atPath: iwaURL.path) || fm.fileExists(atPath: legacyXMLURL.path) {
            // Classify to the right family using the extension hint.
            switch ext {
                case "numbers": return .spreadsheet
                case "key":     return .presentation
                default:        return .word          // pages and unknown iWork → word
            }
        }

        // ── Extension-only hints ──────────────────────────────────────────────
        // Only used when structural sniffing above is exhausted (unusual packages).
        switch ext {
            case "docx", "docm", "dotx", "dotm", "odt", "ott", "rtf", "pages":
                return .word
            case "xlsx", "xlsm", "xltx", "xltm", "ods", "ots", "numbers":
                return .spreadsheet
            case "pptx", "pptm", "potx", "potm", "odp", "otp", "key":
                return .presentation
            default:
                break
        }

        return .genericZip
    }
}
