import AppKit
import CoreText
import BufferKit
import os

enum RKSignpost {
    static let enabled = ProcessInfo.processInfo.environment["EDITOR_PROFILE"] != nil
    static let log = OSLog(subsystem: "TextCore", category: "render")

    @inline(__always)
    static func interval<T>(_ name: StaticString, _ body: () -> T) -> T {
        guard enabled else { return body() }
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        defer { os_signpost(.end, log: log, name: name, signpostID: id) }
        return body()
    }

    @inline(__always)
    static func event(_ name: StaticString) {
        guard enabled else { return }
        os_signpost(.event, log: log, name: name)
    }
}

// Marked (IME-composing) text lives only in the view until the IME confirms it.
// It is drawn inline (underlined) but never written to the buffer until commit.
struct MarkedText {
    var string: String
    // byte offset in the buffer where the marked region begins
    var byteAnchor: Int
    // selected sub-range within the marked string (UTF-16 units, as Cocoa hands it)
    var selectedRange: NSRange
}

extension DocumentView: NSTextInputClient {

    // MARK: committed input

    public func insertText(_ string: Any, replacementRange: NSRange) {
        RKSignpost.event("input.insert")
        let str = Self.asString(string)
        // An IME commit arrives here; drop any marked state first.
        let hadMarked = marked != nil
        marked = nil
        if str.isEmpty {
            if hadMarked { setNeedsDisplay(bounds) }
            return
        }
        if str == "\n" || str == "\r\n" || str == "\r" { handleNewline(); return }
        if str == "\t" { handleTab(); return }
        editingDelegate?.documentView(self, insertText: str, replacing: replaceTarget(replacementRange))
    }

    // MARK: marked text (IME composition)

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        RKSignpost.event("input.mark")
        let str = Self.asString(string)
        if str.isEmpty {
            unmarkText()
            return
        }
        if marked == nil {
            marked = MarkedText(string: str, byteAnchor: selection.range.lowerBound, selectedRange: selectedRange)
        } else {
            marked?.string = str
            marked?.selectedRange = selectedRange
        }
        setNeedsDisplay(bounds)
    }

    public func unmarkText() {
        guard marked != nil else { return }
        marked = nil
        setNeedsDisplay(bounds)
    }

    public func hasMarkedText() -> Bool { marked != nil }

    public func markedRange() -> NSRange {
        guard let m = marked else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: m.byteAnchor, length: (m.string as NSString).length)
    }

    public func selectedRange() -> NSRange {
        let r = selection.range
        return NSRange(location: r.lowerBound, length: r.count)
    }

    // MARK: geometry queries for the IME candidate window

    public func firstRect(forCharacterRange range: NSRange, actualRange: UnsafeMutablePointer<NSRange>?) -> NSRect {
        actualRange?.pointee = range
        let r = caretRect() ?? CGRect(x: leadingInset, y: 0, width: 2, height: metrics.lineHeight)
        let inView = convert(r, to: nil)
        guard let win = window else { return inView }
        return win.convertToScreen(inView)
    }

    public func characterIndex(for point: NSPoint) -> Int {
        let p = convert(window?.convertPoint(fromScreen: point) ?? point, from: nil)
        let lineIdx = metrics.line(atFrameY: p.y, scrollScale: scrollScale, lineCount: cachedLineCount)
        guard let rl = lineCache[lineIdx] else { return cachedByteOffset(forLine: lineIdx) }
        let col = rl.byteColumn(forX: p.x - leadingInset, attrs: textAttrs)
        return cachedByteOffset(forLine: lineIdx) + col
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: UnsafeMutablePointer<NSRange>?) -> NSAttributedString? {
        // The composing UTF-16 substring lives in the marked state; everything else
        // is in the buffer (off-actor), so we only answer for marked text synchronously.
        guard let m = marked else { return nil }
        let ns = m.string as NSString
        let clamped = NSRange(location: 0, length: ns.length)
        actualRange?.pointee = clamped
        return NSAttributedString(string: m.string, attributes: textAttrs)
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .foregroundColor, .backgroundColor]
    }

    // MARK: helpers

    static func asString(_ any: Any) -> String {
        if let s = any as? String { return s }
        if let a = any as? NSAttributedString { return a.string }
        return ""
    }

    private func replaceTarget(_ replacementRange: NSRange) -> Range<Int> {
        if replacementRange.location == NSNotFound { return selection.range }
        let lo = replacementRange.location
        let hi = lo + replacementRange.length
        return lo..<hi
    }

    func drawMarkedText(in lineRange: Range<Int>, ctx: CGContext) {
        guard let m = marked, !m.string.isEmpty else { return }
        let lc = caretLineCol
        guard lineRange.contains(lc.line) else { return }
        let originY = metrics.frameY(forLine: lc.line, scrollScale: scrollScale)
        let x = caretRect()?.minX ?? leadingInset
        let attrs: [NSAttributedString.Key: Any] = [
            .font: editorFont,
            .foregroundColor: themeTextColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        let astr = NSAttributedString(string: m.string, attributes: attrs)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: originY + metrics.lineHeight)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: editorFont.ascender)
        let line = CTLineCreateWithAttributedString(astr)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
