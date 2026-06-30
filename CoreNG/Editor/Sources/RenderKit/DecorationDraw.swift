import AppKit
import HighlightKit

extension ThemeColor {
    var nsColor: NSColor { NSColor(calibratedRed: r, green: g, blue: b, alpha: a) }
}

@MainActor
extension DocumentView {
    public weak var decorationSource: ViewportDecorationSource? {
        get { _decorationSource }
        set { _decorationSource = newValue }
    }

    public func decorationsChanged() {
        setNeedsDisplay(bounds)
    }

    func resolveDecorationCmds(
        visibleByteRange: Range<Int>,
        lineRange: Range<Int>,
        gutterWidth: CGFloat
    ) -> [DecorationDrawCmd] {
        guard let src = _decorationSource else { return [] }
        let decos = src.decorations(inByteRange: visibleByteRange)
        guard !decos.isEmpty else { return [] }

        var cmds: [DecorationDrawCmd] = []
        cmds.reserveCapacity(decos.count)

        let lh = metrics.lineHeight
        let ss = scrollScale
        let fw = frame.width

        for deco in decos {
            let dr = deco.range
            if dr.upperBound <= visibleByteRange.lowerBound || dr.lowerBound >= visibleByteRange.upperBound { continue }

            let startLine = lineForOffset(dr.lowerBound, in: lineRange)
            let endLine = lineForOffset(dr.upperBound - 1, in: lineRange)

            switch deco.kind {
            case .gutterMarker(let sym, let tint):
                let y = metrics.frameY(forLine: startLine, scrollScale: ss)
                let rect = NSRect(x: 0, y: y, width: gutterWidth, height: lh)
                cmds.append(DecorationDrawCmd(
                    deco: deco,
                    rect: rect,
                    shape: .gutterText(sym, NSPoint(x: 2, y: y + (lh - 12) / 2), tint.nsColor)
                ))

            case .background(let tint):
                for li in startLine...endLine {
                    let y = metrics.frameY(forLine: li, scrollScale: ss)
                    let rect = NSRect(x: gutterWidth, y: y, width: fw - gutterWidth, height: lh)
                    cmds.append(DecorationDrawCmd(deco: deco, rect: rect, shape: .fillRect(rect, tint.nsColor.withAlphaComponent(0.2))))
                }

            case .leftBorder(let tint):
                for li in startLine...endLine {
                    let y = metrics.frameY(forLine: li, scrollScale: ss)
                    let rect = NSRect(x: gutterWidth, y: y, width: 3, height: lh)
                    cmds.append(DecorationDrawCmd(deco: deco, rect: rect, shape: .borderRect(rect, tint.nsColor)))
                }

            case .inlineRun(let tint):
                let lineStart = cachedByteOffset(forLine: startLine)
                let lineEnd = cachedByteOffset(forLine: startLine + 1)
                let colLo = max(dr.lowerBound, lineStart) - lineStart
                let colHi = min(dr.upperBound, lineEnd) - lineStart
                if let rl = lineCache[startLine], colLo < colHi {
                    let x0 = leadingInset + rl.xOffset(forByteColumn: colLo, attrs: textAttrs)
                    let x1 = leadingInset + rl.xOffset(forByteColumn: colHi, attrs: textAttrs)
                    let y = metrics.frameY(forLine: startLine, scrollScale: ss)
                    let rect = NSRect(x: x0, y: y, width: max(x1 - x0, 2), height: lh)
                    cmds.append(DecorationDrawCmd(deco: deco, rect: rect, shape: .fillRect(rect, tint.nsColor.withAlphaComponent(0.25))))
                }
            }
        }

        return cmds
    }

    func drawDecorationCmds(_ cmds: [DecorationDrawCmd]) {
        for cmd in cmds {
            switch cmd.shape {
            case .gutterRect(let r, let c):
                c.setFill(); r.fill()
            case .fillRect(let r, let c):
                c.setFill(); r.fill()
            case .borderRect(let r, let c):
                c.setFill(); r.fill()
            case .gutterText(let s, let pt, let c):
                (s as NSString).draw(at: pt, withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: c
                ])
            }
        }
    }

    public func decoration(at point: NSPoint) -> RenderDecoration? {
        guard _decorationSource != nil else { return nil }
        let visibleByteRange = visibleByteRangeApprox()
        guard !visibleByteRange.isEmpty else { return nil }
        let lineRange = metrics.lineRange(
            intersecting: enclosingScrollView?.contentView.bounds ?? bounds,
            lineCount: cachedLineCount,
            scrollScale: scrollScale
        )
        guard !lineRange.isEmpty else { return nil }
        let cmds = resolveDecorationCmds(visibleByteRange: visibleByteRange, lineRange: lineRange, gutterWidth: leadingInset)
        for cmd in cmds.reversed() {
            if cmd.rect.contains(point) { return cmd.deco }
        }
        return nil
    }

    func lineForOffset(_ offset: Int, in lineRange: Range<Int>) -> Int {
        for li in lineRange {
            let lo = cachedByteOffset(forLine: li)
            let hi = cachedByteOffset(forLine: li + 1)
            if offset >= lo && offset < hi { return li }
        }
        return lineRange.lowerBound
    }

    func visibleByteRangeApprox() -> Range<Int> {
        let loLine = currentVisible.isEmpty ? 0 : currentVisible.lowerBound
        let hiLine = currentVisible.isEmpty ? 0 : currentVisible.upperBound
        let lo = cachedByteOffset(forLine: loLine)
        var hi = cachedByteOffset(forLine: hiLine)
        if hi == 0 && hiLine > 0 { hi = Int.max / 2 }
        guard lo < hi else { return 0..<0 }
        return lo..<hi
    }
}
