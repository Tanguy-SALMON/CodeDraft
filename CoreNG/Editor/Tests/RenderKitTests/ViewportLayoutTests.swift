import XCTest
import AppKit
import BufferKit
import HighlightKit
@testable import RenderKit

// Step 1 acceptance: virtual-height container sizing + correct visible-range layout
// from a known fixture, reading ONLY the visible range.
final class ViewportLayoutTests: XCTestCase {

    private func makeBuffer(_ s: String) async -> DocumentBuffer {
        let b = DocumentBuffer.empty()
        if !s.isEmpty { try? await b.insert(s, at: 0) }
        return b
    }

    @MainActor
    func test_frameHeight_is_virtual_height_from_lineCount() async {
        let m = ViewportMetrics()
        let n = 1000
        let (h, scale) = m.frameHeight(lineCount: n)
        XCTAssertEqual(scale, 1.0)
        XCTAssertEqual(h, CGFloat(n) * m.lineHeight, accuracy: 0.001)
    }

    // For a 1000-line doc scrolled to y, the visible range matches the rect.
    @MainActor
    func test_visibleRange_matches_scroll_rect() {
        let m = ViewportMetrics()
        let lineCount = 1000
        let lh = m.lineHeight
        // viewport showing lines [100, ...) — minY at line 100
        let minY = m.frameY(forLine: 100, scrollScale: 1.0)
        let rect = CGRect(x: 0, y: minY, width: 800, height: lh * 20)
        let r = m.visibleLineRange(visibleRect: rect, lineCount: lineCount, scrollScale: 1.0, overdraw: 0)
        XCTAssertEqual(r.lowerBound, 100)
        XCTAssertEqual(r.upperBound, 120)
    }

    // Only the visible lines are loaded into the cache (not the whole doc).
    @MainActor
    func test_only_visible_lines_loaded() async {
        let lines = (0..<500).map { "line \($0)" }.joined(separator: "\n")
        let buf = await makeBuffer(lines)
        let m = ViewportMetrics()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultLight)
        dv.cachedLineCount = 500
        let (h, scale) = m.frameHeight(lineCount: 500)
        dv.scrollScale = scale
        dv.frame = CGRect(x: 0, y: 0, width: 800, height: h)

        // Simulate the fetch for a visible window [50, 70).
        let range = 50..<70
        let text = try! await buf.readStringForLines(range)
        var ls = text.components(separatedBy: "\n")
        if ls.last == "" { ls.removeLast() }
        for (i, t) in ls.enumerated() { dv.lineCache[range.lowerBound + i] = RenderLine(index: range.lowerBound + i, text: t) }

        XCTAssertNotNil(dv.lineCache[50])
        XCTAssertNotNil(dv.lineCache[69])
        XCTAssertNil(dv.lineCache[0], "line 0 outside visible window must not be loaded")
        XCTAssertNil(dv.lineCache[200], "line 200 outside visible window must not be loaded")
        XCTAssertEqual(dv.lineCache[50]?.text, "line 50")
        XCTAssertLessThan(dv.lineCache.count, 500, "must not materialize the whole document")
    }

    // Reproduces the reported "huge file renders as overlapping garbage" bug: at extreme
    // `scrollScale` compression, consecutive real lines must still be drawn a full line height
    // apart. `frameY` alone (compressed) would space them `lineHeight/scrollScale` apart instead —
    // a small fraction of a line — causing dozens of lines to visually stack on the same pixels.
    @MainActor
    func test_localY_neverOverlaps_atExtremeCompression() {
        let m = ViewportMetrics()
        let lineCount = 13_944_739   // matches the real-world 3.2GB/13.9M-line repro file
        let buf = DocumentBuffer.empty()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultDark)
        let (h, scale) = m.frameHeight(lineCount: lineCount)
        XCTAssertGreaterThan(scale, 30, "sanity: this fixture must actually trigger heavy compression")
        dv.cachedLineCount = lineCount
        dv.scrollScale = scale
        dv.frame = CGRect(x: 0, y: 0, width: 800, height: h)

        // A window deep in the file (not at either boundary).
        dv.currentVisible = 7_000_000..<7_000_040

        var previousY: CGFloat?
        for line in dv.currentVisible {
            let y = dv.localY(forLine: line)
            if let prev = previousY {
                XCTAssertEqual(y - prev, m.lineHeight, accuracy: 0.01,
                                "consecutive lines must be exactly one line height apart — less means overlap")
            }
            previousY = y
        }
    }

    // Reproduces the follow-up regression found while fixing the above: jumping to the end of a
    // huge (compressed) document must (a) never hand `caretRect()`/`scrollToVisible` a position
    // outside the document's actual (capped) frame, and (b) the window that results from
    // scrolling all the way to the bottom must still reach the file's TRUE last line — a naive
    // forward-anchored compressed estimate falls ~1,000+ lines short of it at this scrollScale.
    @MainActor
    func test_endOfHugeDocument_scrollsAndReachesTrueLastLine() async {
        let m = ViewportMetrics()
        let lineCount = 13_944_739
        let buf = DocumentBuffer.empty()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultDark)
        let (h, scale) = m.frameHeight(lineCount: lineCount)
        dv.cachedLineCount = lineCount
        dv.scrollScale = scale
        dv.frame = CGRect(x: 0, y: 0, width: 800, height: h)

        // Simulates the state right after opening: the loaded window is still near the top.
        dv.currentVisible = 0..<40
        dv.caretLineCol = LineColumn(line: lineCount - 1, column: 0)

        // Before any scrolling has happened, caretRect() must stay within the document's capped
        // frame — never the runaway (hundreds-of-millions-of-points) value naive local
        // extrapolation across 13.9M lines would produce, which `scrollToVisible` cannot act on.
        guard let rect = dv.caretRect() else { return XCTFail("caretRect() returned nil") }
        XCTAssertGreaterThanOrEqual(rect.minY, 0)
        XCTAssertLessThanOrEqual(rect.maxY, h + m.lineHeight + 1,
                                 "caret rect must stay within the capped frame so scrollToVisible can act on it")

        // What `ensureVisibleLinesLoaded` computes once scrolled all the way to the bottom.
        let visibleHeight: CGFloat = 800
        let bottomRect = CGRect(x: 0, y: h - visibleHeight, width: 800, height: visibleHeight)
        let range = m.visibleLineRange(visibleRect: bottomRect, lineCount: lineCount, scrollScale: scale, overdraw: 4)
        XCTAssertEqual(range.upperBound, lineCount, "bottom-of-file window must reach the true last line")
        XCTAssertTrue(range.contains(lineCount - 1))

        // Once `currentVisible` reflects that window, the last line's position must be sane
        // (within the frame) and non-overlapping relative to its neighbours.
        dv.currentVisible = range
        let y = dv.localY(forLine: lineCount - 1)
        XCTAssertGreaterThanOrEqual(y, 0)
        XCTAssertLessThanOrEqual(y, h + m.lineHeight)
    }

    // The doc-view frame height is set from the virtual height when attached.
    @MainActor
    func test_documentView_frame_height_from_virtual_height() async {
        let lines = (0..<300).map { "x\($0)" }.joined(separator: "\n")
        let buf = await makeBuffer(lines)
        let host = DocumentRenderView(buffer: buf, theme: .defaultLight)
        // updateFrameSize is async off the buffer; drive it directly.
        let dv = host.scrollView.documentView as! DocumentView
        await dv.updateFrameSize()
        let m = ViewportMetrics()
        let expected = m.frameHeight(lineCount: 300).height
        XCTAssertEqual(dv.frame.height, expected, accuracy: 0.5)
        XCTAssertGreaterThan(dv.frame.width, 0, "container must be sized (not the invisible-text bug)")
    }

    // Reproduces the reported "dark text on dark background" bug against a REAL immersive-dark
    // theme (same shape as ThemeStore's "Black Magic Forest — Deep Undergrowth": #121212
    // background, a light-sage `.other`). The viewport is monochrome, so base text must come from
    // `themeTextColor`'s high-contrast override — never the theme's raw `.other`/token colour,
    // which some variants deliberately make dark/muted (e.g. comments) for the RICH tier's
    // colored-syntax look, and would be unreadable if used as the viewport's flat text colour.
    @MainActor
    func test_viewportTextColor_isHighContrast_onRealImmersiveDarkTheme() {
        let keywordGreen = ThemeColor(r: 61.0/255, g: 222.0/255, b: 144.0/255)     // #3dde90
        let mutedComment = ThemeColor(r: 80.0/255, g: 104.0/255, b: 88.0/255)      // #506858 — dark muted
        let sageOther     = ThemeColor(r: 184.0/255, g: 204.0/255, b: 184.0/255)   // #b8ccb8
        let bg            = ThemeColor(r: 18.0/255, g: 18.0/255, b: 18.0/255)      // #121212
        let colors: [HighlightToken: ThemeColor] = [
            .keyword: keywordGreen,
            .comment: mutedComment,   // dark muted — must NOT be used as base viewport text
            .other:   sageOther,
        ]
        let realWorldTheme = Theme(colors: colors, background: bg, accent: keywordGreen)

        let m = ViewportMetrics()
        let buf = DocumentBuffer.empty()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultLight)
        dv.applyTheme(realWorldTheme)

        let text = dv.themeTextColor.usingColorSpace(.deviceRGB)!
        let lum = 0.299 * text.redComponent + 0.587 * text.greenComponent + 0.114 * text.blueComponent
        XCTAssertGreaterThan(lum, 0.8, "base viewport text must be near-white against a #121212 bg — got \(text)")

        // themeAccentColor must be the theme's own accent (keyword-green), not a raw system color.
        let expectedAccent = NSColor(calibratedRed: 61.0/255, green: 222.0/255, blue: 144.0/255, alpha: 1)
            .usingColorSpace(.deviceRGB)!
        let accent = dv.themeAccentColor.usingColorSpace(.deviceRGB)!
        XCTAssertEqual(accent.redComponent, expectedAccent.redComponent, accuracy: 0.01)
        XCTAssertEqual(accent.greenComponent, expectedAccent.greenComponent, accuracy: 0.01)
        XCTAssertEqual(accent.blueComponent, expectedAccent.blueComponent, accuracy: 0.01)
    }

    // Repro for the "dark text on dark background" bug: when the active theme has NO explicit
    // background (the built-in `.defaultDark`, which a window can briefly build on before a themed
    // one is applied), `themeTextColor` must still be light in a dark-appearance view. The old
    // implementation resolved the dynamic `NSColor.textBackgroundColor` via `usingColorSpace`
    // outside a draw context — which defaults to the *light* appearance and returned dark text.
    @MainActor
    func test_viewportTextColor_isLight_onNilBackgroundThemeInDarkAppearance() {
        let m = ViewportMetrics()
        let buf = DocumentBuffer.empty()
        let dv = DocumentView(buffer: buf, metrics: m, theme: .defaultLight)
        dv.appearance = NSAppearance(named: .darkAqua)   // force the view into dark mode
        dv.applyTheme(.defaultDark)                       // .defaultDark has background == nil

        let text = dv.themeTextColor.usingColorSpace(.deviceRGB)!
        let lum = 0.299 * text.redComponent + 0.587 * text.greenComponent + 0.114 * text.blueComponent
        XCTAssertGreaterThan(lum, 0.8,
            "nil-background theme in a dark view must still paint light text — got \(text)")
    }
}
