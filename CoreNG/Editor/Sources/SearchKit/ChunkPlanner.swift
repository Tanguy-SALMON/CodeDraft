struct Window: Sendable {
    let index: Int
    let start: Int
    let len: Int
    let ownedEnd: Int
}

struct ChunkPlanner {
    let chunkSize: Int
    let overlap: Int

    func windows(totalBytes: Int, scope: Range<Int>?) -> [Window] {
        let lo = scope?.lowerBound ?? 0
        let hi = scope?.upperBound ?? totalBytes
        guard lo < hi else { return [] }
        var out: [Window] = []
        var start = lo
        var i = 0
        while start < hi {
            let ownedEnd = min(start + chunkSize, hi)
            let end = min(start + chunkSize + overlap, hi)
            out.append(Window(index: i, start: start, len: end - start, ownedEnd: ownedEnd))
            start += chunkSize
            i += 1
        }
        return out
    }
}
