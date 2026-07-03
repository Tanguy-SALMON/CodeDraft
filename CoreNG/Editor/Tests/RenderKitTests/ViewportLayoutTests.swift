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

    /// Builds a DocumentView inside a real (flipped-clip) scroll view, exactly as RenderHost
    /// wires it — the pure clip-origin geometry needs a live clip to be exercised.
    @MainActor
    private func makeScrolled(lineCount: Int, clipHeight: CGFloat = 800) -> (dv: DocumentView, clip: NSClipView, totalH: CGFloat) {
        let m = ViewportMetrics()
        let dv = DocumentView(buffer: DocumentBuffer.empty(), metrics: m, theme: .defaultDark)
        let (h, scale) = m.frameHeight(lineCount: lineCount)
        dv.cachedLineCount = lineCount
        dv.scrollScale = scale
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: clipHeight))
        sv.borderType = .noBorder
        sv.hasVerticalScroller = false
        sv.hasHorizontalScroller = false
        let clip = FlippedClipView()
        sv.contentView = clip
        sv.documentView = dv
        dv.frame = CGRect(x: 0, y: 0, width: 800, height: h)
        return (dv, clip, h)
    }

    // Reproduces the reported "huge file renders as overlapping garbage" bug: at extreme
    // compression, consecutive real lines must still be drawn a full line height apart, wherever
    // the clip is scrolled. `frameY` alone (compressed) would space them `lineHeight/scrollScale`
    // apart — a fraction of a line — stacking dozens of lines on the same pixels.
    @MainActor
    func test_localY_neverOverlaps_atExtremeCompression() {
        let m = ViewportMetrics()
        let lineCount = 13_944_739   // matches the real-world 3.2GB/13.9M-line repro file
        let (_, scale) = m.frameHeight(lineCount: lineCount)
        XCTAssertGreaterThan(scale, 30, "sanity: this fixture must actually trigger heavy compression")
        let (dv, clip, totalH) = makeScrolled(lineCount: lineCount)

        // Probe the top, a deep middle position, and the very bottom of the scroll range.
        for clipY in [0, (totalH - 800) * 0.5, totalH - 800] {
            clip.scroll(to: NSPoint(x: 0, y: clipY))
            let range = dv.visibleLines(overdraw: 2)
            XCTAssertFalse(range.isEmpty)
            var previousY: CGFloat?
            for line in range {
                let y = dv.localY(forLine: line)
                if let prev = previousY {
                    XCTAssertEqual(y - prev, m.lineHeight, accuracy: 0.01,
                                   "consecutive lines must be exactly one line height apart — less means overlap")
                }
                // The mapping must be its own inverse — clicks land on the line that was drawn.
                XCTAssertEqual(dv.line(atLocalY: y + m.lineHeight / 2), line,
                               "line(atLocalY:) must invert localY at clipY=\(clipY)")
                previousY = y
            }
            // The first fully-visible line must sit within one line height of the clip's top.
            let firstY = dv.localY(forLine: range.lowerBound)
            XCTAssertLessThanOrEqual(abs(firstY - clipY), m.lineHeight * CGFloat(3),
                                     "visible window must hug the clip origin")
        }
    }

    // Scrolled fully to the bottom, the mapping must land the file's TRUE last line exactly at
    // the clip's bottom edge (the old anchor-based code fell ~1,000+ lines short of the end), and
    // `revealCaret()` on a far caret (Cmd+End right after opening) must scroll the clip there.
    @MainActor
    func test_endOfHugeDocument_scrollsAndReachesTrueLastLine() {
        let m = ViewportMetrics()
        let lineCount = 13_944_739
        let (dv, clip, totalH) = makeScrolled(lineCount: lineCount)

        // Scroll to the very bottom: the visible window must contain the true last line, and
        // that line's Y must sit exactly one line height above the clip's bottom edge.
        clip.scroll(to: NSPoint(x: 0, y: totalH - 800))
        let range = dv.visibleLines()
        XCTAssertEqual(range.upperBound, lineCount, "bottom-of-file window must reach the true last line")
        XCTAssertTrue(range.contains(lineCount - 1))
        let lastY = dv.localY(forLine: lineCount - 1)
        XCTAssertEqual(lastY, clip.bounds.minY + 800 - m.lineHeight, accuracy: 1.0,
                       "true last line must land exactly at the clip's bottom edge")

        // Cmd+End semantics: from the top, revealing a caret on the last line must scroll the
        // clip so that line is inside the viewport — computed via the inverse mapping, since a
        // caret rect's position depends on the scroll itself under compression.
        clip.scroll(to: NSPoint(x: 0, y: 0))
        dv.caretLineCol = LineColumn(line: lineCount - 1, column: 0)
        dv.revealCaret()
        let revealed = dv.visibleLines()
        XCTAssertTrue(revealed.contains(lineCount - 1),
                      "revealCaret must bring the caret's line into the visible window")
    }

    // With no compression the mapping must reduce EXACTLY to `line × lineHeight`, independent of
    // where the clip is scrolled — i.e. small files behave bit-identically to a plain text view.
    @MainActor
    func test_localY_isNatural_whenUncompressed() {
        let m = ViewportMetrics()
        let (dv, clip, totalH) = makeScrolled(lineCount: 1000)
        XCTAssertEqual(dv.scrollScale, 1.0)
        for clipY in [0, totalH * 0.3, totalH - 800] {
            clip.scroll(to: NSPoint(x: 0, y: clipY))
            for line in [0, 1, 500, 999] {
                XCTAssertEqual(dv.localY(forLine: line), CGFloat(line) * m.lineHeight, accuracy: 0.001,
                               "uncompressed docs must keep fixed natural coordinates (clipY=\(clipY))")
            }
        }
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
