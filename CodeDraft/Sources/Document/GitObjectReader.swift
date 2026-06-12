//
//  GitObjectReader.swift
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

import Compression
import Foundation

/// Detects and renders **git loose objects** — the zlib-compressed files under `.git/objects/xx/…`.
///
/// A loose object is `zlib( "<type> <size>\0<payload>" )` where `<type>` is `blob`, `commit`,
/// `tree`, or `tag`. Opening one raw shows binary garbage (and trips the encoding/line-ending
/// alert), so this reader decompresses it and produces readable text:
///
/// - **blob** → the file content (hex dump if the blob is itself binary)
/// - **commit / tag** → the raw object text (already human-readable)
/// - **tree** → a `git ls-tree`-style listing (the payload is binary and must be reformatted)
///
/// Detection is **content-based**, not path-based: any file whose bytes decompress to a valid git
/// object header is handled, whether or not it lives inside a `.git` directory. The
/// `<type> <size>\0` signature is specific enough that this never misfires on ordinary files.
enum GitObjectReader {

    /// A decompressed git object ready to be written to a temp file and opened.
    struct Rendered {

        /// Suggested temp filename (e.g. `04e96158-blob.txt`).
        var filename: String

        /// Readable UTF-8 text.
        var text: String
    }


    // MARK: Detection

    /// Whether `inflatedPrefix` (the first decompressed bytes) begins with a valid git object header.
    static func isObjectHeader(_ inflatedPrefix: Data) -> Bool {

        self.objectType(inflatedPrefix) != nil
    }


    // MARK: Rendering

    /// Decompresses and renders a git loose object.
    ///
    /// - Parameters:
    ///   - compressed: The full raw file bytes (a zlib stream).
    ///   - sourceURL: The original file URL, used to recover the 40-char object hash for display.
    /// - Returns: A `Rendered` value, or `nil` if the data is not a valid git object.
    static func render(compressed: Data, sourceURL: URL) -> Rendered? {

        guard let raw = Zlib.inflate(compressed),
              let nul = raw.firstIndex(of: 0x00),
              let type = self.objectType(raw)
        else { return nil }

        let body = Data(raw[raw.index(after: nul)...])
        let hash = self.objectHash(from: sourceURL)
        let shortHash = String(hash.prefix(10))

        switch type {
            case "tree":
                return Rendered(filename: "\(shortHash)-tree.txt",
                                text: self.renderTree(body, hash: hash))

            case "commit", "tag":
                let banner = "# git \(type) \(hash)\n\n"
                return Rendered(filename: "\(shortHash)-\(type).txt",
                                text: banner + self.decodeText(body))

            case "blob":
                return Rendered(filename: "\(shortHash)-blob.txt",
                                text: self.renderBlob(body, hash: hash))

            default:
                return nil
        }
    }


    // MARK: Private — Parsing

    /// Returns the object type if `inflated` starts with a `<type> <size>\0` header, else `nil`.
    private static func objectType(_ inflated: Data) -> String? {

        guard let nul = inflated.firstIndex(of: 0x00),
              let header = String(data: inflated[inflated.startIndex..<nul], encoding: .utf8)
        else { return nil }

        let parts = header.split(separator: " ", maxSplits: 1).map(String.init)

        guard parts.count == 2,
              ["blob", "commit", "tree", "tag"].contains(parts[0]),
              !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber)
        else { return nil }

        return parts[0]
    }


    /// Recovers the 40-char object hash from the path (`…/objects/ab/cdef…`); falls back to the filename.
    private static func objectHash(from url: URL) -> String {

        let name = url.lastPathComponent
        let dir = url.deletingLastPathComponent().lastPathComponent
        let isHex = { (string: String) in !string.isEmpty && string.allSatisfy(\.isHexDigit) }

        return (dir.count == 2 && isHex(dir) && name.count == 38 && isHex(name)) ? dir + name : name
    }


    /// Renders a blob: its content if textual, otherwise a hex dump.
    private static func renderBlob(_ body: Data, hash: String) -> String {

        // Strict UTF-8 → show as-is (the common case: a source file).
        if let text = String(data: body, encoding: .utf8) {
            return text
        }
        // Non-UTF-8 but mostly printable (e.g. Latin-1) → lossy decode.
        if self.binaryRatio(of: body.prefix(4096)) <= 0.15 {
            return String(decoding: body, as: UTF8.self)
        }
        // Genuinely binary blob → hex dump.
        return "# git blob \(hash) — binary content (\(body.count) bytes)\n\n" + self.hexDump(body.prefix(4096))
    }


    /// Renders a tree object as a `git ls-tree`-style listing.
    ///
    /// Tree payload is a packed sequence of entries: `<ascii mode> <space> <name> \0 <20 raw SHA bytes>`.
    private static func renderTree(_ body: Data, hash: String) -> String {

        var entries: [String] = []
        var index = body.startIndex

        while index < body.endIndex {
            guard let space = body[index...].firstIndex(of: 0x20),
                  let mode = String(data: body[index..<space], encoding: .utf8)
            else { break }

            let nameStart = body.index(after: space)
            guard let nul = body[nameStart...].firstIndex(of: 0x00),
                  let name = String(data: body[nameStart..<nul], encoding: .utf8)
            else { break }

            let shaStart = body.index(after: nul)
            guard let shaEnd = body.index(shaStart, offsetBy: 20, limitedBy: body.endIndex),
                  shaEnd <= body.endIndex, shaStart < body.endIndex
            else { break }

            let sha = body[shaStart..<shaEnd].map { String(format: "%02x", $0) }.joined()
            let paddedMode = String(repeating: "0", count: max(0, 6 - mode.count)) + mode
            entries.append("\(paddedMode) \(self.entryType(mode: mode)) \(sha)\t\(name)")

            index = shaEnd
        }

        let banner = "# git tree \(hash) — \(entries.count) " + (entries.count == 1 ? "entry" : "entries") + "\n\n"
        return banner + entries.joined(separator: "\n") + "\n"
    }


    /// Maps a tree entry's octal mode to its `git ls-tree` type label.
    private static func entryType(mode: String) -> String {

        switch mode {
            case "40000", "040000": "tree"
            case "160000":          "commit"  // gitlink (submodule)
            default:                "blob"     // 100644 / 100755 / 120000 (symlink)
        }
    }


    /// Lossy UTF-8 decode (commit/tag bodies are text but may carry non-UTF-8 author bytes).
    private static func decodeText(_ data: Data) -> String {

        String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }


    /// Fraction of "binary" control bytes — mirrors `BinaryFileDetector.binaryRatio`.
    private static func binaryRatio(of data: some Collection<UInt8>) -> Double {

        guard !data.isEmpty else { return 0 }
        let binaryCount = data.lazy.filter { $0 < 0x09 || ($0 >= 0x0E && $0 <= 0x1F) || $0 == 0x7F }.count
        return Double(binaryCount) / Double(data.count)
    }


    /// Returns an xxd-style hex+ASCII dump for `data`.
    private static func hexDump(_ data: some Collection<UInt8>) -> String {

        let bytes = Array(data)
        let bytesPerRow = 16
        var lines: [String] = []

        var offset = 0
        while offset < bytes.count {
            let row = bytes[offset..<min(offset + bytesPerRow, bytes.count)]
            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = row.map { (0x20..<0x7F).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            let hexPadded = hex.padding(toLength: bytesPerRow * 3 - 1, withPad: " ", startingAt: 0)
            lines.append(String(format: "%04X:  %@  %@", offset, hexPadded, ascii))
            offset += bytesPerRow
        }

        return lines.joined(separator: "\n")
    }
}


// MARK: - zlib inflate

/// Minimal zlib (RFC 1950) inflater built on Apple's Compression framework.
///
/// `COMPRESSION_ZLIB` decodes **raw DEFLATE** (RFC 1951), so the 2-byte zlib header is stripped
/// first; the trailing adler-32 checksum is ignored once the DEFLATE end-of-stream is reached.
private enum Zlib {

    /// Fully inflates a complete zlib stream. Returns `nil` on failure.
    static func inflate(_ input: Data) -> Data? {

        self.decode(input, finalize: true, maxBytes: .max)
    }


    /// Inflates up to `maxBytes` from a possibly-truncated zlib stream (used for cheap header sniffing).
    static func inflatePrefix(_ input: Data, maxBytes: Int) -> Data? {

        self.decode(input, finalize: false, maxBytes: maxBytes)
    }


    private static func decode(_ input: Data, finalize: Bool, maxBytes: Int) -> Data? {

        guard input.count > 2 else { return nil }
        let payload = input.dropFirst(2)  // strip the 2-byte RFC 1950 header

        return payload.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let srcBase = raw.bindMemory(to: UInt8.self).baseAddress, raw.count > 0 else { return nil }

            let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            defer { stream.deallocate() }
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
            else { return nil }
            defer { compression_stream_destroy(stream) }

            stream.pointee.src_ptr = srcBase
            stream.pointee.src_size = raw.count

            let bufferSize = 64 * 1024
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }

            let flags = finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            var output = Data()

            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = bufferSize

                let status = compression_stream_process(stream, flags)
                let produced = bufferSize - stream.pointee.dst_size
                if produced > 0 { output.append(buffer, count: produced) }

                switch status {
                    case COMPRESSION_STATUS_END:
                        return output
                    case COMPRESSION_STATUS_OK:
                        if maxBytes != .max, output.count >= maxBytes { return output }
                        if !finalize, stream.pointee.src_size == 0 { return output }  // consumed all available input
                        if produced == 0 { return finalize ? nil : output }            // no forward progress
                    default:  // COMPRESSION_STATUS_ERROR
                        return (!finalize && !output.isEmpty) ? output : nil
                }
            }
        }
    }
}


// MARK: - Detection entry point

extension GitObjectReader {

    /// Cheap content-based test: does `header` (the first ~1 KB of a file) look like a git loose object?
    ///
    /// Gated on the zlib magic (first byte `0x78` and the RFC 1950 checksum rule) so ordinary files
    /// pay only two byte comparisons; only plausible zlib streams are partially inflated and sniffed.
    static func looksLikeGitObject(header: Data) -> Bool {

        guard header.count >= 2 else { return false }
        let byte0 = header[header.startIndex]
        let byte1 = header[header.index(after: header.startIndex)]

        // zlib CMF/FLG: byte0 == 0x78 (CM=8, 32K window) and (CMF*256 + FLG) divisible by 31.
        guard byte0 == 0x78, (UInt16(byte0) << 8 | UInt16(byte1)) % 31 == 0 else { return false }

        guard let prefix = Zlib.inflatePrefix(header, maxBytes: 64) else { return false }
        return self.isObjectHeader(prefix)
    }
}
