import XCTest
@testable import Features

final class ExtractionTests: XCTestCase {

    // MARK: - OfficeExtensions set (via ExtractionInterceptor internal — tested indirectly)

    func testUnknownExtensionNotHandled() async {
        // .pages is not in the office set; isBinary on a temp txt is also false -> nil
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).pages")
        try? "hello".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        // BinaryProbe should not flag a plain-text .pages with text content
        XCTAssertFalse(BinaryProbe.isBinary(url), "plain text file misidentified as binary")
    }

    func testPlainTextNotBinary() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).txt")
        try? "Hello, world!\nThis is plain text.".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(BinaryProbe.isBinary(url))
    }

    func testPNGIsBinary() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).png")
        // PNG magic bytes header
        let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try? pngMagic.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(BinaryProbe.isBinary(url))
    }

    func testSwiftFileNotBinary() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).swift")
        try? "import Foundation\nlet x = 1".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(BinaryProbe.isBinary(url))
    }

    func testReadableFallbackContainsFilename() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("myimage-\(UUID().uuidString).png")
        let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try? pngMagic.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fallback = BinaryProbe.readableFallback(url: url)
        XCTAssertTrue(fallback.contains(url.lastPathComponent))
        XCTAssertTrue(fallback.contains("PNG") || fallback.contains("png") || fallback.contains("Binary"))
    }

    // MARK: - DocumentClass / OfficeDocumentClassifier

    func testClassifyOOXMLWord() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ngtest-\(UUID().uuidString)", isDirectory: true)
        let wordDir = tmp.appendingPathComponent("word")
        try? FileManager.default.createDirectory(at: wordDir, withIntermediateDirectories: true)
        try? Data().write(to: wordDir.appendingPathComponent("document.xml"))
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cls = OfficeDocumentClassifier.classify(extractedFolder: tmp, extHint: "docx")
        XCTAssertEqual(cls, .word)
    }

    func testClassifyOOXMLSpreadsheet() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ngtest-\(UUID().uuidString)", isDirectory: true)
        let xlDir = tmp.appendingPathComponent("xl")
        try? FileManager.default.createDirectory(at: xlDir, withIntermediateDirectories: true)
        try? Data().write(to: xlDir.appendingPathComponent("workbook.xml"))
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cls = OfficeDocumentClassifier.classify(extractedFolder: tmp, extHint: "xlsx")
        XCTAssertEqual(cls, .spreadsheet)
    }

    func testClassifyUnknownIsGenericZip() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ngtest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cls = OfficeDocumentClassifier.classify(extractedFolder: tmp, extHint: "zip")
        XCTAssertEqual(cls, .genericZip)
    }

    // MARK: - CSV builder

    func testBuildCSVSimple() {
        let rows = [["a", "b", "c"], ["1", "2", "3"]]
        let csv = OfficeExtractor.buildCSV(from: rows)
        XCTAssertEqual(csv, "a,b,c\r\n1,2,3")
    }

    func testBuildCSVQuotesFieldsWithComma() {
        let rows = [["hello, world", "ok"]]
        let csv = OfficeExtractor.buildCSV(from: rows)
        XCTAssertEqual(csv, "\"hello, world\",ok")
    }

    func testBuildCSVEscapesDoubleQuote() {
        let rows = [["say \"hi\""]]
        let csv = OfficeExtractor.buildCSV(from: rows)
        XCTAssertEqual(csv, "\"say \"\"hi\"\"\"")
    }

    // MARK: - WordOOXMLDelegate

    func testWordOOXMLDelegateParsesBody() {
        let xml = """
        <?xml version="1.0"?>
        <root><body><p><r>Hello</r></p><p><r>World</r></p></body></root>
        """
        guard let data = xml.data(using: .utf8) else { return XCTFail() }
        let delegate = WordOOXMLDelegate()
        OfficeExtractor.runXML(data, delegate)
        XCTAssertTrue(delegate.paragraphs.contains("Hello"))
        XCTAssertTrue(delegate.paragraphs.contains("World"))
    }

    func testSharedStringsDelegateParsesStrings() {
        let xml = """
        <?xml version="1.0"?>
        <sst><si><t>Alpha</t></si><si><t>Beta</t></si></sst>
        """
        guard let data = xml.data(using: .utf8) else { return XCTFail() }
        let delegate = SharedStringsDelegate()
        OfficeExtractor.runXML(data, delegate)
        XCTAssertEqual(delegate.strings, ["Alpha", "Beta"])
    }

    func testRelationshipsDelegateParsesIds() {
        let xml = """
        <?xml version="1.0"?>
        <Relationships>
          <Relationship Id="rId1" Target="worksheets/sheet1.xml" Type="sheet"/>
          <Relationship Id="rId2" Target="worksheets/sheet2.xml" Type="sheet"/>
        </Relationships>
        """
        guard let data = xml.data(using: .utf8) else { return XCTFail() }
        let delegate = RelationshipsDelegate()
        OfficeExtractor.runXML(data, delegate)
        XCTAssertEqual(delegate.relationships["rId1"], "worksheets/sheet1.xml")
        XCTAssertEqual(delegate.relationships["rId2"], "worksheets/sheet2.xml")
    }
}
