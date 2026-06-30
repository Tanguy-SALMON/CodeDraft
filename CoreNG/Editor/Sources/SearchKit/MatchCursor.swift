actor MatchCursor {
    private var matches: [Match] = []
    private(set) var currentIndex: Int?

    func reset() {
        matches = []
        currentIndex = nil
    }

    func append(_ m: Match) {
        matches.append(m)
    }

    func next(wrap: Bool) -> Match? {
        guard !matches.isEmpty else { return nil }
        let n = (currentIndex ?? -1) + 1
        if n >= matches.count {
            guard wrap else { return nil }
            currentIndex = 0
        } else {
            currentIndex = n
        }
        return matches[currentIndex!]
    }

    func previous(wrap: Bool) -> Match? {
        guard !matches.isEmpty else { return nil }
        if let idx = currentIndex {
            if idx == 0 {
                guard wrap else { return nil }
                currentIndex = matches.count - 1
            } else {
                currentIndex = idx - 1
            }
        } else {
            currentIndex = matches.count - 1
        }
        return matches[currentIndex!]
    }

    func position() -> (current: Int?, total: Int) {
        (currentIndex.map { $0 + 1 }, matches.count)
    }

    func nearest(toOffset o: Int) {
        guard !matches.isEmpty else { currentIndex = nil; return }
        // Binary search: first match whose start >= o
        var lo = 0, hi = matches.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if matches[mid].range.lowerBound < o { lo = mid + 1 } else { hi = mid }
        }
        // Set so next() will go to lo (the first match >= o)
        currentIndex = lo > 0 ? lo - 1 : nil
    }

    func allMatches() -> [Match] { matches }

    func count() -> Int { matches.count }
}
