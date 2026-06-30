enum Grapheme {
    static func previousStart(before off: Int, read: (Range<Int>) -> [UInt8]) -> Int {
        guard off > 0 else { return 0 }
        var win = 64
        while true {
            let lo = max(0, off - win)
            let bytes = read(lo ..< off)
            let s = String(bytes: bytes, encoding: .utf8)
                ?? String(bytes: bytes.map { $0 < 0x80 ? $0 : 0x3F }, encoding: .utf8)
                ?? ""
            guard !s.isEmpty else { return lo }
            let prev = s.index(before: s.endIndex)
            let tailBytes = s[prev...].utf8.count
            let boundary = off - tailBytes
            if boundary > lo || lo == 0 { return max(0, boundary) }
            if win >= 4096 { return max(0, off - 1) }
            win *= 2
        }
    }

    static func nextEnd(after off: Int, bufLen: Int, read: (Range<Int>) -> [UInt8]) -> Int {
        guard off < bufLen else { return bufLen }
        var win = 64
        while true {
            let hi = min(bufLen, off + win)
            let bytes = read(off ..< hi)
            let s = String(bytes: bytes, encoding: .utf8)
                ?? String(bytes: bytes.map { $0 < 0x80 ? $0 : 0x3F }, encoding: .utf8)
                ?? ""
            guard !s.isEmpty else { return min(bufLen, off + 1) }
            let firstBytes = s[s.startIndex...s.startIndex].utf8.count
            let boundary = off + firstBytes
            if boundary < hi || hi == bufLen { return min(bufLen, boundary) }
            if win >= 4096 { return min(bufLen, off + 1) }
            win *= 2
        }
    }

    // Grapheme column (0-based) of byteOffset within its line, given lineStart byte offset.
    static func column(atByteOffset off: Int, lineStart: Int, read: (Range<Int>) -> [UInt8]) -> Int {
        guard off > lineStart else { return 0 }
        let bytes = read(lineStart ..< off)
        let s = String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes.map { $0 < 0x80 ? $0 : 0x3F }, encoding: .utf8)
            ?? ""
        return s.count
    }

    // Byte offset of grapheme column `col` on line starting at `lineStart`, not past `lineEnd`.
    static func byteOffset(column col: Int, lineStart: Int, lineEnd: Int, read: (Range<Int>) -> [UInt8]) -> Int {
        guard col > 0 else { return lineStart }
        let bytes = read(lineStart ..< lineEnd)
        let s = String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes.map { $0 < 0x80 ? $0 : 0x3F }, encoding: .utf8)
            ?? ""
        var idx = s.startIndex
        var c = 0
        while c < col && idx < s.endIndex {
            idx = s.index(after: idx)
            c += 1
        }
        let byteCount = s[..<idx].utf8.count
        return lineStart + byteCount
    }
}
