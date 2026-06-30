import Foundation

struct OriginalBacking {
    let data: Data
    init(url: URL) throws {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { throw BufferError.cannotOpen(url) }
        self.data = d
    }
    init(data: Data) { self.data = data }
    var count: Int { data.count }
    func bytes(in r: Range<Int>) -> [UInt8] { Array(data[r]) }
    func newlineCount(in r: Range<Int>) -> Int {
        var n = 0
        for b in data[r] where b == 0x0A { n += 1 }
        return n
    }
}
