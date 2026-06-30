import Foundation

enum RegexScanner {
    static func scan(_ raw: [UInt8], window: Window, query: SearchQuery) -> [Match] {
        guard !query.pattern.isEmpty else { return [] }
        guard let re = makeRegex(query) else { return [] }

        // Expand window to line boundaries for correct ^/$ anchoring
        var decodeStart = window.start
        var decodeEnd = window.start + window.len

        // Trim to UTF-8 character boundaries (advance past continuation bytes)
        while decodeStart < decodeEnd && decodeStart < window.start + window.len {
            let localStart = decodeStart - window.start
            if localStart >= raw.count { break }
            let b = raw[localStart]
            if b & 0xC0 == 0x80 { decodeStart += 1 } else { break }
        }
        // Retract end
        var decodeEndLocal = decodeEnd - window.start
        if decodeEndLocal > raw.count { decodeEndLocal = raw.count }
        while decodeEndLocal > (decodeStart - window.start) {
            let b = raw[decodeEndLocal - 1]
            if b & 0xC0 == 0x80 { decodeEndLocal -= 1 } else { break }
        }
        // Also ensure end doesn't split a multibyte start
        while decodeEndLocal > (decodeStart - window.start) {
            let b = raw[decodeEndLocal - 1]
            if b >= 0xC0 { decodeEndLocal -= 1; break }
            else { break }
        }

        let localStart = decodeStart - window.start
        let localEnd = min(decodeEndLocal, raw.count)
        guard localStart < localEnd else { return [] }

        let slice = Array(raw[localStart ..< localEnd])
        guard let str = String(bytes: slice, encoding: .utf8) else { return [] }

        // Build UTF-16 index to byte offset map
        let u2b = buildU16ToByteMap(str)
        let nsStr = str as NSString
        var out: [Match] = []

        re.enumerateMatches(in: str, options: [], range: NSRange(location: 0, length: nsStr.length)) { result, _, _ in
            guard let result = result else { return }
            let nsRange = result.range
            guard nsRange.location != NSNotFound else { return }

            func absRange(_ r: NSRange) -> Range<Int>? {
                guard r.location != NSNotFound, r.location + r.length <= u2b.count else { return nil }
                let lo = decodeStart + (r.location < u2b.count ? u2b[r.location] : u2b.last ?? 0)
                let hi = decodeStart + (r.location + r.length <= u2b.count ? u2b[r.location + r.length] : u2b.last ?? 0)
                return lo ..< hi
            }

            guard let whole = absRange(nsRange) else { return }
            if query.options.wholeWord && !WordBoundary.isWholeWordString(str, nsRange: nsRange) { return }

            var groups: [Range<Int>?] = []
            for g in 0 ..< result.numberOfRanges {
                groups.append(absRange(result.range(at: g)))
            }
            out.append(Match(range: whole, groups: groups))
        }
        return out
    }

    private static func makeRegex(_ query: SearchQuery) -> NSRegularExpression? {
        var opts: NSRegularExpression.Options = [.anchorsMatchLines]
        if !query.options.caseSensitive { opts.insert(.caseInsensitive) }
        return try? NSRegularExpression(pattern: query.pattern, options: opts)
    }

    // Returns array of byte offsets indexed by UTF-16 code unit position.
    // u2b[i] = byte offset of UTF-16 unit i in the string's UTF-8 encoding.
    // Length = utf16.count + 1 (sentinel at end).
    private static func buildU16ToByteMap(_ s: String) -> [Int] {
        var map = [Int]()
        map.reserveCapacity(s.utf16.count + 1)
        var byteOffset = 0
        for scalar in s.unicodeScalars {
            let utf16Units = scalar.utf16.count  // 1 or 2
            let utf8Units = UTF8.width(scalar)
            for _ in 0 ..< utf16Units {
                map.append(byteOffset)
            }
            byteOffset += utf8Units
        }
        map.append(byteOffset) // sentinel
        return map
    }
}
