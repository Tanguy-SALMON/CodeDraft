import Foundation

public enum LineEnding: Sendable, Equatable {
    case lf, crlf, cr

    public var bytes: [UInt8] {
        switch self {
        case .lf:   return [0x0A]
        case .crlf: return [0x0D, 0x0A]
        case .cr:   return [0x0D]
        }
    }

    public static func detect(in s: UnsafeRawBufferPointer) -> LineEnding {
        var crlf = 0, cr = 0, lf = 0
        var i = 0
        while i < s.count {
            if s[i] == 0x0D {
                if i + 1 < s.count && s[i + 1] == 0x0A { crlf += 1; i += 2; continue }
                cr += 1
            } else if s[i] == 0x0A {
                lf += 1
            }
            i += 1
        }
        if crlf >= cr && crlf >= lf && crlf > 0 { return .crlf }
        if cr > lf && cr > 0 { return .cr }
        return .lf
    }

    public static func normalizeToLF(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        // fast check: any CR?
        var hasCR = false
        for b in data { if b == 0x0D { hasCR = true; break } }
        guard hasCR else { return data }

        var result = Data()
        result.reserveCapacity(data.count)
        var i = data.startIndex
        while i < data.endIndex {
            let b = data[i]
            if b == 0x0D {
                let next = data.index(after: i)
                if next < data.endIndex && data[next] == 0x0A {
                    // CRLF -> LF
                    result.append(0x0A)
                    i = data.index(after: next)
                    continue
                } else {
                    // lone CR -> LF
                    result.append(0x0A)
                }
            } else {
                result.append(b)
            }
            i = data.index(after: i)
        }
        return result
    }

    public static func restore(_ data: Data, to style: LineEnding) -> Data {
        switch style {
        case .lf:   return data  // identity
        case .crlf: return lfToCRLF(data)
        case .cr:   return lfToCR(data)
        }
    }

    private static func lfToCRLF(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        var result = Data()
        result.reserveCapacity(data.count + data.count / 20 + 16)
        for b in data {
            if b == 0x0A { result.append(0x0D) }
            result.append(b)
        }
        return result
    }

    private static func lfToCR(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        var result = Data(data)
        for i in result.indices { if result[i] == 0x0A { result[i] = 0x0D } }
        return result
    }
}
