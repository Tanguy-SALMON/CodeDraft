import AppKit
import CoreText

final class RenderLine {
    let index: Int
    let text: String
    private var _ctLine: CTLine?
    private var _attrs: [NSAttributedString.Key: Any]?

    init(index: Int, text: String) {
        self.index = index
        self.text = text
    }

    func ctLine(attrs: [NSAttributedString.Key: Any]) -> CTLine {
        if let l = _ctLine, let a = _attrs, NSDictionary(dictionary: a).isEqual(to: attrs) { return l }
        let as_ = NSAttributedString(string: text, attributes: attrs)
        let l = CTLineCreateWithAttributedString(as_)
        _ctLine = l
        _attrs = attrs
        return l
    }

    func invalidateCTLine() { _ctLine = nil; _attrs = nil }

    func xOffset(forByteColumn col: Int, attrs: [NSAttributedString.Key: Any]) -> CGFloat {
        let line = ctLine(attrs: attrs)
        let utf8 = text.utf8
        let clampedCol = min(col, utf8.count)
        let byteIdx = utf8.index(utf8.startIndex, offsetBy: clampedCol)
        let strIdx = byteIdx.samePosition(in: text) ?? text.startIndex
        let charIdx = text.distance(from: text.startIndex, to: strIdx)
        return CGFloat(CTLineGetOffsetForStringIndex(line, charIdx, nil))
    }

    func byteColumn(forX x: CGFloat, attrs: [NSAttributedString.Key: Any]) -> Int {
        let line = ctLine(attrs: attrs)
        let charIdx = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        guard charIdx != kCFNotFound else { return text.utf8.count }
        let clampedIdx = min(charIdx, text.count)
        let strIdx = text.index(text.startIndex, offsetBy: clampedIdx)
        let utf8Idx = strIdx.samePosition(in: text.utf8) ?? text.utf8.startIndex
        return text.utf8.distance(from: text.utf8.startIndex, to: utf8Idx)
    }
}
