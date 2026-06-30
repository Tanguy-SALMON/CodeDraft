import Foundation

enum Replacer {
    static func expand(template: String, isRegex: Bool, groupBytes: [[UInt8]]) -> [UInt8] {
        if !isRegex { return expandEscapesOnly(template) }
        var out: [UInt8] = []
        let scalars = Array(template.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if (c == "$" || c == "\\"), i + 1 < scalars.count {
                let next = scalars[i + 1]
                // Handle ${n} / $nn
                if c == "$" && next == "{" {
                    // find closing }
                    var j = i + 2
                    while j < scalars.count && scalars[j] != "}" { j += 1 }
                    let numStr = String(String.UnicodeScalarView(scalars[(i+2)..<j]))
                    if let n = Int(numStr) {
                        if n < groupBytes.count { out += groupBytes[n] }
                        i = j + 1; continue
                    }
                } else if let digit = digitValue(next) {
                    if digit < groupBytes.count { out += groupBytes[digit] }
                    i += 2; continue
                } else if c == "$" && next == "$" {
                    out.append(0x24); i += 2; continue
                } else if c == "\\" && next == "n" {
                    out.append(0x0A); i += 2; continue
                } else if c == "\\" && next == "t" {
                    out.append(0x09); i += 2; continue
                } else if c == "\\" && next == "$" {
                    out.append(0x24); i += 2; continue
                }
            }
            out += Array(String(c).utf8)
            i += 1
        }
        return out
    }

    private static func expandEscapesOnly(_ template: String) -> [UInt8] {
        var out: [UInt8] = []
        let scalars = Array(template.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "\\" && i + 1 < scalars.count {
                let next = scalars[i + 1]
                if next == "n" { out.append(0x0A); i += 2; continue }
                if next == "t" { out.append(0x09); i += 2; continue }
            }
            out += Array(String(c).utf8)
            i += 1
        }
        return out
    }

    private static func digitValue(_ s: Unicode.Scalar) -> Int? {
        guard s.value >= 0x30 && s.value <= 0x39 else { return nil }
        return Int(s.value - 0x30)
    }
}
