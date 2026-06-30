import Foundation

public enum TextEncoding: Sendable, Equatable, Hashable {
    case utf8, utf8BOM, utf16LE, utf16BE, utf32LE, utf32BE, windows1252, isoLatin1

    public var bom: [UInt8] {
        switch self {
        case .utf8BOM:  return [0xEF, 0xBB, 0xBF]
        case .utf16LE:  return [0xFF, 0xFE]
        case .utf16BE:  return [0xFE, 0xFF]
        case .utf32LE:  return [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BE:  return [0x00, 0x00, 0xFE, 0xFF]
        default:        return []
        }
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE:        return .utf16LittleEndian
        case .utf16BE:        return .utf16BigEndian
        case .utf32LE:        return .utf32LittleEndian
        case .utf32BE:        return .utf32BigEndian
        case .windows1252:    return .windowsCP1252
        case .isoLatin1:      return .isoLatin1
        }
    }

    public var displayName: String {
        switch self {
        case .utf8:       return "UTF-8"
        case .utf8BOM:    return "UTF-8 (BOM)"
        case .utf16LE:    return "UTF-16 LE"
        case .utf16BE:    return "UTF-16 BE"
        case .utf32LE:    return "UTF-32 LE"
        case .utf32BE:    return "UTF-32 BE"
        case .windows1252: return "Windows-1252"
        case .isoLatin1:  return "Binary (Latin-1)"
        }
    }
}
