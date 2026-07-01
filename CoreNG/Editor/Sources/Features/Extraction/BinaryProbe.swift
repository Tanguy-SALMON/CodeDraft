import Foundation

// MARK: - DocumentClass

/// Enumerated classification of a (de-zipped) container's contents.
public enum DocumentClass: Equatable {
    case word
    case spreadsheet
    case presentation
    case genericZip
    case none
}

// MARK: - OfficeDocumentClassifier

/// Classifies a de-zipped folder by probing well-known internal paths.
public enum OfficeDocumentClassifier {

    public static func classify(extractedFolder: URL, extHint: String) -> DocumentClass {
        let fm = FileManager.default
        if fm.fileExists(atPath: extractedFolder.appendingPathComponent("word/document.xml").path) {
            return .word
        }
        if fm.fileExists(atPath: extractedFolder.appendingPathComponent("xl/workbook.xml").path) {
            return .spreadsheet
        }
        if fm.fileExists(atPath: extractedFolder.appendingPathComponent("ppt/presentation.xml").path) {
            return .presentation
        }
        if fm.fileExists(atPath: extractedFolder.appendingPathComponent("content.xml").path) {
            switch extHint {
            case "odt", "ott": return .word
            case "ods", "ots": return .spreadsheet
            case "odp", "otp": return .presentation
            default: return .word
            }
        }
        return .genericZip
    }
}

// MARK: - BinaryProbe

/// Three-layer binary detector + fallback text generator.
public enum BinaryProbe {

    public static func isBinary(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if isKnownTextExtension(url.pathExtension.lowercased()) { return false }
        guard let data = readLeading(url, bytes: 8192) else { return false }
        if hasBinaryMagic(data) { return true }
        if let _ = String(data: data, encoding: .utf8) {
            return binaryByteRatio(data) > 0.15
        }
        // UTF-16 only counts as *text* when it carries a BOM. Without one, virtually any binary
        // (e.g. a .ico) "decodes" as UTF-16 garbage and would masquerade as openable text.
        let head = Array(data.prefix(2))
        let hasUTF16BOM = head.count == 2 &&
            ((head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF))
        if hasUTF16BOM, String(data: data, encoding: .utf16) != nil { return false }
        return true
    }

    public static func readableFallback(url: URL) -> String {
        return hexDumpFallback(url: url, kind: kindLabel(url))
    }

    public static func hexDumpFallback(url: URL, kind: String) -> String {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attrs[.size] as? Int) ?? 0
        // Match legacy format exactly: "<N> bytes" (not ByteCountFormatter humanised strings)
        let sizeStr = "\(size) bytes"
        let magic = magicHex(url)

        let data: Data
        if let fh = try? FileHandle(forReadingFrom: url) {
            data = (try? fh.read(upToCount: 4096)) ?? Data()
            try? fh.close()
        } else {
            data = Data()
        }

        let dumpSection = data.isEmpty
            ? "(unreadable)"
            : hexDump(data)

        // Match legacy format exactly: single-space after each label
        return """
        File: \(url.lastPathComponent)
        Size: \(sizeStr)
        Kind: \(kind)
        Magic: \(magic)

        --- First \(data.count) bytes (hex + ASCII) ---
        \(dumpSection)
        """
    }

    private static func magicHex(_ url: URL) -> String {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "n/a" }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: 8)) ?? Data()
        return data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private static func hexDump(_ data: Data) -> String {
        let bytesPerRow = 16
        var lines: [String] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + bytesPerRow, data.count)
            let row = data.subdata(in: offset..<end)
            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = row.map { ($0 >= 0x20 && $0 < 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()
            let hexPadded = hex.padding(toLength: bytesPerRow * 3 - 1, withPad: " ", startingAt: 0)
            lines.append(String(format: "%04X:  %@  %@", offset, hexPadded, ascii))
            offset += bytesPerRow
        }
        return lines.joined(separator: "\n")
    }

    private static func kindLabel(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif", "ico", "heic", "heif":
            return "image"
        case "mp3", "aac", "m4a", "flac", "wav", "ogg", "opus":
            return "audio"
        case "mp4", "mov", "avi", "mkv", "webm":
            return "video"
        case "o", "a", "dylib", "so":
            return "object/library"
        case "db", "sqlite", "sqlite3":
            return "database"
        default:
            return "binary"
        }
    }

    private static func isKnownTextExtension(_ ext: String) -> Bool {
        let textExts: Set<String> = [
            "txt", "md", "markdown", "rst", "csv", "tsv", "json", "yaml", "yml",
            "toml", "xml", "html", "htm", "css", "js", "ts", "jsx", "tsx",
            "swift", "m", "mm", "h", "c", "cpp", "cc", "cxx", "java", "kt",
            "py", "rb", "php", "go", "rs", "sh", "bash", "zsh", "fish",
            "sql", "r", "pl", "pm", "lua", "tf", "hcl", "dockerfile",
            "gitignore", "gitattributes", "editorconfig", "env", "cfg", "ini",
            "log", "diff", "patch", "tex", "bib",
        ]
        return textExts.contains(ext)
    }

    private static func readLeading(_ url: URL, bytes: Int) -> Data? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: bytes)
    }

    private static func hasBinaryMagic(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let magic4 = Array(data.prefix(4))
        if magic4 == [0x7F, 0x45, 0x4C, 0x46] { return true } // ELF
        if magic4 == [0xFE, 0xED, 0xFA, 0xCE] { return true } // Mach-O
        if magic4 == [0xCE, 0xFA, 0xED, 0xFE] { return true }
        if magic4 == [0xFE, 0xED, 0xFA, 0xCF] { return true }
        if magic4 == [0xCF, 0xFA, 0xED, 0xFE] { return true }
        if magic4 == [0x89, 0x50, 0x4E, 0x47] { return true } // PNG
        if magic4[0] == 0xFF, magic4[1] == 0xD8 { return true } // JPEG
        if magic4[0] == 0x47, magic4[1] == 0x49, magic4[2] == 0x46 { return true } // GIF
        if data.count >= 4, String(data: data.prefix(4), encoding: .ascii) == "%PDF" { return true }
        if magic4 == [0x50, 0x4B, 0x03, 0x04] { return true } // ZIP
        if magic4[0] == 0xFF, magic4[1] & 0xE0 == 0xE0 { return true } // MP3
        return false
    }

    private static func binaryByteRatio(_ data: Data) -> Double {
        var nonText = 0
        for byte in data {
            if byte < 0x08 { nonText += 1 }
            else if byte == 0x0B || byte == 0x0C { nonText += 1 }
            else if byte >= 0x0E, byte <= 0x1F { nonText += 1 }
            else if byte == 0x7F { nonText += 1 }
        }
        return Double(nonText) / Double(max(data.count, 1))
    }
}
