import FileKit

public enum ContentKind: Sendable, Equatable {
    case code, data, log, csv, json, xml, sqlDump, diff, binary, plain, image
}

public struct DocumentProfile: Sendable {
    public let byteCount: Int
    public let ext: String
    public let kind: ContentKind
    public let avgLineLength: Int
    public let maxLineLength: Int
    public let hasNewlineInHead: Bool
    public let isWritable: Bool
    public let isBinary: Bool
    public let encoding: TextEncoding
    public let lineEnding: LineEnding
    public let isSlowVolume: Bool
    public let isGrowing: Bool
    public let isGenerated: Bool

    public var isOneHugeLine: Bool { !hasNewlineInHead || maxLineLength > 100_000 }

    public init(byteCount: Int, ext: String, kind: ContentKind, avgLineLength: Int, maxLineLength: Int,
                hasNewlineInHead: Bool, isWritable: Bool, isBinary: Bool, encoding: TextEncoding,
                lineEnding: LineEnding, isSlowVolume: Bool, isGrowing: Bool, isGenerated: Bool) {
        self.byteCount = byteCount; self.ext = ext; self.kind = kind
        self.avgLineLength = avgLineLength; self.maxLineLength = maxLineLength
        self.hasNewlineInHead = hasNewlineInHead; self.isWritable = isWritable
        self.isBinary = isBinary; self.encoding = encoding; self.lineEnding = lineEnding
        self.isSlowVolume = isSlowVolume; self.isGrowing = isGrowing; self.isGenerated = isGenerated
    }

    static let codeExts: Set<String> = [
        "swift", "c", "h", "cpp", "cxx", "cc", "hpp", "hxx", "hh", "mm",
        "m", "rs", "go", "py", "rb", "js", "ts", "tsx", "jsx", "kt", "java",
        "scala", "cs", "fs", "lua", "sh", "bash", "zsh", "fish", "ps1",
        "php", "pl", "pm", "r", "dart", "elm", "hs", "ml", "mli", "ex",
        "exs", "clj", "cljs", "vim", "tf", "toml", "yaml", "yml", "makefile",
        "cmake", "gradle", "groovy", "proto", "thrift"
    ]

    /// Extensions for the raster/photo formats `NSImage` decodes natively via ImageIO.
    /// Kept in sync with `Features/Extraction/NGBinaryKind.swift`'s classifier — ProfileKit
    /// sits below Features in the dependency graph so it can't import that classifier
    /// directly, hence this small duplicated extension list.
    static let imageExts: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif", "ico", "heic", "heif",
    ]

    public static func sniff(extension ext: String, headSample: [UInt8], isBinary: Bool) -> ContentKind {
        let lo = ext.lowercased()
        // Check independent of `isBinary`: a small/short image can dodge whatever heuristic
        // `BinaryProbe` uses to flag "binary" (e.g. too few sampled bytes), but the magic
        // bytes/extension are unambiguous either way.
        if imageExts.contains(lo) || sniffImageMagic(headSample) { return .image }
        if isBinary { return .binary }
        switch lo {
        case "json", "jsonc": return .json
        case "xml", "plist", "svg", "html", "htm", "xhtml": return .xml
        case "csv", "tsv": return .csv
        case "sql": return .sqlDump
        case "log": return .log
        case "patch", "diff": return .diff
        default: break
        }
        if codeExts.contains(lo) { return .code }
        return sniffContent(headSample)
    }

    /// Magic-byte probe for the same formats as `imageExts`, for extensionless/renamed files.
    static func sniffImageMagic(_ h: [UInt8]) -> Bool {
        guard h.count >= 4 else { return false }
        if h[0] == 0x89, h[1] == 0x50, h[2] == 0x4E, h[3] == 0x47 { return true } // PNG
        if h[0] == 0xFF, h[1] == 0xD8 { return true } // JPEG
        if h[0] == 0x47, h[1] == 0x49, h[2] == 0x46 { return true } // GIF
        if h.count >= 12, h[8] == 0x57, h[9] == 0x45, h[10] == 0x42, h[11] == 0x50 { return true } // WEBP
        if h[0] == 0x42, h[1] == 0x4D { return true } // BMP
        if h.count >= 4, (h[0] == 0x49 && h[1] == 0x49) || (h[0] == 0x4D && h[1] == 0x4D) {
            if (h[2] == 0x2A && h[3] == 0x00) || (h[2] == 0x00 && h[3] == 0x2A) { return true } // TIFF
        }
        return false
    }

    static func sniffContent(_ h: [UInt8]) -> ContentKind {
        guard !h.isEmpty else { return .plain }
        let n = min(h.count, 512)
        // JSON
        let first = h.prefix(n).first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D })
        if first == UInt8(ascii: "{") || first == UInt8(ascii: "[") { return .json }
        // XML
        if h.count >= 5 && h[0] == UInt8(ascii: "<") && h[1] == UInt8(ascii: "?")
            && h[2] == UInt8(ascii: "x") && h[3] == UInt8(ascii: "m") && h[4] == UInt8(ascii: "l") {
            return .xml
        }
        if h.count >= 1 && h[0] == UInt8(ascii: "<") { return .xml }
        // diff
        let diffTag = Array("diff --git".utf8)
        let diffTag2 = Array("--- ".utf8)
        let atTag = Array("@@ ".utf8)
        if startsWith(h, diffTag) || startsWith(h, diffTag2) || hasPrefix(h, atTag) { return .diff }
        // sql dump
        let insertTag = Array("INSERT INTO".utf8)
        let createTag = Array("CREATE TABLE".utf8)
        if hasPrefix(h, insertTag) || hasPrefix(h, createTag) { return .sqlDump }
        // CSV: count commas in first few lines
        if looksLikeCSV(h) { return .csv }
        // log: timestamped lines
        if looksLikeLog(h) { return .log }
        return .plain
    }

    static func startsWith(_ h: [UInt8], _ prefix: [UInt8]) -> Bool {
        guard h.count >= prefix.count else { return false }
        return h.prefix(prefix.count).elementsEqual(prefix)
    }

    static func hasPrefix(_ h: [UInt8], _ needle: [UInt8]) -> Bool {
        guard h.count >= needle.count else { return false }
        for i in stride(from: 0, to: min(h.count - needle.count + 1, 4096), by: 1) {
            if h[i] == needle[0] {
                if h[i ..< i + needle.count].elementsEqual(needle) { return true }
            }
        }
        return false
    }

    static func looksLikeCSV(_ h: [UInt8]) -> Bool {
        var lineCommas = 0
        var lineBytes = 0
        var lines = 0
        var totalCommaRatio = 0
        for b in h.prefix(4096) {
            if b == 0x0A {
                if lineBytes > 0 && lineCommas >= 2 { totalCommaRatio += 1 }
                lineCommas = 0; lineBytes = 0; lines += 1
                if lines >= 5 { break }
            } else {
                if b == UInt8(ascii: ",") { lineCommas += 1 }
                lineBytes += 1
            }
        }
        return lines >= 2 && totalCommaRatio >= lines - 1
    }

    static func looksLikeLog(_ h: [UInt8]) -> Bool {
        // Timestamp patterns: starts with digits like "2024-", "[2024", "Jan ", etc.
        let s = h.prefix(256)
        // Check for common timestamp prefixes
        if s.count >= 4 {
            let d0 = s[0], d1 = s[1], d2 = s[2], d3 = s[3]
            let isDigit: (UInt8) -> Bool = { $0 >= 48 && $0 <= 57 }
            // ISO date: "2024-"
            if isDigit(d0) && isDigit(d1) && isDigit(d2) && isDigit(d3) && (s.count > 4 && s[4] == UInt8(ascii: "-")) { return true }
            // Bracket: "[2024"
            if d0 == UInt8(ascii: "[") && isDigit(d1) { return true }
        }
        return false
    }

    public static func lineShape(headSample: [UInt8]) -> (avg: Int, max: Int, hasNewline: Bool) {
        guard !headSample.isEmpty else { return (0, 0, false) }
        var maxLen = 0
        var lineLen = 0
        var lineCount = 0
        var hasNL = false
        for b in headSample {
            if b == 0x0A {
                hasNL = true
                if lineLen > maxLen { maxLen = lineLen }
                lineLen = 0
                lineCount += 1
            } else {
                lineLen += 1
            }
        }
        if lineLen > maxLen { maxLen = lineLen }
        if !hasNL {
            return (headSample.count, headSample.count, false)
        }
        let avg = lineCount > 0 ? (headSample.count / lineCount) : headSample.count
        return (avg, maxLen, true)
    }
}
