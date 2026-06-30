import AppKit

final class WrapController {
    var config: PresentationConfig
    private var wrapCache: [Int: Int] = [:]
    private var totalCached: Int = 0
    private var cachedSum: Int = 0

    var averageRows: Double { totalCached > 0 ? Double(cachedSum) / Double(totalCached) : 1.0 }

    init(config: PresentationConfig) { self.config = config }

    func containerWidth(viewport: CGFloat, gutter: CGFloat) -> CGFloat {
        config.softWrap ? max(1, viewport - gutter) : .greatestFiniteMagnitude
    }

    func recordVisualRows(line: Int, count: Int) {
        if wrapCache[line] == nil {
            totalCached += 1
            cachedSum += count
        } else {
            cachedSum += count - (wrapCache[line] ?? 0)
        }
        wrapCache[line] = count
    }

    func cachedRows(line: Int) -> Int? { wrapCache[line] }

    func reset() { wrapCache.removeAll(); totalCached = 0; cachedSum = 0 }

    func estimatedHeight(lineCount: Int, lineHeight: CGFloat) -> CGFloat {
        CGFloat(lineCount) * CGFloat(averageRows) * lineHeight
    }
}
