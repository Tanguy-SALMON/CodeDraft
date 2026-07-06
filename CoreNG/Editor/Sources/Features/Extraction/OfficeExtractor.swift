import Foundation

// MARK: - ExtractionProcessRunner

/// Minimal async process runner for the Extraction feature.
/// Foundation.Process only - no Homebrew paths, no SwiftPM dependencies.
enum ExtractionProcessRunner {

    struct Output { let exitCode: Int32; let stderr: String }

    static func run(executable: String, arguments: [String]) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do { try process.run() } catch {
                    continuation.resume(returning: Output(exitCode: -1, stderr: error.localizedDescription))
                    return
                }

                // Generous ceiling so a large archive (multi-GB DB dump) isn't killed mid-extract.
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 600, execute: timeout)

                // Drain stdout concurrently so a chatty tool can't fill the 64 KB pipe and
                // deadlock against `waitUntilExit()` (the child blocks on write, we block on wait).
                let outHandle = outPipe.fileHandleForReading
                let drain = DispatchQueue(label: "extraction.stdout.drain")
                drain.async { _ = outHandle.readDataToEndOfFile() }

                process.waitUntilExit()
                timeout.cancel()

                drain.sync {}   // ensure the stdout drain has finished
                let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(),
                                   encoding: .utf8) ?? ""
                continuation.resume(returning: Output(exitCode: process.terminationStatus, stderr: stderr))
            }
        }
    }
}


// MARK: - OfficeExtractor

/// Pure converter: URL of a known office/PDF type -> extracted text/CSV string.
/// No UI, no NSDocument, no HostKit coupling.
/// PDF: /usr/bin/textutil (always present on macOS). PDFKit deferred - no Package.swift edits allowed.
/// Returns nil for unrecognised extensions (caller falls through).
enum OfficeExtractor {

    static func extract(url: URL) async -> String? {
        switch url.pathExtension.lowercased() {
        case "pdf":
            return await extractPDF(url: url)
        case "docx", "docm", "dotx", "dotm", "odt", "ott":
            return await extractZipDocument(url: url, kind: .word)
        case "xlsx", "xlsm", "xltx", "xltm", "ods", "ots":
            return await extractZipDocument(url: url, kind: .spreadsheet)
        case "pptx", "pptm", "potx", "potm", "odp", "otp":
            return await extractZipDocument(url: url, kind: .presentation)
        case "doc", "xls", "ppt":
            return await extractLegacyOffice(url: url)
        case "pages", "numbers", "key":
            return await extractIWork(url: url)
        default:
            return nil
        }
    }

    // MARK: PDF

    static func extractPDF(url: URL) async -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-pdf-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/textutil",
            arguments: ["-convert", "txt", "-output", tmp.path, url.path])
        if r.exitCode == 0,
           let text = try? String(contentsOf: tmp, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        let errNote = r.stderr.isEmpty ? "" : "\nError: \(r.stderr)"
        return "PDF: \(url.lastPathComponent)\nCould not extract selectable text (textutil exit \(r.exitCode)).\(errNote)\nThe PDF may be image-only or encrypted."
    }

    // MARK: ZIP documents (OOXML / ODF)

    enum ZipDocumentKind { case word, spreadsheet, presentation }

    static func extractZipDocument(url: URL, kind: ZipDocumentKind) async -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-extract-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)) != nil else {
            return "[Extraction failed: could not create temp dir]"
        }
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", url.path, tmp.path])
        guard r.exitCode == 0 else {
            return "[Extraction failed: ditto exited \(r.exitCode). \(r.stderr)]"
        }
        let cls = OfficeDocumentClassifier.classify(
            extractedFolder: tmp, extHint: url.pathExtension.lowercased())
        switch cls {
        case .word:         return extractWordText(from: tmp)
        case .spreadsheet:  return extractSpreadsheetCSV(from: tmp)
        case .presentation: return extractPresentationText(from: tmp)
        case .genericZip, .none:
            switch kind {
            case .word:         return extractWordText(from: tmp)
            case .spreadsheet:  return extractSpreadsheetCSV(from: tmp)
            case .presentation: return extractPresentationText(from: tmp)
            }
        }
    }

    // MARK: Word

    static func extractWordText(from folder: URL) -> String {
        let ooxmlURL = folder.appendingPathComponent("word/document.xml")
        if FileManager.default.fileExists(atPath: ooxmlURL.path),
           let d = try? Data(contentsOf: ooxmlURL) {
            let dl = WordOOXMLDelegate(); runXML(d, dl)
            let t = dl.paragraphs.joined(separator: "\n")
            if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return t }
        }
        let odfURL = folder.appendingPathComponent("content.xml")
        if FileManager.default.fileExists(atPath: odfURL.path),
           let d = try? Data(contentsOf: odfURL) {
            let dl = WordODFDelegate(); runXML(d, dl)
            let t = dl.paragraphs.joined(separator: "\n")
            if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return t }
        }
        return "[No readable text in this word-processing document.]"
    }

    // MARK: Spreadsheet

    static func extractSpreadsheetCSV(from folder: URL) -> String {
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("xl/workbook.xml").path) {
            return extractXLSX(from: folder)
        }
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("content.xml").path) {
            return extractODS(from: folder)
        }
        return "[No spreadsheet data found.]"
    }

    private static func extractXLSX(from folder: URL) -> String {
        var ss: [String] = []
        if let d = try? Data(contentsOf: folder.appendingPathComponent("xl/sharedStrings.xml")) {
            let dl = SharedStringsDelegate(); runXML(d, dl); ss = dl.strings
        }
        var rMap: [String: String] = [:]
        if let d = try? Data(contentsOf: folder.appendingPathComponent("xl/_rels/workbook.xml.rels")) {
            let dl = RelationshipsDelegate(); runXML(d, dl); rMap = dl.relationships
        }
        guard let wbD = try? Data(contentsOf: folder.appendingPathComponent("xl/workbook.xml")) else {
            return "[Could not read xl/workbook.xml]"
        }
        let wbDl = WorkbookDelegate(); runXML(wbD, wbDl)
        guard !wbDl.sheets.isEmpty else { return "[Workbook has no sheets]" }
        var parts: [String] = []
        for sheet in wbDl.sheets {
            guard let rp = rMap[sheet.rId],
                  let sd = try? Data(contentsOf: folder.appendingPathComponent("xl/\(rp)"))
            else { continue }
            let ws = WorksheetDelegate(sharedStrings: ss); runXML(sd, ws)
            parts.append("# \(sheet.name)\n\(buildCSV(from: ws.rows))")
        }
        return parts.isEmpty ? "[No sheet data]" : parts.joined(separator: "\n\n")
    }

    private static func extractODS(from folder: URL) -> String {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("content.xml")) else {
            return "[Could not read content.xml]"
        }
        let dl = SpreadsheetODFDelegate(); runXML(d, dl)
        guard !dl.tables.isEmpty else { return "[No tables in ODS]" }
        return dl.tables.map { "# \($0.name)\n\(buildCSV(from: $0.rows))" }.joined(separator: "\n\n")
    }

    // MARK: Presentation

    static func extractPresentationText(from folder: URL) -> String {
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("ppt/presentation.xml").path) {
            return extractPPTX(from: folder)
        }
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("content.xml").path) {
            return extractODP(from: folder)
        }
        return "[No presentation text found.]"
    }

    private static func extractPPTX(from folder: URL) -> String {
        var rMap: [String: String] = [:]
        if let d = try? Data(contentsOf: folder.appendingPathComponent("ppt/_rels/presentation.xml.rels")) {
            let dl = RelationshipsDelegate(); runXML(d, dl)
            for (rId, t) in dl.relationships where t.hasPrefix("slides/slide") && t.hasSuffix(".xml") {
                rMap[rId] = t
            }
        }
        var ordered: [String] = []
        if let d = try? Data(contentsOf: folder.appendingPathComponent("ppt/presentation.xml")) {
            let dl = PresentationDelegate(); runXML(d, dl)
            for rId in dl.slideRIds { if let p = rMap[rId] { ordered.append(p) } }
        }
        if ordered.isEmpty {
            ordered = rMap.values.sorted {
                let n: (String) -> Int = {
                    Int($0.replacingOccurrences(of: "slides/slide", with: "")
                         .replacingOccurrences(of: ".xml", with: "")) ?? 0
                }
                return n($0) < n($1)
            }
        }
        var parts: [String] = []
        for (i, path) in ordered.enumerated() {
            guard let d = try? Data(contentsOf: folder.appendingPathComponent("ppt/\(path)")) else { continue }
            let dl = SlideOOXMLDelegate(); runXML(d, dl)
            let t = dl.textRuns.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append("--- Slide \(i + 1) ---\n\(t)")
        }
        return parts.isEmpty ? "[No slide text]" : parts.joined(separator: "\n\n")
    }

    private static func extractODP(from folder: URL) -> String {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("content.xml")) else {
            return "[Could not read content.xml]"
        }
        let dl = PresentationODFDelegate(); runXML(d, dl)
        guard !dl.slides.isEmpty else { return "[No slides in ODP]" }
        return dl.slides.enumerated().map { (i, texts) in
            "--- Slide \(i + 1) ---\n\(texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))"
        }.joined(separator: "\n\n")
    }

    // MARK: Legacy Office

    static func extractLegacyOffice(url: URL) async -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-legacy-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/textutil",
            arguments: ["-convert", "txt", "-output", tmp.path, url.path])
        if r.exitCode == 0,
           let text = try? String(contentsOf: tmp, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           looksLikeText(text) { return text }
        let fmt: String
        switch url.pathExtension.lowercased() {
        case "doc": fmt = "Word 97-2003 (.doc)"
        case "xls": fmt = "Excel 97-2003 (.xls)"
        case "ppt": fmt = "PowerPoint 97-2003 (.ppt)"
        default:    fmt = url.pathExtension.uppercased()
        }
        let errNote = r.stderr.isEmpty ? "" : "\nError: \(r.stderr)"
        return "Could not extract from \(url.lastPathComponent) (\(fmt)).\ntextutil exit: \(r.exitCode)\(errNote)\nSuggestion: export as .docx/.xlsx/.pptx."
    }

    /// `textutil` returns exit 0 and emits *valid-UTF-8 but binary-garbage* output when handed a
    /// legacy BIFF `.xls`/`.doc`/`.ppt` it can't actually parse — it just leaks the OLE2 container
    /// as "text" (format-code fragments interleaved with control bytes). Without this guard the app
    /// would dump ~250 KB of noise straight into the editor instead of the graceful "Could not
    /// extract" message. Real extracted text is almost entirely printable; the garbage is >50%
    /// control characters, so a small threshold on a leading sample separates them reliably.
    static func looksLikeText(_ s: String) -> Bool {
        var control = 0, total = 0
        for scalar in s.unicodeScalars {
            total += 1
            if scalar.value < 0x20, scalar != "\n", scalar != "\r", scalar != "\t" { control += 1 }
            if total >= 8192 { break }
        }
        guard total > 0 else { return false }
        return Double(control) / Double(total) < 0.10
    }

    // MARK: iWork

    private static func extractIWork(url: URL) async -> String? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-iwork-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)) != nil else {
            return "[Could not create temp dir for iWork extraction]"
        }
        let r = await ExtractionProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: ["-xk", url.path, tmp.path])
        guard r.exitCode == 0 else {
            return "[ditto failed on iWork package: \(r.stderr)]"
        }
        // Legacy iWork (pre-2013): index.xml
        let legacyXML = tmp.appendingPathComponent("index.xml")
        if FileManager.default.fileExists(atPath: legacyXML.path),
           let text = try? String(contentsOf: legacyXML, encoding: .utf8) {
            return text
        }
        // Modern iWork (.iwa Snappy protobuf): unsupported, return instructions
        let ext = url.pathExtension.lowercased()
        let appName: String
        switch ext {
        case "numbers": appName = "Numbers"
        case "key":     appName = "Keynote"
        default:        appName = "Pages"
        }
        let exportHint: String
        switch ext {
        case "numbers": exportHint = "CSV"
        case "key":     exportHint = "PDF"
        default:        exportHint = "Word or PDF"
        }
        return """
        iWork document: \(url.lastPathComponent)
        Format: Modern \(appName) (.iwa binary — Apple proprietary)

        Cannot extract text without Apple's SDK.

        To get readable text:
          1. Open in \(appName) on macOS.
          2. File → Export To → \(exportHint).
          3. Re-open the exported file in CodeDraft.
        """
    }

    // MARK: Helpers

    static func runXML(_ data: Data, _ delegate: XMLParserDelegate) {
        let p = XMLParser(data: data); p.delegate = delegate
        p.shouldProcessNamespaces = true; p.parse()
    }

    static func buildCSV(from rows: [[String]]) -> String {
        rows.map { row in
            row.map { f -> String in
                if f.contains(",") || f.contains("\"") || f.contains("\r") || f.contains("\n") {
                    return "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return f
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
    }
}


// MARK: - XML Delegates (ported from old app; NSDocument coupling removed)

final class WordOOXMLDelegate: NSObject, XMLParserDelegate {
    var paragraphs: [String] = []
    var hasMarkupElements: Bool = false
    private var text = ""; private var inBody = false; private var inRun = false
    // Heading/list tracking
    private var inPPr = false; private var currentHeadingLevel: Int? = nil; private var currentIsList = false

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "body" { inBody = true }
        else if e == "r" { inRun = true }
        else if e == "pPr", inBody { inPPr = true }
        else if e == "pStyle", inPPr {
            let val = (attributes["val"] ?? attributes["w:val"] ?? "").lowercased()
            if val.hasPrefix("heading") {
                // "heading1" → 1, "heading 1" → 1
                let numStr = val.replacingOccurrences(of: "heading", with: "").trimmingCharacters(in: .whitespaces)
                currentHeadingLevel = Int(numStr) ?? 2
                hasMarkupElements = true
            } else if val == "h1" { currentHeadingLevel = 1; hasMarkupElements = true }
            else if val == "h2" { currentHeadingLevel = 2; hasMarkupElements = true }
            else if val == "h3" { currentHeadingLevel = 3; hasMarkupElements = true }
            else if val == "h4" || val == "h5" || val == "h6" { currentHeadingLevel = 4; hasMarkupElements = true }
            else if val == "listparagraph" { currentIsList = true; hasMarkupElements = true }
        } else if e == "numPr", inPPr { currentIsList = true; hasMarkupElements = true }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inRun { text += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "r" { inRun = false }
        else if e == "pPr" { inPPr = false }
        else if e == "p", inBody {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let level = currentHeadingLevel {
                let prefix: String
                switch level {
                case 1:  prefix = "# "
                case 2:  prefix = "## "
                case 3:  prefix = "### "
                default: prefix = "#### "
                }
                paragraphs.append(prefix + trimmed)
            } else if currentIsList {
                paragraphs.append("- " + trimmed)
            } else {
                paragraphs.append(trimmed)
            }
            text = ""; currentHeadingLevel = nil; currentIsList = false
        }
    }
}

final class WordODFDelegate: NSObject, XMLParserDelegate {
    var paragraphs: [String] = []
    private var text = ""; private var inP = false

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "p" || e == "h" { text = ""; inP = true }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inP { text += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        guard e == "p" || e == "h" else { return }
        paragraphs.append(text.trimmingCharacters(in: .whitespacesAndNewlines)); inP = false; text = ""
    }
}

final class SharedStringsDelegate: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var cur = ""; private var inSI = false; private var inT = false

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "si" { inSI = true; cur = "" } else if e == "t" { inT = true }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inT { cur += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "t" { inT = false } else if e == "si" { strings.append(cur); inSI = false; cur = "" }
    }
}

final class WorkbookDelegate: NSObject, XMLParserDelegate {
    struct Sheet { let name: String; let rId: String }
    var sheets: [Sheet] = []

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        guard e == "sheet" else { return }
        let name = attributes["name"] ?? "Sheet\(sheets.count + 1)"
        var rId = attributes.first(where: {
            ($0.key == "r:id" || $0.key.hasSuffix(":id")) && $0.value.hasPrefix("rId")
        })?.value
        if rId == nil { rId = attributes.values.first(where: { $0.hasPrefix("rId") }) }
        if let rId, !rId.isEmpty { sheets.append(Sheet(name: name, rId: rId)) }
    }
}

final class RelationshipsDelegate: NSObject, XMLParserDelegate {
    var relationships: [String: String] = [:]

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        guard e == "Relationship",
              let id = attributes["Id"], let target = attributes["Target"],
              !id.isEmpty, !target.isEmpty else { return }
        relationships[id] = target
    }
}

final class WorksheetDelegate: NSObject, XMLParserDelegate {
    var rows: [[String]] = []
    private let ss: [String]
    private var row: [String] = []; private var val = ""; private var typ = ""
    private var inV = false; private var inRow = false

    init(sharedStrings: [String]) { ss = sharedStrings }

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch e {
        case "row": inRow = true; row = []
        case "c":   val = ""; typ = attributes["t"] ?? ""
        case "v":   inV = true; val = ""
        default: break
        }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inV { val += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "v": inV = false
        case "c":
            let resolved: String
            switch typ {
            case "s":
                if let idx = Int(val.trimmingCharacters(in: .whitespaces)),
                   idx >= 0, idx < ss.count { resolved = ss[idx] }
                else { resolved = val }
            case "b": resolved = val == "1" ? "TRUE" : "FALSE"
            default:  resolved = val
            }
            row.append(resolved)
        case "row": if inRow { rows.append(row); inRow = false }
        default: break
        }
    }
}

final class SpreadsheetODFDelegate: NSObject, XMLParserDelegate {
    struct Table { let name: String; var rows: [[String]] }
    var tables: [Table] = []
    private var row: [String] = []; private var inRow = false
    private var inCell = false; private var inP = false; private var ct = ""; private var cr = 1

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch e {
        case "table":
            let name = attributes["name"] ?? attributes["table:name"] ?? "Sheet\(tables.count + 1)"
            tables.append(Table(name: name, rows: []))
        case "table-row": inRow = true; row = []
        case "table-cell", "covered-table-cell":
            inCell = true; ct = ""
            cr = Int(attributes["number-columns-repeated"]
                ?? attributes["table:number-columns-repeated"] ?? "1") ?? 1
        case "p": if inCell { inP = true }
        default: break
        }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inP { ct += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "p": inP = false
        case "table-cell", "covered-table-cell":
            let v = ct.trimmingCharacters(in: .whitespacesAndNewlines)
            for _ in 0..<(v.isEmpty ? 1 : max(cr, 1)) { row.append(v) }
            inCell = false; ct = ""; cr = 1
        case "table-row":
            if inRow, !tables.isEmpty { tables[tables.count - 1].rows.append(row); inRow = false }
        default: break
        }
    }
}

final class PresentationDelegate: NSObject, XMLParserDelegate {
    var slideRIds: [String] = []
    private var inList = false

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "sldIdLst" { inList = true }
        else if e == "sldId", inList {
            var rId = attributes.first(where: {
                ($0.key == "r:id" || $0.key.hasSuffix(":id")) && $0.value.hasPrefix("rId")
            })?.value
            if rId == nil { rId = attributes.values.first(where: { $0.hasPrefix("rId") }) }
            if let rId, !rId.isEmpty { slideRIds.append(rId) }
        }
    }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "sldIdLst" { inList = false }
    }
}

final class SlideOOXMLDelegate: NSObject, XMLParserDelegate {
    var textRuns: [String] = []
    private var cur = ""; private var inT = false

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "t" { inT = true; cur = "" }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inT { cur += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "t" { if !cur.isEmpty { textRuns.append(cur) }; inT = false }
    }
}

final class PresentationODFDelegate: NSObject, XMLParserDelegate {
    var slides: [[String]] = []
    private var inSlide = false; private var inP = false
    private var slideTexts: [String] = []; private var pt = ""

    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "page" { inSlide = true; slideTexts = [] }
        else if e == "p", inSlide { inP = true; pt = "" }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if inP { pt += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "p", inSlide {
            slideTexts.append(pt.trimmingCharacters(in: .whitespacesAndNewlines)); inP = false; pt = ""
        } else if e == "page" { slides.append(slideTexts); inSlide = false }
    }
}
