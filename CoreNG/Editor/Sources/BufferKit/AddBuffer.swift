struct AddBuffer {
    private(set) var storage: [UInt8] = []
    mutating func append(_ bytes: [UInt8]) -> (start: Int, length: Int, newlines: Int) {
        let start = storage.count
        storage.append(contentsOf: bytes)
        var nl = 0
        for b in bytes where b == 0x0A { nl += 1 }
        return (start, bytes.count, nl)
    }
    func bytes(in range: Range<Int>) -> [UInt8] { Array(storage[range]) }
    func newlineCount(in r: Range<Int>) -> Int {
        var n = 0
        for b in storage[r] where b == 0x0A { n += 1 }
        return n
    }
}
