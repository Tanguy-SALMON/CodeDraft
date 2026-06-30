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
        if let _ = String(data: data, encoding: .utf16) { return false }
        return true
    }

    public static func readableFallback(url: URL) -> String {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attrs[.size] as? Int) ?? 0
        let mod = (attrs[.modificationDate] as? Date).map {
            ISO8601DateFormatter().string(from: $0)
        } ?? "unknown"
        let ext = url.pathExtension.isEmpty ? "unknown" : url.pathExtension.uppercased()
        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let name = url.lastPathComponent
        let path = url.path
        return "Binary file: \(name)\nType: \(ext)\nSize: \(sizeStr)\nModified: \(mod)\nPath: \(path)\n\nThis file is not displayable as plain text."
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
