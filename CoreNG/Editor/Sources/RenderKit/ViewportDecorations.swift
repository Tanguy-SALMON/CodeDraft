import AppKit
import HighlightKit

// A concrete, working ViewportDecorationSource. RenderKit cannot import HostKit
// (HostKit -> RenderKit), so the host feeds resolved decorations in here as plain
// RenderDecoration values; this type holds the snapshot, answers visible-range
// queries, shifts anchors on edits (so a gutter marker tracks its line when text
// above it changes), and carries per-id revert closures for click hit-testing.
@MainActor
public final class ViewportDecorations: ViewportDecorationSource {
    private var items: [RenderDecoration] = []
    private var reverts: [AnyHashable: () -> Void] = [:]

    public init() {}

    public func set(_ decos: [RenderDecoration]) {
        items = decos.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public func setRevert(_ id: AnyHashable, _ action: (() -> Void)?) {
        if let a = action { reverts[id] = a } else { reverts.removeValue(forKey: id) }
    }

    public func revert(_ deco: RenderDecoration) {
        reverts[deco.id]?()
    }

    public func decorations(inByteRange range: Range<Int>) -> [RenderDecoration] {
        decoFilterByRange(items, visibleRange: range)
    }

    // Shift/clamp anchors after an edit (mirrors HostKit.DecorationStore.applyEdit
    // for the viewport-resident snapshot). Keeps markers attached to their text.
    public func applyEdit(editRange: Range<Int>, insertedLength: Int) {
        items = ViewportDecorations.shifted(items, editRange: editRange, insertedLength: insertedLength)
    }

    nonisolated static func shifted(_ items: [RenderDecoration], editRange: Range<Int>, insertedLength: Int) -> [RenderDecoration] {
        let delta = insertedLength - editRange.count
        let lo = editRange.lowerBound
        let hi = editRange.upperBound
        var out: [RenderDecoration] = []
        out.reserveCapacity(items.count)
        for dec in items {
            let r = dec.range
            // fully inside a deleting edit: drop (matches HostKit.DecorationStore)
            if r.lowerBound >= lo && r.upperBound <= hi && delta < 0 { continue }
            if r.upperBound <= lo { out.append(dec); continue }
            if r.lowerBound >= hi {
                out.append(RenderDecoration(range: (r.lowerBound + delta)..<(r.upperBound + delta), kind: dec.kind, id: dec.id))
                continue
            }
            let newLo = r.lowerBound < lo ? r.lowerBound : r.lowerBound + delta
            let newHi = r.upperBound > hi ? r.upperBound + delta : min(r.upperBound, lo + insertedLength)
            if newLo >= newHi { continue }
            out.append(RenderDecoration(range: newLo..<newHi, kind: dec.kind, id: dec.id))
        }
        return out
    }
}
