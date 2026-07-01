import XCTest
import BufferKit
@testable import HighlightKit

final class LexerTests: XCTestCase {
    private func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

    private func tokens(_ spans: [HighlightSpan]) -> Set<HighlightToken> {
        Set(spans.map { $0.token })
    }

    private func text(_ src: String, _ span: HighlightSpan) -> String {
        let b = Array(src.utf8)
        return String(decoding: b[span.range], as: UTF8.self)
    }

    func testSwiftKeywordNumberComment() {
        let src = "let x = 42 // hi"
        let spans = SwiftLexer().tokenize(bytes(src))
        let kinds = tokens(spans)
        XCTAssertTrue(kinds.contains(.keyword))
        XCTAssertTrue(kinds.contains(.number))
        XCTAssertTrue(kinds.contains(.comment))
        let kw = spans.first { $0.token == .keyword }
        XCTAssertNotNil(kw)
        XCTAssertEqual(text(src, kw!), "let")
    }

    func testSwiftString() {
        let src = #"let s = "hello world""#
        let spans = SwiftLexer().tokenize(bytes(src))
        XCTAssertTrue(tokens(spans).contains(.string))
        let str = spans.first { $0.token == .string }
        XCTAssertNotNil(str)
        XCTAssertTrue(text(src, str!).contains("hello"))
    }

    func testSwiftBlockComment() {
        let spans = SwiftLexer().tokenize(bytes("a /* multi\nline */ b"))
        XCTAssertTrue(tokens(spans).contains(.comment))
    }

    func testJsonStringNumberPunctuation() {
        let spans = JsonLexer().tokenize(bytes(#"{"a": 12, "b": "x"}"#))
        let kinds = tokens(spans)
        XCTAssertTrue(kinds.contains(.string))
        XCTAssertTrue(kinds.contains(.number))
        XCTAssertTrue(kinds.contains(.punctuation))
    }

    func testCKeywordComment() {
        let spans = CLexer().tokenize(bytes("int x = 0; /* c */"))
        let kinds = tokens(spans)
        XCTAssertTrue(kinds.contains(.keyword))
        XCTAssertTrue(kinds.contains(.comment))
        XCTAssertTrue(kinds.contains(.number))
    }

    func testSpansAreWithinBounds() {
        let src = #"func f() { let n = 3.14 ; return "ok" } // tail"#
        let b = bytes(src)
        for span in SwiftLexer().tokenize(b) {
            XCTAssertGreaterThanOrEqual(span.range.lowerBound, 0)
            XCTAssertLessThanOrEqual(span.range.upperBound, b.count)
            XCTAssertLessThan(span.range.lowerBound, span.range.upperBound)
        }
    }

    func testResolveSpansRemovesOverlap() {
        let raw = [
            HighlightSpan(range: 0..<5, token: .keyword),
            HighlightSpan(range: 3..<8, token: .string),
            HighlightSpan(range: 8..<10, token: .number),
        ]
        let resolved = resolveSpans(raw)
        for i in 1..<resolved.count {
            XCTAssertLessThanOrEqual(resolved[i - 1].range.upperBound, resolved[i].range.lowerBound)
        }
    }

    func testEmptyInput() {
        XCTAssertTrue(SwiftLexer().tokenize([]).isEmpty)
        XCTAssertTrue(JsonLexer().tokenize([]).isEmpty)
        XCTAssertTrue(CLexer().tokenize([]).isEmpty)
    }

    func testIncrementalRangeStaysInRange() {
        let src = "let a = 1\nlet b = 2\nlet c = 3\n"
        let b = bytes(src)
        let spans = SwiftLexer().tokenizeRange(b, range: 10..<20)
        XCTAssertFalse(spans.isEmpty)
        for s in spans { XCTAssertLessThanOrEqual(s.range.upperBound, b.count) }
    }
}

final class CaptureSeamTests: XCTestCase {
    func testCaptureNameMapping() {
        XCTAssertEqual(token(forCaptureName: "keyword.control"), .keyword)
        XCTAssertEqual(token(forCaptureName: "string.quoted.double"), .string)
        XCTAssertEqual(token(forCaptureName: "comment.line"), .comment)
        XCTAssertEqual(token(forCaptureName: "constant.numeric"), .number)
        XCTAssertEqual(token(forCaptureName: "entity.name.function"), .function)
        XCTAssertEqual(token(forCaptureName: "totally.unknown.capture"), .other)
    }
}

final class ThemeTests: XCTestCase {
    func testColorLookupAndFallback() {
        let theme = Theme.defaultLight
        XCTAssertEqual(theme.color(for: .keyword), theme.colors[.keyword])
        let minimal = Theme(colors: [.other: ThemeColor(r: 1, g: 1, b: 1)])
        XCTAssertEqual(minimal.color(for: .keyword), ThemeColor(r: 1, g: 1, b: 1))
    }

    func testColorEquality() {
        XCTAssertEqual(ThemeColor(r: 0.5, g: 0.25, b: 0.1), ThemeColor(r: 0.5, g: 0.25, b: 0.1))
        XCTAssertNotEqual(ThemeColor(r: 0.5, g: 0.25, b: 0.1), ThemeColor(r: 0.5, g: 0.25, b: 0.2))
    }
}

final class LanguageTests: XCTestCase {
    func testForExtension() {
        XCTAssertEqual(Language.forExtension("swift")?.id, .swift)
        XCTAssertEqual(Language.forExtension("JSON")?.id, .json)
        XCTAssertEqual(Language.forExtension("cpp")?.id, .cpp)
        XCTAssertNil(Language.forExtension("nonesuch"))
    }

    func testForFileName() {
        XCTAssertEqual(Language.forFileName("Model.swift")?.id, .swift)
        XCTAssertEqual(Language.forFileName("data.json")?.id, .json)
        XCTAssertNil(Language.forFileName("README"))
    }

    func testMakeHighlighterMapping() {
        XCTAssertTrue(makeHighlighter(for: Language.all.first { $0.id == .swift }!) is SwiftLexer)
        XCTAssertTrue(makeHighlighter(for: Language.all.first { $0.id == .json }!) is JsonLexer)
        XCTAssertTrue(makeHighlighter(for: Language.all.first { $0.id == .c }!) is CLexer)
        XCTAssertTrue(makeHighlighter(for: Language.all.first { $0.id == .generic }!) is GenericLexer)
    }
}

@MainActor
private final class CollectingSink: HighlightSink {
    var spans: [HighlightSpan] = []
    func apply(spans: [HighlightSpan], theme: Theme) { self.spans = spans }
}

final class HighlightEngineIntegrationTests: XCTestCase {
    func testControllerEmitsSpansForSwiftFile() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Sample.swift")
        try Data("func greet() { let n = 42 }\n".utf8).write(to: url)

        let buffer = try DocumentBuffer(url: url)
        let lang = Language.all.first { $0.id == .swift }!
        let controller = try await HighlightController(language: lang, buffer: buffer, theme: .defaultLight)
        let sink = await CollectingSink()
        await controller.start(sink: sink, visible: 0..<27)

        try await Task.sleep(nanoseconds: 300_000_000)

        let got = await MainActor.run { sink.spans }
        XCTAssertFalse(got.isEmpty, "expected highlight spans for a swift file")
        XCTAssertTrue(got.contains { $0.token == .keyword }, "expected a keyword span")
    }

    /// `.visibleOnly` (5–50 MB tier) must never trigger a full-document tokenize — that pass can
    /// take the better part of a minute on a large file, flooding color in long after the user has
    /// moved on. It must still light up newly-scrolled-to regions on demand (lazy gap-lexing),
    /// not just the initial viewport.
    func testVisibleOnlyModeSkipsFullScanButLexesOnScroll() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Big.swift")

        let filler = String(repeating: "let a = 1\n", count: 2000)
        let marker = "class FarAway {}\n"
        let content = filler + marker
        try Data(content.utf8).write(to: url)

        let buffer = try DocumentBuffer(url: url)
        let lang = Language.all.first { $0.id == .swift }!
        let controller = try await HighlightController(language: lang, buffer: buffer, theme: .defaultLight)
        controller.setMode(.visibleOnly)   // force the tier under test regardless of this file's size

        let sink = await CollectingSink()
        await controller.start(sink: sink, visible: 0..<50)
        try await Task.sleep(nanoseconds: 200_000_000)

        let markerOffset = content.utf8.count - marker.utf8.count
        let afterStart = await MainActor.run { sink.spans }
        XCTAssertFalse(afterStart.isEmpty, "expected spans for the initial visible range")
        XCTAssertFalse(
            afterStart.contains { $0.range.overlaps(markerOffset ..< content.utf8.count) },
            "visibleOnly must not full-scan: the far 'class' marker should not be lexed yet")

        // Scroll to the far region — visibleOnly must lex it on demand, not leave it dark forever.
        await controller.scrolled(visible: (markerOffset - 5) ..< content.utf8.count)
        try await Task.sleep(nanoseconds: 200_000_000)

        let afterScroll = await MainActor.run { sink.spans }
        XCTAssertTrue(
            afterScroll.contains { $0.token == .keyword && $0.range.overlaps(markerOffset ..< content.utf8.count) },
            "expected the far 'class' keyword to be lexed after scrolling there")
    }
}
