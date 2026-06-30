import Foundation

/// Typed binary classification — supersedes the Bool from `BinaryProbe.isBinary`.
public enum NGBinaryKind: Equatable, Sendable {
    case zip
    case gzip       // .gz or .tar.gz
    case bzip2      // .bz2 or .tar.bz2
    case tar        // plain .tar (uncompressed)
    case sevenZip   // .7z
    case rar        // .rar
    case xar        // .xar / .pkg
    case pdf        // handled by OfficeExtractor, listed for completeness
    case image      // PNG, JPEG, GIF, WEBP, BMP, TIFF, HEIC
    case audio      // MP3, AAC, FLAC, WAV, OGG
    case video      // MP4, MOV, AVI, MKV
    case database   // SQLite, .db
    case executable // Mach-O, ELF
    case unknownBinary
    case text       // not binary

    /// True for all archive kinds that can be extracted to a folder.
    public var isArchive: Bool {
        switch self {
        case .zip, .gzip, .bzip2, .tar, .sevenZip, .rar, .xar: return true
        default: return false
        }
    }

    /// Human-readable label for display in the hex dump header.
    public var label: String {
        switch self {
        case .zip:           return "ZIP archive"
        case .gzip:          return "gzip archive"
        case .bzip2:         return "bzip2 archive"
        case .tar:           return "TAR archive"
        case .sevenZip:      return "7-Zip archive"
        case .rar:           return "RAR archive"
        case .xar:           return "XAR/PKG archive"
        case .pdf:           return "PDF document"
        case .image:         return "image"
        case .audio:         return "audio"
        case .video:         return "video"
        case .database:      return "database"
        case .executable:    return "executable"
        case .unknownBinary: return "binary"
        case .text:          return "text"
        }
    }
}

/// Classifies a URL by magic bytes first, extension fallback second.
public enum NGBinaryClassifier {

    public static func classify(_ url: URL) -> NGBinaryKind {
        let ext = url.pathExtension.lowercased()

        // Magic-byte probe (first 16 bytes)
        if let magic = readMagic(url, bytes: 16) {
            if let kind = magicKind(magic, ext: ext) { return kind }
        }

        // Extension-based fallback (cloud-placeholder files have no readable content)
        return extensionKind(ext)
    }

    // MARK: - Private

    private static func readMagic(_ url: URL, bytes: Int) -> Data? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: bytes)
    }

    private static func magicKind(_ data: Data, ext: String) -> NGBinaryKind? {
        guard data.count >= 4 else { return nil }
        let b = Array(data.prefix(16))

        // Archives
        if b[0] == 0x50, b[1] == 0x4B, b[2] == 0x03, b[3] == 0x04 { return .zip }  // ZIP / OOXML / JAR / EPUB
        if b[0] == 0x50, b[1] == 0x4B, b[2] == 0x05, b[3] == 0x06 { return .zip }  // empty ZIP
        if b[0] == 0x1F, b[1] == 0x8B                               { return .gzip } // gzip
        if b[0] == 0x42, b[1] == 0x5A, b[2] == 0x68                { return .bzip2 } // bzip2
        if data.count >= 6, b[0] == 0x37, b[1] == 0x7A, b[2] == 0xBC, b[3] == 0xAF,
           b[4] == 0x27, b[5] == 0x1C                               { return .sevenZip }
        if data.count >= 7, b[0] == 0x52, b[1] == 0x61, b[2] == 0x72, b[3] == 0x21,
           b[4] == 0x1A, b[5] == 0x07                               { return .rar }
        // XAR: magic "xar!"
        if b[0] == 0x78, b[1] == 0x61, b[2] == 0x72, b[3] == 0x21 { return .xar }

        // PDF
        if data.count >= 4, String(data: data.prefix(4), encoding: .ascii) == "%PDF" { return .pdf }

        // Images
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return .image } // PNG
        if b[0] == 0xFF, b[1] == 0xD8                               { return .image } // JPEG
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46                { return .image } // GIF
        if data.count >= 12, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return .image } // WEBP
        if b[0] == 0x42, b[1] == 0x4D                               { return .image } // BMP
        if (b[0] == 0x49 && b[1] == 0x49) || (b[0] == 0x4D && b[1] == 0x4D) { // TIFF
            if data.count >= 4, (b[2] == 0x2A && b[3] == 0x00) || (b[2] == 0x00 && b[3] == 0x2A) { return .image }
        }

        // Executables
        if b[0] == 0xCF, b[1] == 0xFA, b[2] == 0xED, b[3] == 0xFE { return .executable } // Mach-O 64-bit
        if b[0] == 0xCE, b[1] == 0xFA, b[2] == 0xED, b[3] == 0xFE { return .executable } // Mach-O 32-bit
        if b[0] == 0xFE, b[1] == 0xED, b[2] == 0xFA, b[3] == 0xCE { return .executable }
        if b[0] == 0xFE, b[1] == 0xED, b[2] == 0xFA, b[3] == 0xCF { return .executable }
        if b[0] == 0xCA, b[1] == 0xFE, b[2] == 0xBA, b[3] == 0xBE { return .executable } // Mach-O fat
        if b[0] == 0x7F, b[1] == 0x45, b[2] == 0x4C, b[3] == 0x46 { return .executable } // ELF

        // Audio
        if b[0] == 0xFF, (b[1] & 0xE0) == 0xE0                     { return .audio } // MP3
        if b[0] == 0x66, b[1] == 0x4C, b[2] == 0x61, b[3] == 0x43 { return .audio } // FLAC
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           data.count >= 12, b[8] == 0x57, b[9] == 0x41, b[10] == 0x56, b[11] == 0x45 { return .audio } // WAV

        // SQLite
        if data.count >= 16, String(data: data.prefix(6), encoding: .ascii) == "SQLite" { return .database }

        return nil
    }

    private static func extensionKind(_ ext: String) -> NGBinaryKind {
        switch ext {
        case "zip", "jar", "war", "ear", "apk", "ipa", "epub", "cbz",
             "docx", "docm", "xlsx", "xlsm", "pptx", "pptm",
             "odt", "ods", "odp", "pages", "numbers", "key":
            return .zip
        case "gz", "tgz":             return .gzip
        case "bz2", "tbz", "tbz2":   return .bzip2
        case "tar":                   return .tar
        case "7z":                    return .sevenZip
        case "rar":                   return .rar
        case "xar", "pkg":            return .xar
        case "pdf":                   return .pdf
        case "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif",
             "ico", "heic", "heif", "raw", "cr2", "nef", "arw":
            return .image
        case "mp3", "aac", "m4a", "flac", "wav", "ogg", "opus", "aiff":
            return .audio
        case "mp4", "m4v", "mov", "avi", "mkv", "webm", "wmv", "flv":
            return .video
        case "db", "sqlite", "sqlite3":
            return .database
        case "o", "a", "dylib", "so", "exe", "dll":
            return .executable
        default:
            let textExts: Set<String> = [
                "txt", "md", "swift", "py", "js", "ts", "go", "rs", "c", "cpp",
                "h", "java", "kt", "rb", "php", "sh", "bash", "zsh", "json",
                "yaml", "yml", "toml", "xml", "html", "css", "sql",
            ]
            return textExts.contains(ext) ? .text : .unknownBinary
        }
    }
}
