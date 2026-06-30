import Darwin

enum LiteralScanner {
    static func scan(_ raw: [UInt8], window: Window, needle: [UInt8], options: SearchOptions) -> [Match] {
        guard !needle.isEmpty, raw.count >= needle.count else { return [] }
        if options.caseSensitive {
            return scanCS(raw, window: window, needle: needle, options: options)
        } else {
            return scanCI(raw, window: window, needle: needle, options: options)
        }
    }

    private static func scanCS(_ raw: [UInt8], window: Window, needle: [UInt8], options: SearchOptions) -> [Match] {
        var out: [Match] = []
        var from = 0
        let n = needle.count
        let total = raw.count
        raw.withUnsafeBytes { hayBuf in
            needle.withUnsafeBytes { needleBuf in
                let hayPtr = hayBuf.baseAddress!
                let needlePtr = needleBuf.baseAddress!
                while from + n <= total {
                    guard let hit = memmem(hayPtr + from, total - from, needlePtr, n) else { break }
                    let i = hayPtr.distance(to: hit)
                    let abs = window.start + i
                    if !options.wholeWord || WordBoundary.isWholeWord(raw, at: i, len: n) {
                        out.append(Match(range: abs ..< abs + n))
                    }
                    from = i + 1
                }
            }
        }
        return out
    }

    private static func scanCI(_ raw: [UInt8], window: Window, needle: [UInt8], options: SearchOptions) -> [Match] {
        // Boyer-Moore-Horspool with ASCII case folding
        let n = needle.count
        let total = raw.count
        let foldedNeedle = needle.map { fold($0) }
        var shift = [Int](repeating: n, count: 256)
        for i in 0 ..< n - 1 {
            shift[Int(fold(foldedNeedle[i]))] = n - 1 - i
        }
        var out: [Match] = []
        var i = n - 1
        while i < total {
            var k = n - 1
            var j = i
            while k >= 0 && fold(raw[j]) == foldedNeedle[k] {
                k -= 1; j -= 1
            }
            if k < 0 {
                let matchStart = j + 1
                let abs = window.start + matchStart
                if !options.wholeWord || WordBoundary.isWholeWord(raw, at: matchStart, len: n) {
                    out.append(Match(range: abs ..< abs + n))
                }
                i += 1
            } else {
                i += max(1, shift[Int(fold(raw[i]))])
            }
        }
        return out
    }

    @inline(__always)
    private static func fold(_ b: UInt8) -> UInt8 {
        b >= 0x41 && b <= 0x5A ? b | 0x20 : b
    }
}
