import BufferKit

extension EditSession {
    public func addCaretBelow() async {
        var items = selections.items
        var added: [Selection] = []
        for sel in selections.items where sel.isCaret {
            let lc = await buffer.lineColumn(atByteOffset: sel.caret)
            let col = lc.column
            let nextLine = lc.line + 1
            let lineCount = await buffer.lineCount
            if nextLine > lineCount { continue }
            let lineStart = await buffer.byteOffset(ofLineStart: nextLine)
            let lineEnd: Int
            if nextLine < lineCount {
                lineEnd = await buffer.byteOffset(ofLineStart: nextLine + 1)
            } else {
                lineEnd = await buffer.byteLength
            }
            let trailingByte = lineEnd > lineStart ? await readBytes(lineEnd - 1 ..< lineEnd) : []
            let lineContentEnd = trailingByte == [0x0A] ? lineEnd - 1 : lineEnd
            let off = min(lineStart + col, lineContentEnd)
            added.append(Selection(anchor: off, head: off))
        }
        for s in added { items.append(s) }
        updateSelections(SelectionSet(items))
        selectionDirty = true
    }

    public func addCaretAbove() async {
        var items = selections.items
        var added: [Selection] = []
        for sel in selections.items where sel.isCaret {
            let lc = await buffer.lineColumn(atByteOffset: sel.caret)
            let col = lc.column
            let prevLine = lc.line - 1
            if prevLine < 1 { continue }
            let lineStart = await buffer.byteOffset(ofLineStart: prevLine)
            let lineEnd = await buffer.byteOffset(ofLineStart: prevLine + 1)
            let trailingByte = lineEnd > lineStart ? await readBytes(lineEnd - 1 ..< lineEnd) : []
            let lineContentEnd = trailingByte == [0x0A] ? lineEnd - 1 : lineEnd
            let off = min(lineStart + col, lineContentEnd)
            added.append(Selection(anchor: off, head: off))
        }
        for s in added { items.append(s) }
        updateSelections(SelectionSet(items))
        selectionDirty = true
    }

    public func addNextOccurrence() async {
        guard let primary = selections.items.last, !primary.isCaret else { return }
        let needle = await readBytes(primary.range)
        guard !needle.isEmpty else { return }
        let searchStart = selections.items.last?.range.upperBound ?? 0
        let bufLen = await buffer.byteLength
        if let hit = await findForward(needle, from: searchStart, bufLen: bufLen) {
            var items = selections.items
            items.append(Selection(anchor: hit.lowerBound, head: hit.upperBound))
            updateSelections(SelectionSet(items))
            selectionDirty = true
        } else if searchStart > 0, let hit = await findForward(needle, from: 0, bufLen: bufLen) {
            var items = selections.items
            items.append(Selection(anchor: hit.lowerBound, head: hit.upperBound))
            updateSelections(SelectionSet(items))
            selectionDirty = true
        }
    }

    public func selectColumn(fromLine: Int, toLine: Int, fromColumn: Int, toColumn: Int) async {
        var items: [Selection] = []
        let lo = min(fromLine, toLine)
        let hi = max(fromLine, toLine)
        let lineCount = await buffer.lineCount
        let bufLen = await buffer.byteLength
        for line in lo...hi {
            if line > lineCount { break }
            let lineStart = await buffer.byteOffset(ofLineStart: line)
            let lineEnd: Int
            if line < lineCount {
                lineEnd = await buffer.byteOffset(ofLineStart: line + 1)
            } else {
                lineEnd = bufLen
            }
            let trailingByte = lineEnd > lineStart ? await readBytes(lineEnd - 1 ..< lineEnd) : []
            let lineContentEnd = trailingByte == [0x0A] ? lineEnd - 1 : lineEnd
            let startOff = min(lineStart + fromColumn, lineContentEnd)
            let endOff = min(lineStart + toColumn, lineContentEnd)
            items.append(Selection(anchor: startOff, head: endOff))
        }
        if items.isEmpty { return }
        updateSelections(SelectionSet(items))
        selectionDirty = true
    }

    public func clearSecondaryCarets() {
        guard !selections.items.isEmpty else { return }
        let primary = selections.items[selections.items.count - 1]
        updateSelections(SelectionSet([primary]))
        selectionDirty = true
    }

    func findForward(_ needle: [UInt8], from: Int, bufLen: Int) async -> Range<Int>? {
        guard !needle.isEmpty, from < bufLen else { return nil }
        let chunkSize = 65536
        var pos = from
        while pos < bufLen {
            let end = min(pos + chunkSize + needle.count - 1, bufLen)
            let chunk = await readBytes(pos ..< end)
            if let hit = linearSearch(needle, in: chunk) {
                return (pos + hit) ..< (pos + hit + needle.count)
            }
            pos += chunkSize
        }
        return nil
    }

    private func linearSearch(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        let n = needle.count, h = haystack.count
        guard n > 0, h >= n else { return nil }
        outer: for i in 0...(h - n) {
            for j in 0..<n {
                if haystack[i + j] != needle[j] { continue outer }
            }
            return i
        }
        return nil
    }
}
