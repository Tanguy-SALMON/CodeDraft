import Foundation
import BufferKit

public struct IndentEdit {
    public var byteOffset: Int
    public var deleteCount: Int
    public var insertion: String
    public init(byteOffset: Int, deleteCount: Int, insertion: String) {
        self.byteOffset = byteOffset
        self.deleteCount = deleteCount
        self.insertion = insertion
    }
}

public struct Indenter {
    public var settings: IndentSettings

    public init(settings: IndentSettings = .default) { self.settings = settings }

    public func leadingWhitespace(of line: String) -> String {
        var result = ""
        for ch in line {
            if ch == " " || ch == "\t" { result.append(ch) } else { break }
        }
        return result
    }

    public func autoIndentString(forLine line: String) -> String {
        "\n" + leadingWhitespace(of: line)
    }

    public func indent(lineOffsets: [(line: Int, byteOffset: Int)]) -> [IndentEdit] {
        lineOffsets.sorted { $0.byteOffset > $1.byteOffset }.map {
            IndentEdit(byteOffset: $0.byteOffset, deleteCount: 0, insertion: settings.unit)
        }
    }

    public func outdent(lineTexts: [(byteOffset: Int, text: String)]) -> [IndentEdit] {
        lineTexts.sorted { $0.byteOffset > $1.byteOffset }.compactMap { entry in
            let ws = leadingWhitespace(of: entry.text)
            if ws.isEmpty { return nil }
            let toRemove: String
            if !settings.useSpaces {
                if ws.hasPrefix("\t") { toRemove = "\t" } else { toRemove = String(ws.prefix(settings.width)) }
            } else {
                toRemove = String(ws.prefix(settings.width))
            }
            if toRemove.isEmpty { return nil }
            return IndentEdit(byteOffset: entry.byteOffset, deleteCount: toRemove.utf8.count, insertion: "")
        }
    }

    public func reflow(lines: [(byteOffset: Int, text: String)], from source: IndentSettings, to target: IndentSettings) -> [IndentEdit] {
        lines.sorted { $0.byteOffset > $1.byteOffset }.compactMap { entry in
            let ws = leadingWhitespace(of: entry.text)
            if ws.isEmpty { return nil }
            let level = indentLevel(ws, sourceWidth: source.width)
            let newWS = String(repeating: target.unit, count: level)
            if newWS == ws { return nil }
            return IndentEdit(byteOffset: entry.byteOffset, deleteCount: ws.utf8.count, insertion: newWS)
        }
    }

    func indentLevel(_ ws: String, sourceWidth: Int) -> Int {
        var columns = 0
        for ch in ws {
            if ch == "\t" { columns += sourceWidth } else { columns += 1 }
        }
        return sourceWidth > 0 ? columns / sourceWidth : 0
    }
}
