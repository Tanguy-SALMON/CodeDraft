import Foundation

public struct DetectedEncoding: Sendable {
    public let encoding: TextEncoding
    public let bomLength: Int
    public let confidence: Double
    public let isBinary: Bool
}

public enum EncodingDetector {
    public static func bom(in p: UnsafeRawBufferPointer) -> DetectedEncoding? {
        func has(_ b: [UInt8]) -> Bool { p.count >= b.count && Array(p.prefix(b.count)) == b }
        if has([0x00, 0x00, 0xFE, 0xFF]) { return DetectedEncoding(encoding: .utf32BE, bomLength: 4, confidence: 1, isBinary: false) }
        if has([0xFF, 0xFE, 0x00, 0x00]) { return DetectedEncoding(encoding: .utf32LE, bomLength: 4, confidence: 1, isBinary: false) }
        if has([0xEF, 0xBB, 0xBF])       { return DetectedEncoding(encoding: .utf8BOM, bomLength: 3, confidence: 1, isBinary: false) }
        if has([0xFE, 0xFF])             { return DetectedEncoding(encoding: .utf16BE, bomLength: 2, confidence: 1, isBinary: false) }
        if has([0xFF, 0xFE])             { return DetectedEncoding(encoding: .utf16LE, bomLength: 2, confidence: 1, isBinary: false) }
        return nil
    }

    public static func heuristic(sample s: UnsafeRawBufferPointer) -> DetectedEncoding {
        let bin = binaryScore(s)
        if isValidUTF8(s) && bin < 0.05 {
            return DetectedEncoding(encoding: .utf8, bomLength: 0, confidence: 0.9, isBinary: false)
        }
        if let utf16 = utf16ZeroParity(s) {
            return DetectedEncoding(encoding: utf16, bomLength: 0, confidence: 0.7, isBinary: false)
        }
        if bin > 0.05 {
            return DetectedEncoding(encoding: .isoLatin1, bomLength: 0, confidence: 0.5, isBinary: true)
        }
        let legacy = latin1VsCp1252(s)
        return DetectedEncoding(encoding: legacy, bomLength: 0, confidence: 0.6, isBinary: false)
    }

    static func isValidUTF8(_ s: UnsafeRawBufferPointer) -> Bool {
        var i = 0
        while i < s.count {
            let b = s[i]
            let seqLen: Int
            if b & 0x80 == 0 {
                seqLen = 1
            } else if b & 0xE0 == 0xC0 {
                seqLen = 2
            } else if b & 0xF0 == 0xE0 {
                seqLen = 3
            } else if b & 0xF8 == 0xF0 {
                seqLen = 4
            } else {
                return false
            }
            if i + seqLen > s.count { return false }
            if seqLen > 1 {
                for j in 1..<seqLen {
                    if s[i + j] & 0xC0 != 0x80 { return false }
                }
                // reject overlong, surrogates, out-of-range
                if seqLen == 2 {
                    let cp = (UInt32(b & 0x1F) << 6) | UInt32(s[i+1] & 0x3F)
                    if cp < 0x80 { return false }
                } else if seqLen == 3 {
                    let cp = (UInt32(b & 0x0F) << 12) | (UInt32(s[i+1] & 0x3F) << 6) | UInt32(s[i+2] & 0x3F)
                    if cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF) { return false }
                } else if seqLen == 4 {
                    let cp = (UInt32(b & 0x07) << 18) | (UInt32(s[i+1] & 0x3F) << 12) | (UInt32(s[i+2] & 0x3F) << 6) | UInt32(s[i+3] & 0x3F)
                    if cp < 0x10000 || cp > 0x10FFFF { return false }
                }
            }
            i += seqLen
        }
        return true
    }

    static func binaryScore(_ s: UnsafeRawBufferPointer) -> Double {
        guard s.count > 0 else { return 0 }
        var bad = 0
        for b in s {
            if b == 0x00 || (b < 0x09) || (b > 0x0D && b < 0x20 && b != 0x1B) { bad += 1 }
        }
        return Double(bad) / Double(s.count)
    }

    // Returns .utf16LE or .utf16BE if zero-byte parity > 0.3; nil otherwise
    static func utf16ZeroParity(_ s: UnsafeRawBufferPointer) -> TextEncoding? {
        guard s.count >= 4 else { return nil }
        let pairs = s.count / 2
        var evenZeros = 0, oddZeros = 0
        for i in 0..<pairs {
            if s[i * 2] == 0x00 { evenZeros += 1 }
            if s[i * 2 + 1] == 0x00 { oddZeros += 1 }
        }
        let threshold = Double(pairs) * 0.3
        if Double(oddZeros) > threshold && Double(oddZeros) > Double(evenZeros) { return .utf16LE }
        if Double(evenZeros) > threshold && Double(evenZeros) > Double(oddZeros) { return .utf16BE }
        return nil
    }

    static func latin1VsCp1252(_ s: UnsafeRawBufferPointer) -> TextEncoding {
        // bytes 0x80..0x9F are control chars in Latin-1 but printable in Windows-1252
        for b in s {
            if b >= 0x80 && b <= 0x9F { return .windows1252 }
        }
        return .isoLatin1
    }
}
