import Foundation

struct PieceTable {
    var tree: PieceTree
    var original: OriginalBacking
    var add: AddBuffer
    var isFullyIndexed: Bool
    var totalNewlinesIndexed: Int

    init(original: OriginalBacking) {
        self.original = original
        self.add = AddBuffer()
        self.tree = PieceTree()
        self.isFullyIndexed = false
        self.totalNewlinesIndexed = 0
        if original.count > 0 {
            let p = Piece(source: .original, start: 0, length: original.count, newlineCount: 0)
            tree.insertLast(Node(p))
        } else {
            self.isFullyIndexed = true
        }
    }

    init(empty: Void) {
        self.original = OriginalBacking(data: Data())
        self.add = AddBuffer()
        self.tree = PieceTree()
        self.isFullyIndexed = true
        self.totalNewlinesIndexed = 0
    }

    var byteLength: Int { tree.totalBytes }
    var lineCount: Int { tree.totalNewlines + 1 }

    func bytesOf(_ piece: Piece) -> [UInt8] {
        switch piece.source {
        case .original: return original.bytes(in: piece.start ..< piece.start + piece.length)
        case .add: return add.bytes(in: piece.start ..< piece.start + piece.length)
        }
    }

    func newlinesInFirstHalf(of piece: Piece, upTo splitOffset: Int) -> Int {
        switch piece.source {
        case .original:
            return original.newlineCount(in: piece.start ..< piece.start + splitOffset)
        case .add:
            return add.newlineCount(in: piece.start ..< piece.start + splitOffset)
        }
    }

    private func newlinesInSubpiece(_ piece: Piece, from offset: Int, length: Int) -> Int {
        switch piece.source {
        case .original:
            return original.newlineCount(in: (piece.start + offset) ..< (piece.start + offset + length))
        case .add:
            return add.newlineCount(in: (piece.start + offset) ..< (piece.start + offset + length))
        }
    }

    mutating func finalizeNewlines(_ count: Int) {
        totalNewlinesIndexed = count
        isFullyIndexed = true
        if let root = tree.root, root.left == nil, root.right == nil,
           root.piece.source == .original {
            root.piece.newlineCount = count
            root.update()
        }
    }

    private mutating func splitAt(byteOffset: Int) {
        guard let (node, offsetInPiece) = tree.locate(byteOffset: byteOffset) else { return }
        guard offsetInPiece > 0 else { return }

        let firstNL = newlinesInFirstHalf(of: node.piece, upTo: offsetInPiece)
        let secondNL = node.piece.newlineCount - firstNL

        let p1 = Piece(
            source: node.piece.source,
            start: node.piece.start,
            length: offsetInPiece,
            newlineCount: firstNL
        )
        let p2 = Piece(
            source: node.piece.source,
            start: node.piece.start + offsetInPiece,
            length: node.piece.length - offsetInPiece,
            newlineCount: secondNL
        )
        tree.replacePiece(node, withFirst: p1, second: p2)
    }

    mutating func insert(_ bytes: [UInt8], at byteOffset: Int) throws {
        guard byteOffset >= 0 && byteOffset <= byteLength else {
            throw BufferError.rangeOutOfBounds(byteOffset ..< byteOffset)
        }
        let (start, length, newlines) = add.append(bytes)
        let newPiece = Piece(source: .add, start: start, length: length, newlineCount: newlines)

        if byteOffset == byteLength {
            tree.insertLast(Node(newPiece))
            return
        }

        splitAt(byteOffset: byteOffset)
        tree.insertAtOffset(Node(newPiece), atOffset: byteOffset)
    }

    mutating func delete(_ range: Range<Int>) throws {
        guard range.lowerBound >= 0 && range.upperBound <= byteLength else {
            throw BufferError.rangeOutOfBounds(range)
        }
        guard !range.isEmpty else { return }

        splitAt(byteOffset: range.lowerBound)
        splitAt(byteOffset: range.upperBound)

        let ps = tree.pieces()
        var accumulated = 0
        var filtered: [Piece] = []
        for p in ps {
            let pieceEnd = accumulated + p.length
            if !(accumulated >= range.lowerBound && pieceEnd <= range.upperBound) {
                filtered.append(p)
            }
            accumulated += p.length
        }
        tree.rebuild(from: filtered)
    }

    // O(n_pieces + k_edits) single-pass batch apply. Edits sorted ascending by lowerBound.
    mutating func applyBatchEdits(_ edits: [Edit]) throws {
        guard !edits.isEmpty else { return }
        for edit in edits {
            guard edit.range.lowerBound >= 0 && edit.range.upperBound <= byteLength else {
                throw BufferError.rangeOutOfBounds(edit.range)
            }
        }
        let sortedEdits = edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
        let originalPieces = tree.pieces()
        var result: [Piece] = []
        result.reserveCapacity(originalPieces.count + edits.count * 2)

        var bytePos = 0
        var editIdx = 0

        for piece in originalPieces {
            var localStart = bytePos
            let pieceEnd = bytePos + piece.length

            while editIdx < sortedEdits.count {
                let edit = sortedEdits[editIdx]
                let lo = edit.range.lowerBound
                let hi = edit.range.upperBound

                if lo >= pieceEnd { break }

                // Skip edits already behind us. A zero-width insert (lo == hi) must
                // NOT be skipped when it sits exactly at localStart — it still has to
                // emit its bytes. Only skip it once we've moved past its point.
                let isInsert = (lo == hi)
                if (isInsert && lo < localStart) || (!isInsert && hi <= localStart) {
                    editIdx += 1; continue
                }

                // Clamp lo to localStart in case edit started in a previous piece
                let effectiveLo = max(lo, localStart)

                // Emit piece portion before the edit
                if effectiveLo > localStart {
                    let headLen = effectiveLo - localStart
                    let headNL = newlinesInSubpiece(piece, from: localStart - bytePos, length: headLen)
                    result.append(Piece(source: piece.source, start: piece.start + (localStart - bytePos), length: headLen, newlineCount: headNL))
                }

                // Emit replacement (only when we encounter lo for the first time, i.e. lo >= localStart)
                if lo >= localStart && !edit.replacement.isEmpty {
                    let (addStart, addLen, addNL) = add.append(edit.replacement)
                    result.append(Piece(source: .add, start: addStart, length: addLen, newlineCount: addNL))
                }

                localStart = hi
                if hi >= pieceEnd {
                    editIdx += 1
                    break
                }
                editIdx += 1
            }

            // Emit remaining part of piece
            if localStart < pieceEnd {
                let tailLen = pieceEnd - localStart
                let tailNL = newlinesInSubpiece(piece, from: localStart - bytePos, length: tailLen)
                result.append(Piece(source: piece.source, start: piece.start + (localStart - bytePos), length: tailLen, newlineCount: tailNL))
            }

            bytePos = pieceEnd
        }

        // Handle edits past end of document (pure inserts at end)
        while editIdx < sortedEdits.count {
            let edit = sortedEdits[editIdx]
            if !edit.replacement.isEmpty && edit.range.lowerBound == bytePos {
                let (addStart, addLen, addNL) = add.append(edit.replacement)
                result.append(Piece(source: .add, start: addStart, length: addLen, newlineCount: addNL))
            }
            editIdx += 1
        }

        tree.rebuild(from: result)
    }

    func readRange(_ range: Range<Int>) -> [UInt8] {
        tree.readRange(range, subBytes: { piece, local in
            let lo = piece.start + local.lowerBound
            let hi = piece.start + local.upperBound
            switch piece.source {
            case .original: return original.bytes(in: lo ..< hi)
            case .add:      return add.bytes(in: lo ..< hi)
            }
        })
    }

    /// Build the original backing's sparse line index (one `memchr` pass). Idempotent.
    mutating func buildOriginalIndex() {
        original.buildLineIndex()
    }

    /// Scan the next chunk of the original into its sparse index; returns `true` when complete.
    @discardableResult
    mutating func indexOriginalChunk(maxBytes: Int) -> Bool {
        original.indexChunk(maxBytes: maxBytes)
    }

    func byteOffset(ofLine line: Int) -> Int {
        tree.byteOffset(ofLine: line, localOffsetAfterNewline: { self.localOffsetAfterNewline($0, $1) })
    }

    func newlinesBefore(byteOffset: Int) -> Int {
        tree.newlinesBefore(byteOffset: byteOffset, newlinesInPrefix: { self.newlinesInPrefix($0, $1) })
    }

    /// Byte offset *within* `piece` just after its `k`-th newline (1-based), or `piece.length`
    /// when the piece holds fewer than `k` newlines. Original pieces resolve this through the
    /// backing's sparse index + bounded scan — never a whole-piece copy.
    private func localOffsetAfterNewline(_ piece: Piece, _ k: Int) -> Int {
        guard k > 0 else { return 0 }
        switch piece.source {
        case .original:
            // The k-th newline within this piece is the (before + k)-th newline of the whole file,
            // whose following line start we look up globally, then map back into piece coordinates.
            let before = original.newlines(before: piece.start)
            let global = original.offset(ofLine: before + k)
            return min(max(global - piece.start, 0), piece.length)
        case .add:
            let bytes = add.bytes(in: piece.start ..< piece.start + piece.length)
            var found = 0
            for (i, b) in bytes.enumerated() where b == 0x0A {
                found += 1
                if found == k { return i + 1 }
            }
            return piece.length
        }
    }

    /// Newlines in the first `len` bytes of `piece`. Bounded `memchr` for original pieces.
    private func newlinesInPrefix(_ piece: Piece, _ len: Int) -> Int {
        guard len > 0 else { return 0 }
        switch piece.source {
        case .original: return original.newlineCount(in: piece.start ..< piece.start + len)
        case .add:      return add.newlineCount(in: piece.start ..< piece.start + len)
        }
    }

    func lineColumn(atByteOffset offset: Int) -> LineColumn {
        let nl = newlinesBefore(byteOffset: offset)
        let lineStartOffset = byteOffset(ofLine: nl)
        return LineColumn(line: nl + 1, column: offset - lineStartOffset)
    }

    func byteOffset(of lc: LineColumn) -> Int {
        let lineStart = byteOffset(ofLine: lc.line - 1)
        return lineStart + lc.column
    }
}
