import Foundation

/// Memory-mapped original file bytes plus a sparse line-start index.
///
/// The whole file is never copied. Newline counting and line↔offset lookups run directly on the
/// mmap'd bytes via `memchr` (SIMD-backed in libc), and a sparse checkpoint array (one entry per
/// `stride` lines) bounds every lookup to a single ≤`stride`-line scan — **O(log C + stride)**
/// instead of O(file). This is what lets a 200 MB+ file open and scroll smoothly instead of
/// materialising the whole file on every line lookup.
struct OriginalBacking {
    let data: Data

    /// `checkpoints[k]` = byte offset where line `k * stride` begins (`checkpoints[0] == 0`).
    private(set) var checkpoints: [Int]
    /// Total 0x0A count across the whole file. Valid once `isIndexed`.
    private(set) var totalNewlines: Int
    /// Whether the sparse index has been built.
    private(set) var isIndexed: Bool

    /// Lines between checkpoints. 2048 lines keeps the index well under 1 MB even for a 100 GB file.
    static let stride = 2048

    init(url: URL) throws {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { throw BufferError.cannotOpen(url) }
        self.data = d
        self.checkpoints = [0]
        self.totalNewlines = 0
        self.isIndexed = d.isEmpty
    }

    init(data: Data) {
        self.data = data
        self.checkpoints = [0]
        self.totalNewlines = 0
        self.isIndexed = false
        buildLineIndex()   // small / in-memory buffers index eagerly
    }

    var count: Int { data.count }

    func bytes(in r: Range<Int>) -> [UInt8] { Array(data[r]) }

    /// Count 0x0A in `r` directly on the mmap'd bytes (no copy) via `memchr`.
    func newlineCount(in r: Range<Int>) -> Int {
        guard !r.isEmpty, r.lowerBound >= 0, r.upperBound <= data.count else { return 0 }
        return data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var p = base + r.lowerBound
            var remaining = r.count
            var count = 0
            while remaining > 0, let hit = memchr(p, 0x0A, remaining) {
                let consumed = UnsafeRawPointer(hit) - p + 1
                count += 1
                p = UnsafeRawPointer(hit) + 1
                remaining -= consumed
            }
            return count
        }
    }

    /// Build the sparse checkpoint index + total newline count in a single `memchr` pass. Idempotent.
    mutating func buildLineIndex() {
        guard !isIndexed else { return }
        var cps: [Int] = [0]
        var nl = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var p = base
            var remaining = data.count
            while remaining > 0, let hit = memchr(p, 0x0A, remaining) {
                nl += 1
                if nl % Self.stride == 0 {
                    cps.append((UnsafeRawPointer(hit) - base) + 1)   // start of the next line
                }
                let consumed = UnsafeRawPointer(hit) - p + 1
                p = UnsafeRawPointer(hit) + 1
                remaining -= consumed
            }
        }
        checkpoints = cps
        totalNewlines = nl
        isIndexed = true
    }

    /// Byte offset where 0-based `line` begins — jump to the nearest checkpoint, then a bounded
    /// (≤`stride`-line) `memchr` scan. Correct even before `buildLineIndex()` (falls back to a
    /// scan from offset 0, still `memchr`-fast).
    func offset(ofLine line: Int) -> Int {
        if line <= 0 { return 0 }
        let cpIdx = min(line / Self.stride, checkpoints.count - 1)
        let startOff = checkpoints[cpIdx]
        let skip = line - cpIdx * Self.stride
        if skip <= 0 { return startOff }
        return data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return startOff }
            var p = base + startOff
            var remaining = data.count - startOff
            var need = skip
            var off = data.count            // fewer than `skip` newlines remain → end of file
            while need > 0, remaining > 0, let hit = memchr(p, 0x0A, remaining) {
                need -= 1
                let consumed = UnsafeRawPointer(hit) - p + 1
                if need == 0 { off = (UnsafeRawPointer(hit) - base) + 1 }
                p = UnsafeRawPointer(hit) + 1
                remaining -= consumed
            }
            return off
        }
    }

    /// Number of newlines strictly before `offset` — checkpoint binary search + bounded scan.
    func newlines(before offset: Int) -> Int {
        let capped = min(max(offset, 0), data.count)
        if capped == 0 { return 0 }
        var lo = 0, hi = checkpoints.count - 1, cpIdx = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if checkpoints[mid] <= capped { cpIdx = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return cpIdx * Self.stride + newlineCount(in: checkpoints[cpIdx] ..< capped)
    }
}
