import XCTest
import BufferKit
import EditKit
@testable import SearchKit

// MARK: - Helpers

func makeBuffer(_ s: String) async -> DocumentBuffer {
    let buf = DocumentBuffer.empty()
    try! await buf.insert(Array(s.utf8), at: 0)
    return buf
}

func collectAll(_ stream: AsyncStream<Match>) async -> [Match] {
    var out: [Match] = []
    for await m in stream { out.append(m) }
    return out
}

// MARK: - ChunkPlannerTests

final class ChunkPlannerTests: XCTestCase {
    func testWindowMath() {
        let p = ChunkPlanner(chunkSize: 10, overlap: 3)
        let ws = p.windows(totalBytes: 25, scope: nil)
        XCTAssertEqual(ws.count, 3)
        XCTAssertEqual(ws[0].start, 0); XCTAssertEqual(ws[0].ownedEnd, 10); XCTAssertEqual(ws[0].len, 13)
        XCTAssertEqual(ws[1].start, 10); XCTAssertEqual(ws[1].ownedEnd, 20); XCTAssertEqual(ws[1].len, 13)
        XCTAssertEqual(ws[2].start, 20); XCTAssertEqual(ws[2].ownedEnd, 25); XCTAssertEqual(ws[2].len, 5)
    }

    func testEveryOffsetCoveredExactlyOnce() {
        let p = ChunkPlanner(chunkSize: 10, overlap: 3)
        let ws = p.windows(totalBytes: 25, scope: nil)
        var covered = [Int: Int]()
        for w in ws {
            for o in w.start ..< w.ownedEnd { covered[o, default: 0] += 1 }
        }
        for o in 0 ..< 25 { XCTAssertEqual(covered[o], 1, "offset \(o) covered \(covered[o] ?? 0) times") }
    }

    func testScopeClamp() {
        let p = ChunkPlanner(chunkSize: 10, overlap: 3)
        let ws = p.windows(totalBytes: 100, scope: 5 ..< 25)
        XCTAssertEqual(ws[0].start, 5)
        XCTAssertTrue(ws.allSatisfy { $0.ownedEnd <= 25 })
    }
}

// MARK: - LiteralScannerTests

final class LiteralScannerTests: XCTestCase {
    func testAllOccurrences() {
        let raw = Array("aXaXa".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.caseSensitive = true
        let ms = LiteralScanner.scan(raw, window: w, needle: Array("a".utf8), options: opts)
        XCTAssertEqual(ms.map(\.range.lowerBound), [0, 2, 4])
    }

    func testOverlappingNeedle() {
        let raw = Array("aaaa".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.caseSensitive = true
        let ms = LiteralScanner.scan(raw, window: w, needle: Array("aa".utf8), options: opts)
        XCTAssertEqual(ms.map(\.range.lowerBound), [0, 1, 2])
    }

    func testCaseInsensitive() {
        let raw = Array("FooFOO".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.caseSensitive = false
        let ms = LiteralScanner.scan(raw, window: w, needle: Array("foo".utf8), options: opts)
        XCTAssertEqual(ms.map(\.range.lowerBound), [0, 3])
    }

    func testWholeWord() {
        let raw = Array("cat category".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.caseSensitive = true; opts.wholeWord = true
        let ms = LiteralScanner.scan(raw, window: w, needle: Array("cat".utf8), options: opts)
        XCTAssertEqual(ms.count, 1)
        XCTAssertEqual(ms[0].range.lowerBound, 0)
    }

    func testCrossWindowEmittedOnce() async throws {
        // "helloworld" split so "lowo" straddles boundary at offset 5
        // Window 0: bytes 0..<8 owned, len 12 (overlap=4 but capped at total)
        // Window 1: bytes 5..<10 with start=5
        let text = "helloworld"
        let raw = Array(text.utf8)
        let needle = Array("lowo".utf8)
        let planner = ChunkPlanner(chunkSize: 5, overlap: 4)
        let ws = planner.windows(totalBytes: raw.count, scope: nil)
        var opts = SearchOptions(); opts.caseSensitive = true
        var allMatches: [Match] = []
        for w in ws {
            let chunk = Array(raw[w.start ..< w.start + w.len])
            let found = LiteralScanner.scan(chunk, window: w, needle: needle, options: opts)
            allMatches += found.filter { $0.range.lowerBound < w.ownedEnd }
        }
        XCTAssertEqual(allMatches.count, 1)
        XCTAssertEqual(allMatches[0].range, 3 ..< 7)
    }

    func testNoMatch() {
        let raw = Array("hello".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        let opts = SearchOptions()
        let ms = LiteralScanner.scan(raw, window: w, needle: Array("xyz".utf8), options: opts)
        XCTAssertTrue(ms.isEmpty)
    }

    func testEmptyPattern() {
        let raw = Array("hello".utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        let opts = SearchOptions()
        let ms = LiteralScanner.scan(raw, window: w, needle: [], options: opts)
        XCTAssertTrue(ms.isEmpty)
    }
}

// MARK: - RegexScannerTests

final class RegexScannerTests: XCTestCase {
    func testDigitPattern() {
        let str = "a12b345"
        let raw = Array(str.utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.isRegex = true
        let q = SearchQuery(#"\d+"#, options: opts)
        let ms = RegexScanner.scan(raw, window: w, query: q)
        XCTAssertEqual(ms.count, 2)
        XCTAssertEqual(ms[0].range, 1 ..< 3)
        XCTAssertEqual(ms[1].range, 4 ..< 7)
    }

    func testCaptureGroups() {
        let str = "a1"
        let raw = Array(str.utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.isRegex = true
        let q = SearchQuery(#"(\w)(\d)"#, options: opts)
        let ms = RegexScanner.scan(raw, window: w, query: q)
        XCTAssertEqual(ms.count, 1)
        XCTAssertEqual(ms[0].groups.count, 3) // group0=whole, group1, group2
        XCTAssertEqual(ms[0].groups[1], 0 ..< 1)
        XCTAssertEqual(ms[0].groups[2], 1 ..< 2)
    }

    func testMultibyteUTF8Offsets() {
        // "héllo" — é is 2 bytes (0xC3 0xA9); "ll" starts at byte 3
        let str = "héllo"
        let raw = Array(str.utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.isRegex = true
        let q = SearchQuery("l+", options: opts)
        let ms = RegexScanner.scan(raw, window: w, query: q)
        XCTAssertEqual(ms.count, 1)
        // h=1, é=2, l=1, l=1, o=1 → "ll" at bytes 3..<5
        XCTAssertEqual(ms[0].range, 3 ..< 5)
    }

    func testZeroWidthGuard() {
        // Pattern a* on "aaa" should terminate
        let str = "aaa"
        let raw = Array(str.utf8)
        let w = Window(index: 0, start: 0, len: raw.count, ownedEnd: raw.count)
        var opts = SearchOptions(); opts.isRegex = true
        let q = SearchQuery("a*", options: opts)
        let ms = RegexScanner.scan(raw, window: w, query: q)
        XCTAssertFalse(ms.isEmpty) // NSRegularExpression handles zero-width; just check it terminates
    }
}

// MARK: - WordBoundaryTests

final class WordBoundaryTests: XCTestCase {
    func testWordBoundary() {
        let raw = Array("cat category".utf8)
        XCTAssertTrue(WordBoundary.isWholeWord(raw, at: 0, len: 3))   // "cat" at 0
        XCTAssertFalse(WordBoundary.isWholeWord(raw, at: 4, len: 3))  // "cat" inside "category"
    }

    func testUnderscoreIsWordChar() {
        let raw = Array("_cat_".utf8)
        XCTAssertFalse(WordBoundary.isWholeWord(raw, at: 1, len: 3))
    }
}

// MARK: - MatchCursorTests

final class MatchCursorTests: XCTestCase {
    func testNextWrapPosition() async {
        let c = MatchCursor()
        await c.append(Match(range: 5..<6))
        await c.append(Match(range: 20..<21))
        await c.append(Match(range: 40..<41))

        var m = await c.next(wrap: true)
        XCTAssertEqual(m?.range.lowerBound, 5)
        m = await c.next(wrap: true)
        XCTAssertEqual(m?.range.lowerBound, 20)
        m = await c.next(wrap: true)
        XCTAssertEqual(m?.range.lowerBound, 40)
        m = await c.next(wrap: true)  // wrap
        XCTAssertEqual(m?.range.lowerBound, 5)

        let pos = await c.position()
        XCTAssertEqual(pos.current, 1)
        XCTAssertEqual(pos.total, 3)
    }

    func testLiveTotal() async {
        let c = MatchCursor()
        await c.append(Match(range: 0..<1))
        await c.append(Match(range: 1..<2))
        await c.append(Match(range: 2..<3))
        _ = await c.next(wrap: false)
        var pos = await c.position()
        XCTAssertEqual(pos.total, 3)
        await c.append(Match(range: 3..<4))
        pos = await c.position()
        XCTAssertEqual(pos.total, 4)
        XCTAssertEqual(pos.current, 1) // currentIndex unchanged
    }

    func testPrevious() async {
        let c = MatchCursor()
        await c.append(Match(range: 0..<1))
        await c.append(Match(range: 5..<6))
        _ = await c.next(wrap: false)
        _ = await c.next(wrap: false)
        let m = await c.previous(wrap: false)
        XCTAssertEqual(m?.range.lowerBound, 0)
    }
}

// MARK: - ReplacerTests

final class ReplacerTests: XCTestCase {
    func testGroupRef() {
        let result = Replacer.expand(template: "[$1]", isRegex: true, groupBytes: [Array("whole".utf8), Array("x".utf8)])
        XCTAssertEqual(String(decoding: result, as: UTF8.self), "[x]")
    }

    func testBackslashAlias() {
        let result = Replacer.expand(template: #"\1"#, isRegex: true, groupBytes: [Array("w".utf8), Array("y".utf8)])
        XCTAssertEqual(String(decoding: result, as: UTF8.self), "y")
    }

    func testDollarEscape() {
        let result = Replacer.expand(template: "$$", isRegex: true, groupBytes: [])
        XCTAssertEqual(String(decoding: result, as: UTF8.self), "$")
    }

    func testNewlineEscape() {
        let result = Replacer.expand(template: #"\n"#, isRegex: true, groupBytes: [])
        XCTAssertEqual(result, [0x0A])
    }

    func testOutOfRangeGroup() {
        let result = Replacer.expand(template: "$5", isRegex: true, groupBytes: [Array("x".utf8)])
        XCTAssertEqual(String(decoding: result, as: UTF8.self), "")
    }

    func testLiteralVerbatim() {
        let result = Replacer.expand(template: "a$1b", isRegex: false, groupBytes: [Array("x".utf8)])
        XCTAssertEqual(String(decoding: result, as: UTF8.self), "a$1b")
    }
}

// MARK: - SearchSessionTests

final class SearchSessionTests: XCTestCase {
    func testStreamingCount() async throws {
        let buf = await makeBuffer("ab_ab_ab")
        let ss = SearchSession(buffer: buf)
        let opts = SearchOptions()
        let q = SearchQuery("ab", options: opts)
        var counts: [Int] = []
        for await upd in await ss.find(q, caret: 0) {
            counts.append(upd.count)
        }
        XCTAssertEqual(counts.last, 3)
    }

    func testCasePreserved() {
        func morph(_ rep: String, like o: String) -> String {
            String(decoding: Replacer.casePreserved(Array(rep.utf8), like: Array(o.utf8)), as: UTF8.self)
        }
        XCTAssertEqual(morph("bar", like: "foo"), "bar")   // all-lower
        XCTAssertEqual(morph("bar", like: "Foo"), "Bar")   // Capitalized
        XCTAssertEqual(morph("bar", like: "FOO"), "BAR")   // ALL-UPPER
        XCTAssertEqual(morph("BaR", like: "foo"), "bar")   // normalise to lower
        XCTAssertEqual(morph("bar", like: "fOo"), "bar")   // mixed → unchanged
    }

    func testAllMatchRanges() async throws {
        let buf = await makeBuffer("ab_ab_ab")
        let ss = SearchSession(buffer: buf)
        let q = SearchQuery("ab", options: SearchOptions())
        for await _ in await ss.find(q, caret: 0) {}  // drain the scan
        let ranges = await ss.allMatchRanges()
        XCTAssertEqual(ranges, [0 ..< 2, 3 ..< 5, 6 ..< 8])
    }

    func testNavigation() async throws {
        let buf = await makeBuffer("ab_ab_ab")
        let ss = SearchSession(buffer: buf)
        var opts = SearchOptions(); opts.wrapAround = true
        let q = SearchQuery("ab", options: opts)
        for await _ in await ss.find(q, caret: 0) {}  // drain
        let s1 = await ss.next()
        XCTAssertEqual(s1?.range, 0 ..< 2)
        let s2 = await ss.next()
        XCTAssertEqual(s2?.range, 3 ..< 5)
        let s3 = await ss.next()
        XCTAssertEqual(s3?.range, 6 ..< 8)
        let s4 = await ss.next()  // wrap
        XCTAssertEqual(s4?.range, 0 ..< 2)
    }

    func testScopeToSelection() async throws {
        let buf = await makeBuffer("ab_ab_ab")
        let ss = SearchSession(buffer: buf)
        var opts = SearchOptions(); opts.scope = 3 ..< 8
        let q = SearchQuery("ab", options: opts)
        var finalCount = 0
        for await upd in await ss.find(q, caret: 3) { finalCount = upd.count }
        XCTAssertEqual(finalCount, 2)
    }

    func testWrapAround() async throws {
        let buf = await makeBuffer("x_x")
        let ss = SearchSession(buffer: buf)
        var opts = SearchOptions(); opts.wrapAround = true
        let q = SearchQuery("x", options: opts)
        for await _ in await ss.find(q, caret: 0) {}
        _ = await ss.next()
        _ = await ss.next()
        let wrapped = await ss.next()  // should wrap to first
        XCTAssertEqual(wrapped?.range.lowerBound, 0)
    }
}

// MARK: - ReplaceAllTests

final class ReplaceAllTests: XCTestCase {
    func testReplaceAllSingleUndoStep() async throws {
        let buf = await makeBuffer("x_x_x")
        let editSess = EditSession(buffer: buf)
        let ss = SearchSession(buffer: buf, session: editSess)

        let opts = SearchOptions()
        let q = SearchQuery("x", options: opts)
        let preview = await ss.previewReplaceAllWithBuffer(q, template: "yy", buffer: buf)
        XCTAssertEqual(preview.count, 3)

        try await ss.applyReplaceAll(preview, session: editSess)

        let content = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: content, as: UTF8.self), "yy_yy_yy")

        // Single undo restores original
        try await editSess.undoLast()
        let restored = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: restored, as: UTF8.self), "x_x_x")
    }

    func testReplaceAllPreviewCountBeforeApply() async throws {
        let buf = await makeBuffer("a b a b a")
        let ss = SearchSession(buffer: buf)
        let opts = SearchOptions()
        let q = SearchQuery("a", options: opts)
        let preview = await ss.previewReplaceAllWithBuffer(q, template: "Z", buffer: buf)
        XCTAssertEqual(preview.count, 3)
        // Buffer unchanged
        let content = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: content, as: UTF8.self), "a b a b a")
    }

    func testRegexGroupReplacement() async throws {
        let buf = await makeBuffer("a@ b@")
        let editSess = EditSession(buffer: buf)
        let ss = SearchSession(buffer: buf, session: editSess)
        var opts = SearchOptions(); opts.isRegex = true
        let q = SearchQuery(#"(\w+)@"#, options: opts)
        let preview = await ss.previewReplaceAllWithBuffer(q, template: "$1#", buffer: buf)
        XCTAssertEqual(preview.count, 2)
        try await ss.applyReplaceAll(preview, session: editSess)
        let content = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: content, as: UTF8.self), "a# b#")
    }

    func testReplaceOne() async throws {
        let buf = await makeBuffer("x_x_x")
        let editSess = EditSession(buffer: buf)
        let ss = SearchSession(buffer: buf, session: editSess)
        let opts = SearchOptions()
        let q = SearchQuery("x", options: opts)
        for await _ in await ss.find(q, caret: 0) {}
        _ = await ss.next()  // select first
        let m = await ss.currentMatch()
        XCTAssertNotNil(m)
        try await ss.replaceOne(match: m!, template: "yy", isRegex: false, session: editSess)
        let content = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: content, as: UTF8.self), "yy_x_x")
        // Single undo restores
        try await editSess.undoLast()
        let restored = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: restored, as: UTF8.self), "x_x_x")
    }
}

// MARK: - InvalidationTests

final class InvalidationTests: XCTestCase {
    func testSearchWorksAfterCancellation() async throws {
        let buf = await makeBuffer("hello world hello")
        let ss = SearchSession(buffer: buf)
        let opts = SearchOptions()
        let q = SearchQuery("hello", options: opts)
        // Start and immediately cancel by starting a new search
        _ = await ss.find(q, caret: 0)
        var finalCount = 0
        for await upd in await ss.find(q, caret: 0) { finalCount = upd.count }
        XCTAssertEqual(finalCount, 2)
    }
}

// MARK: - SearchPerfTests

final class SearchPerfTests: XCTestCase {
    func testP7_findAll_1GB() async throws {
        let corpusURL = URL(fileURLWithPath: "/Users/tanguysalmon/CompilePlayGround/wt-search/Editor/Bench/corpus/huge.log")
        guard FileManager.default.fileExists(atPath: corpusURL.path) else {
            throw XCTSkip("huge.log corpus not present")
        }
        let buf = try DocumentBuffer(url: corpusURL)
        buf.startIndexing()
        let ss = SearchSession(buffer: buf)
        let opts = SearchOptions()
        let q = SearchQuery("the", options: opts)
        let start = DispatchTime.now()
        var firstMatchTime: DispatchTime? = nil
        var count = 0
        for await _ in await ss.find(q, caret: 0) {
            if firstMatchTime == nil { firstMatchTime = DispatchTime.now() }
            count += 1
        }
        let done = DispatchTime.now()
        let firstMs = firstMatchTime.map { Double($0.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000 }
        let totalMs = Double(done.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        XCTAssertGreaterThan(count, 0, "No matches found")
        if let fms = firstMs { XCTAssertLessThan(fms, 200, "First match took \(fms)ms > 200ms") }
        XCTAssertLessThan(totalMs, 2000, "Full scan took \(totalMs)ms > 2000ms")
    }

    func testP8_replaceAll_10k() async throws {
        // Build a buffer with 10k occurrences of "x"
        let content = Array(repeating: "x_", count: 10000).joined()
        let buf = await makeBuffer(content)
        let editSess = EditSession(buffer: buf)
        let ss = SearchSession(buffer: buf, session: editSess)
        let opts = SearchOptions()
        let q = SearchQuery("x", options: opts)
        let start = DispatchTime.now()
        let preview = await ss.previewReplaceAllWithBuffer(q, template: "yy", buffer: buf)
        XCTAssertEqual(preview.count, 10000)
        try await ss.applyReplaceAll(preview, session: editSess)
        let done = DispatchTime.now()
        let ms = Double(done.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        XCTAssertLessThan(ms, 500, "Replace-all 10k took \(ms)ms > 500ms")
        // Single undo
        try await editSess.undoLast()
        let restored = try await buf.read(byteRange: 0 ..< (await buf.byteLength))
        XCTAssertEqual(String(decoding: restored, as: UTF8.self), content)
    }
}
