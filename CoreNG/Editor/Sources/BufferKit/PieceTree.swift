final class Node {
    var piece: Piece
    var left: Node?
    var right: Node?
    var height: Int = 1
    var subtreeBytes: Int = 0
    var subtreeNewlines: Int = 0

    init(_ p: Piece) {
        piece = p
        update()
    }

    func update() {
        subtreeBytes = (left?.subtreeBytes ?? 0) + piece.length + (right?.subtreeBytes ?? 0)
        subtreeNewlines = (left?.subtreeNewlines ?? 0) + piece.newlineCount + (right?.subtreeNewlines ?? 0)
        height = 1 + max(left?.height ?? 0, right?.height ?? 0)
    }
}

struct PieceTree {
    var root: Node?
    var totalBytes: Int { root?.subtreeBytes ?? 0 }
    var totalNewlines: Int { root?.subtreeNewlines ?? 0 }

    private func ht(_ n: Node?) -> Int { n?.height ?? 0 }

    private func rotateRight(_ y: Node) -> Node {
        let x = y.left!
        y.left = x.right
        x.right = y
        y.update()
        x.update()
        return x
    }

    private func rotateLeft(_ x: Node) -> Node {
        let y = x.right!
        x.right = y.left
        y.left = x
        x.update()
        y.update()
        return y
    }

    private func balance(_ n: Node) -> Node {
        n.update()
        let bf = ht(n.right) - ht(n.left)
        if bf > 1 {
            if ht(n.right!.left) > ht(n.right!.right) {
                n.right = rotateRight(n.right!)
            }
            return rotateLeft(n)
        }
        if bf < -1 {
            if ht(n.left!.right) > ht(n.left!.left) {
                n.left = rotateLeft(n.left!)
            }
            return rotateRight(n)
        }
        return n
    }

    // Insert as rightmost node (append).
    mutating func insertLast(_ node: Node) {
        root = insertLastHelper(root, node)
    }

    private func insertLastHelper(_ n: Node?, _ node: Node) -> Node {
        guard let n = n else { return node }
        n.right = insertLastHelper(n.right, node)
        return balance(n)
    }

    // Insert as leftmost node (prepend subtree).
    private func insertLeftmost(_ n: Node?, _ node: Node) -> Node {
        guard let n = n else { return node }
        n.left = insertLeftmost(n.left, node)
        return balance(n)
    }

    // Insert node at a specific byte-offset boundary (O(log n)).
    // `atOffset` must be a piece boundary (not inside a piece).
    mutating func insertAtOffset(_ node: Node, atOffset offset: Int) {
        root = insertAtOffsetHelper(root, node, offset)
    }

    private func insertAtOffsetHelper(_ n: Node?, _ node: Node, _ offset: Int) -> Node {
        guard let n = n else { return node }
        let leftBytes = n.left?.subtreeBytes ?? 0
        // Node n covers [leftBytes, leftBytes + piece.length)
        // If offset <= leftBytes, go left
        if offset <= leftBytes {
            n.left = insertAtOffsetHelper(n.left, node, offset)
            return balance(n)
        }
        // offset > leftBytes; insert after n or into right subtree
        n.right = insertAtOffsetHelper(n.right, node, offset - leftBytes - n.piece.length)
        return balance(n)
    }

    // In-order traversal collecting all pieces.
    func pieces() -> [Piece] {
        var result: [Piece] = []
        result.reserveCapacity(32)
        inorder(root, &result)
        return result
    }

    private func inorder(_ n: Node?, _ acc: inout [Piece]) {
        guard let n = n else { return }
        inorder(n.left, &acc)
        acc.append(n.piece)
        inorder(n.right, &acc)
    }

    // Find which node contains byteOffset. Returns node and offset within piece.
    func locate(byteOffset: Int) -> (node: Node, offsetInPiece: Int)? {
        var node = root
        var remaining = byteOffset
        while let n = node {
            let leftBytes = n.left?.subtreeBytes ?? 0
            if remaining < leftBytes {
                node = n.left
            } else {
                remaining -= leftBytes
                if remaining < n.piece.length {
                    return (n, remaining)
                }
                remaining -= n.piece.length
                node = n.right
            }
        }
        return nil
    }

    // Returns byte offset where the given 0-based line number starts.
    //
    // Navigation uses only the per-subtree newline/byte counts (O(log n)); the intra-piece step
    // is delegated to `localOffsetAfterNewline(piece, k)` — the byte offset *within* `piece` just
    // after its `k`-th newline (or `piece.length`). For original pieces the caller resolves this
    // via a sparse index + bounded `memchr` scan, so no piece is ever fully materialised.
    func byteOffset(ofLine line: Int, localOffsetAfterNewline: (Piece, Int) -> Int) -> Int {
        guard line > 0 else { return 0 }
        var node = root
        var remaining = line
        var bytesSoFar = 0
        while let n = node {
            let leftNL = n.left?.subtreeNewlines ?? 0
            let leftBytes = n.left?.subtreeBytes ?? 0
            if remaining <= leftNL {
                node = n.left
            } else {
                remaining -= leftNL
                bytesSoFar += leftBytes
                if remaining <= n.piece.newlineCount {
                    return bytesSoFar + localOffsetAfterNewline(n.piece, remaining)
                }
                remaining -= n.piece.newlineCount
                bytesSoFar += n.piece.length
                node = n.right
            }
        }
        return totalBytes
    }

    // Count newlines strictly before byteOffset.
    //
    // The intra-piece prefix count is delegated to `newlinesInPrefix(piece, len)` (newlines in the
    // first `len` bytes of `piece`) so original pieces can use a bounded `memchr` scan instead of a
    // whole-piece copy.
    func newlinesBefore(byteOffset: Int, newlinesInPrefix: (Piece, Int) -> Int) -> Int {
        var node = root
        var remaining = byteOffset
        var nlCount = 0
        while let n = node {
            let leftBytes = n.left?.subtreeBytes ?? 0
            let leftNL = n.left?.subtreeNewlines ?? 0
            if remaining <= leftBytes {
                node = n.left
            } else {
                remaining -= leftBytes
                nlCount += leftNL
                if remaining <= n.piece.length {
                    return nlCount + newlinesInPrefix(n.piece, remaining)
                }
                nlCount += n.piece.newlineCount
                remaining -= n.piece.length
                node = n.right
            }
        }
        return nlCount
    }

    // Replace the piece in a node (by object identity) with two pieces (O(log n)).
    mutating func replacePiece(_ target: Node, withFirst p1: Piece, second p2: Piece) {
        root = doReplace(root, target, p1, p2)
    }

    private func doReplace(_ n: Node?, _ target: Node, _ p1: Piece, _ p2: Piece) -> Node? {
        guard let n = n else { return nil }
        if n === target {
            n.piece = p1
            // p2 goes immediately after n in in-order: leftmost of right subtree
            n.right = insertLeftmost(n.right, Node(p2))
            n.update()
            return balance(n)
        }
        n.left = doReplace(n.left, target, p1, p2)
        n.right = doReplace(n.right, target, p1, p2)
        return balance(n)
    }

    // Rebuild tree from a flat array of pieces (balanced construction, O(n)).
    mutating func rebuild(from pieces: [Piece]) {
        root = buildBalanced(pieces, 0, pieces.count)
    }

    private func buildBalanced(_ pieces: [Piece], _ lo: Int, _ hi: Int) -> Node? {
        guard lo < hi else { return nil }
        let mid = (lo + hi) / 2
        let n = Node(pieces[mid])
        n.left = buildBalanced(pieces, lo, mid)
        n.right = buildBalanced(pieces, mid + 1, hi)
        n.update()
        return n
    }

    // Collect bytes for a range (O(log n + output)).
    //
    // `subBytes(piece, localRange)` returns only the requested slice of a piece — for original
    // pieces that reads just those bytes off the mmap'd file, so a small read never copies the
    // whole (potentially hundreds-of-MB) piece.
    func readRange(_ range: Range<Int>, subBytes: (Piece, Range<Int>) -> [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(range.count)
        collectRange(root, range.lowerBound, range.upperBound, 0, &result, subBytes)
        return result
    }

    private func collectRange(
        _ n: Node?,
        _ lo: Int, _ hi: Int,
        _ base: Int,
        _ out: inout [UInt8],
        _ subBytes: (Piece, Range<Int>) -> [UInt8]
    ) {
        guard let n = n else { return }
        let leftBytes = n.left?.subtreeBytes ?? 0
        let nodeStart = base + leftBytes
        let nodeEnd = nodeStart + n.piece.length

        if lo < nodeStart {
            collectRange(n.left, lo, hi, base, &out, subBytes)
        }
        if lo < nodeEnd && hi > nodeStart {
            let pieceFrom = max(lo, nodeStart) - nodeStart
            let pieceTo = min(hi, nodeEnd) - nodeStart
            out.append(contentsOf: subBytes(n.piece, pieceFrom..<pieceTo))
        }
        if hi > nodeEnd {
            collectRange(n.right, lo, hi, nodeStart + n.piece.length, &out, subBytes)
        }
    }
}
