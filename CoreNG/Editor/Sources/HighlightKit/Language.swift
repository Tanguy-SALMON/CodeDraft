/// Supported language identifiers.
public enum LanguageID: String, Sendable, CaseIterable {
    case swift
    case json
    case c
    case cpp
    case objc
    case generic
}

/// Metadata about a language plus its file-extension set.
public struct Language: Sendable {
    public let id: LanguageID
    public let name: String
    public let extensions: Set<String>

    public static let all: [Language] = [
        Language(id: .swift,   name: "Swift",        extensions: ["swift"]),
        Language(id: .json,    name: "JSON",          extensions: ["json", "jsonc"]),
        Language(id: .c,       name: "C",             extensions: ["c", "h"]),
        Language(id: .cpp,     name: "C++",           extensions: ["cpp", "cxx", "cc", "hpp", "hxx", "hh", "mm"]),
        Language(id: .objc,    name: "Objective-C",   extensions: ["m"]),
        Language(id: .generic, name: "Plain Text",    extensions: []),
    ]

    // MARK: — Lookup helpers

    public static func forFileName(_ name: String) -> Language? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let ext = String(name[name.index(after: dot)...]).lowercased()
        return forExtension(ext)
    }

    public static func forExtension(_ ext: String) -> Language? {
        let lower = ext.lowercased()
        return all.first { $0.extensions.contains(lower) }
    }
}
