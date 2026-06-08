//
//  OfficeDocumentReader.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation

// MARK: - Public entry point

/// Converts an already-extracted office document folder into human-readable artifacts.
///
/// All functions are `async`, perform no UI work, and never throw out to the caller.
/// On any unrecoverable error a descriptive note file is written instead of crashing.
/// The raw extracted tree is always preserved alongside the `_readable/` subfolder.
enum OfficeDocumentReader {

    // MARK: Public Interface

    /// Produces `_readable/` artifacts inside `extractedFolder` for the given document class.
    ///
    /// - Parameters:
    ///   - extractedFolder: The root of the already-extracted ZIP/package.
    ///   - documentClass: Semantic document family determined by `BinaryFileDetector.classifyDocument`.
    static func makeReadable(extractedFolder: URL, documentClass: DocumentClass) async {

        let readableDir = extractedFolder.appending(component: "_readable")

        // Create the _readable/ folder; if it already exists that is fine.
        try? FileManager.default.createDirectory(at: readableDir, withIntermediateDirectories: true)

        switch documentClass {
            case .word:
                if FileManager.default.fileExists(atPath: extractedFolder.appending(component: "word/document.xml").path) {
                    await readWordOOXML(extractedFolder: extractedFolder, readableDir: readableDir)
                } else {
                    // ODF or iWork — content.xml (ODF) or iWork legacy/modern
                    let contentXML = extractedFolder.appending(component: "content.xml")
                    if FileManager.default.fileExists(atPath: contentXML.path) {
                        await readWordODF(extractedFolder: extractedFolder, readableDir: readableDir)
                    } else {
                        await readIWork(extractedFolder: extractedFolder, readableDir: readableDir)
                    }
                }

            case .spreadsheet:
                if FileManager.default.fileExists(atPath: extractedFolder.appending(component: "xl/workbook.xml").path) {
                    await readSheetOOXML(extractedFolder: extractedFolder, readableDir: readableDir)
                } else {
                    let contentXML = extractedFolder.appending(component: "content.xml")
                    if FileManager.default.fileExists(atPath: contentXML.path) {
                        await readSheetODF(extractedFolder: extractedFolder, readableDir: readableDir)
                    } else {
                        await readIWork(extractedFolder: extractedFolder, readableDir: readableDir)
                    }
                }

            case .presentation:
                if FileManager.default.fileExists(atPath: extractedFolder.appending(component: "ppt/presentation.xml").path) {
                    await readSlidesOOXML(extractedFolder: extractedFolder, readableDir: readableDir)
                } else {
                    let contentXML = extractedFolder.appending(component: "content.xml")
                    if FileManager.default.fileExists(atPath: contentXML.path) {
                        await readSlidesODF(extractedFolder: extractedFolder, readableDir: readableDir)
                    } else {
                        await readIWork(extractedFolder: extractedFolder, readableDir: readableDir)
                    }
                }

            case .pdf, .genericZip, .none:
                // PDF is handled by extractPDF in BinaryFileExtractor; genericZip and none get no _readable/.
                break
        }
    }


    /// Converts a legacy OLE binary document (`.doc`, `.xls`, `.ppt`) using `textutil`.
    ///
    /// On `textutil` failure (bad exit code or empty output), writes a fail note.
    ///
    /// - Parameters:
    ///   - sourceURL: The original `.doc`/`.xls`/`.ppt` file.
    ///   - extractedFolder: The `.extracted/` folder where `_readable/` will be written.
    static func readLegacy(sourceURL: URL, extractedFolder: URL) async {

        let readableDir = extractedFolder.appending(component: "_readable")
        try? FileManager.default.createDirectory(at: readableDir, withIntermediateDirectories: true)

        let destFile = readableDir.appending(component: "document.txt")
        let result = await runProcess(
            executable: "/usr/bin/textutil",
            arguments: ["-convert", "txt", "-output", destFile.path, sourceURL.path]
        )

        if result.exitCode == 0,
           let attrs = try? FileManager.default.attributesOfItem(atPath: destFile.path),
           (attrs[.size] as? Int ?? 0) > 0
        {
            // textutil succeeded and produced a non-empty file.
            return
        }

        // textutil failed or produced empty output — write a descriptive note.
        let ext = sourceURL.pathExtension.lowercased()
        let formatName: String
        switch ext {
            case "doc":  formatName = "Microsoft Word 97–2003 (.doc)"
            case "xls":  formatName = "Microsoft Excel 97–2003 (.xls)"
            case "ppt":  formatName = "Microsoft PowerPoint 97–2003 (.ppt)"
            default:     formatName = ext.uppercased()
        }

        let note = """
            Could not extract readable text from: \(sourceURL.lastPathComponent)
            Format: \(formatName)

            textutil exit code: \(result.exitCode)
            \(result.stderr.isEmpty ? "" : "Error: \(result.stderr)\n")
            Suggestions:
              • Open the file in Microsoft Office or LibreOffice and export as .docx / .xlsx / .pptx
              • On macOS, Word .doc files typically convert well; .xls and .ppt may not be supported
                by textutil on this system version.
            """
        try? note.write(to: readableDir.appending(component: "_textutil_failed.txt"), atomically: true, encoding: .utf8)

        // Remove the (possibly empty or partial) output file if it exists.
        try? FileManager.default.removeItem(at: destFile)
    }


    // MARK: Private — Word OOXML

    /// Parses `word/document.xml` and writes `_readable/document.txt` (and optionally `.md`).
    private static func readWordOOXML(extractedFolder: URL, readableDir: URL) async {

        let xmlURL = extractedFolder.appending(component: "word/document.xml")
        guard let data = try? Data(contentsOf: xmlURL) else {
            writeFailNote(to: readableDir, filename: "_word_failed.txt",
                          message: "Could not read word/document.xml.")
            return
        }

        let delegate = WordOOXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.parse()

        // Always write .txt
        let txtURL = readableDir.appending(component: "document.txt")
        let plainText = delegate.paragraphs.joined(separator: "\n")
        guard !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            writeFailNote(to: readableDir, filename: "_word_empty.txt",
                          message: "word/document.xml parsed successfully but contained no readable text.")
            return
        }
        (try? plainText.write(to: txtURL, atomically: true, encoding: .utf8)).map { _ in () }

        // Write .md only if headings or lists were detected
        if delegate.hasMarkupElements {
            let mdURL = readableDir.appending(component: "document.md")
            let markdown = delegate.markdownParagraphs.joined(separator: "\n")
            (try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)).map { _ in () }
        }
    }


    // MARK: Private — Word ODF

    /// Parses ODF `content.xml` and writes `_readable/document.txt`.
    private static func readWordODF(extractedFolder: URL, readableDir: URL) async {

        let xmlURL = extractedFolder.appending(component: "content.xml")
        guard let data = try? Data(contentsOf: xmlURL) else {
            writeFailNote(to: readableDir, filename: "_word_odf_failed.txt",
                          message: "Could not read content.xml.")
            return
        }

        let delegate = WordODFDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.parse()

        let txtURL = readableDir.appending(component: "document.txt")
        let text = delegate.paragraphs.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            writeFailNote(to: readableDir, filename: "_word_odf_empty.txt",
                          message: "content.xml parsed successfully but contained no readable text.")
            return
        }
        (try? text.write(to: txtURL, atomically: true, encoding: .utf8)).map { _ in () }
    }


    // MARK: Private — Spreadsheet OOXML

    /// Parses OOXML workbook, shared strings, and sheets; writes one CSV per sheet.
    private static func readSheetOOXML(extractedFolder: URL, readableDir: URL) async {

        // ── Step 1: shared strings ────────────────────────────────────────────
        var sharedStrings: [String] = []
        let ssURL = extractedFolder.appending(component: "xl/sharedStrings.xml")
        if let data = try? Data(contentsOf: ssURL) {
            let ssDelegate = SharedStringsDelegate()
            let parser = XMLParser(data: data)
            parser.delegate = ssDelegate
            parser.shouldProcessNamespaces = true
            parser.parse()
            sharedStrings = ssDelegate.strings
        }

        // ── Step 2: workbook relationships → sheet file paths ─────────────────
        let relsURL = extractedFolder.appending(component: "xl/_rels/workbook.xml.rels")
        var rIdToPath: [String: String] = [:]
        if let data = try? Data(contentsOf: relsURL) {
            let relsDelegate = RelationshipsDelegate()
            let parser = XMLParser(data: data)
            parser.delegate = relsDelegate
            parser.shouldProcessNamespaces = true
            parser.parse()
            rIdToPath = relsDelegate.relationships
        }

        // ── Step 3: workbook.xml → ordered sheet names + rIds ─────────────────
        let wbURL = extractedFolder.appending(component: "xl/workbook.xml")
        guard let wbData = try? Data(contentsOf: wbURL) else {
            writeFailNote(to: readableDir, filename: "_sheet_failed.txt",
                          message: "Could not read xl/workbook.xml.")
            return
        }
        let wbDelegate = WorkbookDelegate()
        let parser = XMLParser(data: wbData)
        parser.delegate = wbDelegate
        parser.shouldProcessNamespaces = true
        parser.parse()

        guard !wbDelegate.sheets.isEmpty else {
            writeFailNote(to: readableDir, filename: "_sheet_empty.txt",
                          message: "workbook.xml contained no sheets.")
            return
        }

        // ── Step 4: parse each sheet and write CSV ─────────────────────────────
        var wroteAtLeastOne = false
        for sheet in wbDelegate.sheets {
            // Resolve the relative path stored in the .rels file
            guard let relPath = rIdToPath[sheet.rId] else { continue }
            // relPath is relative to xl/, e.g. "worksheets/sheet1.xml"
            let sheetURL = extractedFolder.appending(component: "xl/\(relPath)")
            guard let sheetData = try? Data(contentsOf: sheetURL) else { continue }

            let sheetDelegate = WorksheetDelegate(sharedStrings: sharedStrings)
            let sheetParser = XMLParser(data: sheetData)
            sheetParser.delegate = sheetDelegate
            sheetParser.shouldProcessNamespaces = true
            sheetParser.parse()

            let csv = buildCSV(from: sheetDelegate.rows)
            let safeName = sanitizeFilename(sheet.name)
            let csvURL = readableDir.appending(component: "\(safeName).csv")
            if (try? csv.write(to: csvURL, atomically: true, encoding: .utf8)) != nil {
                wroteAtLeastOne = true
            }
        }

        if !wroteAtLeastOne {
            writeFailNote(to: readableDir, filename: "_sheet_empty.txt",
                          message: "No sheet data could be extracted from the workbook.")
        }
    }


    // MARK: Private — Spreadsheet ODF

    /// Parses ODF `content.xml` and writes one CSV per `<table:table>`.
    private static func readSheetODF(extractedFolder: URL, readableDir: URL) async {

        let xmlURL = extractedFolder.appending(component: "content.xml")
        guard let data = try? Data(contentsOf: xmlURL) else {
            writeFailNote(to: readableDir, filename: "_sheet_odf_failed.txt",
                          message: "Could not read content.xml.")
            return
        }

        let delegate = SpreadsheetODFDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.parse()

        guard !delegate.tables.isEmpty else {
            writeFailNote(to: readableDir, filename: "_sheet_odf_empty.txt",
                          message: "content.xml contained no tables.")
            return
        }

        for table in delegate.tables {
            let csv = buildCSV(from: table.rows)
            let safeName = sanitizeFilename(table.name)
            let csvURL = readableDir.appending(component: "\(safeName).csv")
            (try? csv.write(to: csvURL, atomically: true, encoding: .utf8)).map { _ in () }
        }
    }


    // MARK: Private — Presentation OOXML

    /// Parses OOXML slides and writes `_readable/slides.txt`.
    ///
    /// Ordering strategy:
    /// 1. Parse `ppt/_rels/presentation.xml.rels` to build `rId → target` for slide paths.
    /// 2. Parse `ppt/presentation.xml` `<p:sldIdLst>` to get the definitive rId order.
    /// 3. Map each rId to its file path; fall back to numeric ordering by filename if step 2 fails.
    private static func readSlidesOOXML(extractedFolder: URL, readableDir: URL) async {

        // ── Step 1: presentation.xml.rels → rId → relative slide path ─────────
        let relsURL = extractedFolder.appending(component: "ppt/_rels/presentation.xml.rels")
        var rIdToSlidePath: [String: String] = [:]
        if let data = try? Data(contentsOf: relsURL) {
            let relsDelegate = RelationshipsDelegate()
            let parser = XMLParser(data: data)
            parser.delegate = relsDelegate
            parser.shouldProcessNamespaces = true
            parser.parse()
            for (rId, target) in relsDelegate.relationships {
                // Only keep slide paths (not slideLayouts, themes, etc.)
                if target.hasPrefix("slides/slide") && target.hasSuffix(".xml") {
                    rIdToSlidePath[rId] = target
                }
            }
        }

        guard !rIdToSlidePath.isEmpty else {
            writeFailNote(to: readableDir, filename: "_slides_failed.txt",
                          message: "No slide references found in ppt/_rels/presentation.xml.rels.")
            return
        }

        // ── Step 2: presentation.xml → definitive rId ordering via sldIdLst ─────
        var orderedPaths: [String] = []
        let presURL = extractedFolder.appending(component: "ppt/presentation.xml")
        if let data = try? Data(contentsOf: presURL) {
            let presDelegate = PresentationDelegate()
            let parser = XMLParser(data: data)
            parser.delegate = presDelegate
            parser.shouldProcessNamespaces = true
            parser.parse()

            for rId in presDelegate.slideRIds {
                if let path = rIdToSlidePath[rId] {
                    orderedPaths.append(path)
                }
            }
        }

        // Fall back: sort by numeric suffix in the filename (slides/slide1.xml → 1)
        if orderedPaths.isEmpty {
            orderedPaths = rIdToSlidePath.values.sorted { lhs, rhs in
                let numA = Int(lhs.replacingOccurrences(of: "slides/slide", with: "").replacingOccurrences(of: ".xml", with: "")) ?? 0
                let numB = Int(rhs.replacingOccurrences(of: "slides/slide", with: "").replacingOccurrences(of: ".xml", with: "")) ?? 0
                return numA < numB
            }
        }

        // ── Step 3: parse each slide and collect <a:t> text runs ──────────────
        var outputParts: [String] = []
        for (index, slidePath) in orderedPaths.enumerated() {
            let slideURL = extractedFolder.appending(component: "ppt/\(slidePath)")
            guard let slideData = try? Data(contentsOf: slideURL) else { continue }

            let slideDelegate = SlideOOXMLDelegate()
            let slideParser = XMLParser(data: slideData)
            slideParser.delegate = slideDelegate
            slideParser.shouldProcessNamespaces = true
            slideParser.parse()

            let slideText = slideDelegate.textRuns.joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            outputParts.append("--- Slide \(index + 1) ---\n\(slideText)")
        }

        guard !outputParts.isEmpty else {
            writeFailNote(to: readableDir, filename: "_slides_empty.txt",
                          message: "Slides were found but contained no readable text.")
            return
        }

        let slidesText = outputParts.joined(separator: "\n\n")
        let slidesURL = readableDir.appending(component: "slides.txt")
        (try? slidesText.write(to: slidesURL, atomically: true, encoding: .utf8)).map { _ in () }
    }


    // MARK: Private — Presentation ODF

    /// Parses ODF `content.xml` and writes `_readable/slides.txt`.
    private static func readSlidesODF(extractedFolder: URL, readableDir: URL) async {

        let xmlURL = extractedFolder.appending(component: "content.xml")
        guard let data = try? Data(contentsOf: xmlURL) else {
            writeFailNote(to: readableDir, filename: "_slides_odf_failed.txt",
                          message: "Could not read content.xml.")
            return
        }

        let delegate = PresentationODFDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.parse()

        guard !delegate.slides.isEmpty else {
            writeFailNote(to: readableDir, filename: "_slides_odf_empty.txt",
                          message: "content.xml contained no draw:page elements.")
            return
        }

        var outputParts: [String] = []
        for (index, slide) in delegate.slides.enumerated() {
            let text = slide.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            outputParts.append("--- Slide \(index + 1) ---\n\(text)")
        }

        let slidesURL = readableDir.appending(component: "slides.txt")
        let content = outputParts.joined(separator: "\n\n")
        (try? content.write(to: slidesURL, atomically: true, encoding: .utf8)).map { _ in () }
    }


    // MARK: Private — iWork

    /// Handles iWork packages; writes a readable note for modern `.iwa` packages.
    private static func readIWork(extractedFolder: URL, readableDir: URL) async {

        let fm = FileManager.default

        // ── Legacy iWork (pre-2013): index.xml ────────────────────────────────
        let legacyXML = extractedFolder.appending(component: "index.xml")
        if fm.fileExists(atPath: legacyXML.path),
           let data = try? Data(contentsOf: legacyXML),
           let text = String(data: data, encoding: .utf8)
        {
            // Best-effort: dump the XML as-is; it is at least readable text.
            let destURL = readableDir.appending(component: "document.txt")
            (try? text.write(to: destURL, atomically: true, encoding: .utf8)).map { _ in () }
            return
        }

        // ── Modern iWork (.iwa protobuf): unsupported ─────────────────────────
        let iwaURL = extractedFolder.appending(component: "Index/Document.iwa")
        let isModern = fm.fileExists(atPath: iwaURL.path)

        let note = """
            iWork document detected.

            \(isModern
                ? "This file uses the modern iWork format (binary .iwa / Snappy-compressed protobuf, introduced in iWork '13). Parsing this format requires Apple's proprietary SDK and is not supported here."
                : "The iWork package structure was recognized but no readable content could be extracted."
            )

            To get readable content:
              1. Open the file in Pages / Numbers / Keynote on macOS.
              2. Use File → Export To → Word / CSV / PDF.
              3. Re-open the exported file in CodeDraft.
            """
        let noteURL = readableDir.appending(component: "_unsupported.txt")
        (try? note.write(to: noteURL, atomically: true, encoding: .utf8)).map { _ in () }
    }


    // MARK: Private — Shared helpers

    /// Writes a plain-text failure note into `readableDir`.
    private static func writeFailNote(to dir: URL, filename: String, message: String) {

        let url = dir.appending(component: filename)
        (try? message.write(to: url, atomically: true, encoding: .utf8)).map { _ in () }
    }


    /// Builds an RFC-4180-compliant CSV string from a row-major 2-D array.
    ///
    /// Quoting rules: a field is double-quoted when it contains a comma, double-quote, CR, or LF.
    /// Internal double-quotes are escaped by doubling (`""`).
    private static func buildCSV(from rows: [[String]]) -> String {

        var lines: [String] = []
        for row in rows {
            let fields = row.map { field -> String in
                let needsQuoting = field.contains(",") || field.contains("\"")
                    || field.contains("\r") || field.contains("\n")
                if needsQuoting {
                    let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
                    return "\"\(escaped)\""
                }
                return field
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n")
    }


    /// Replaces characters that are illegal or awkward in file names with an underscore.
    private static func sanitizeFilename(_ name: String) -> String {

        // Disallow: / \ : * ? " < > | and control characters
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
        let sanitized = name.unicodeScalars
            .map { illegal.contains($0) ? "_" : Character($0) }
            .map { String($0) }
            .joined()
        // Trim leading/trailing dots and spaces (Windows compatibility)
        let trimmed = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return trimmed.isEmpty ? "Sheet" : trimmed
    }


    // MARK: Private — Process execution

    struct ProcessOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }


    /// Runs an external process asynchronously and returns its output.
    private static func runProcess(executable: String, arguments: [String]) async -> ProcessOutput {

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: ProcessOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                let timeoutWork = DispatchWorkItem {
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timeoutWork)

                process.waitUntilExit()
                timeoutWork.cancel()

                let stdout = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let stderr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

                continuation.resume(returning: ProcessOutput(
                    exitCode: process.terminationStatus,
                    stdout: stdout,
                    stderr: stderr
                ))
            }
        }
    }
}


// MARK: - XMLParser Delegates

// MARK: Word OOXML delegate

/// Parses `word/document.xml` to extract plain text and detect markup elements.
///
/// OOXML namespace prefixes used: `w:` (word processing ML).
/// We use `shouldProcessNamespaces = true` on the parser, so localName strips the prefix.
private final class WordOOXMLDelegate: NSObject, XMLParserDelegate {

    // MARK: Output
    var paragraphs: [String] = []
    var markdownParagraphs: [String] = []
    var hasMarkupElements: Bool = false

    // MARK: State
    private var currentText: String = ""
    private var currentMarkdown: String = ""
    private var inBody: Bool = false
    private var paragraphStyle: String?
    private var isList: Bool = false
    private var isInRun: Bool = false
    private var preserveSpace: Bool = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "body":
                inBody = true
            case "p":
                // New paragraph: reset accumulators
                currentText = ""
                currentMarkdown = ""
                paragraphStyle = nil
                isList = false
            case "pStyle":
                // w:pStyle w:val="Heading1"
                if let val = attributes["val"] ?? attributes["w:val"] {
                    paragraphStyle = val
                }
            case "numPr":
                // List paragraph marker
                isList = true
                hasMarkupElements = true
            case "r":
                isInRun = true
            case "t":
                // Honour xml:space="preserve"
                preserveSpace = (attributes["xml:space"] == "preserve")
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard isInRun else { return }
        currentText += string
        currentMarkdown += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        switch elementName {
            case "r":
                isInRun = false
                preserveSpace = false
            case "p":
                guard inBody else { return }
                let plain = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

                // Build markdown prefix from style
                var mdPrefix = ""
                if let style = paragraphStyle {
                    let lower = style.lowercased()
                    if lower == "heading1" || lower == "title" {
                        mdPrefix = "# "
                        hasMarkupElements = true
                    } else if lower == "heading2" || lower == "subtitle" {
                        mdPrefix = "## "
                        hasMarkupElements = true
                    } else if lower == "heading3" {
                        mdPrefix = "### "
                        hasMarkupElements = true
                    } else if lower.hasPrefix("heading") {
                        // Heading 4–9
                        let level = Int(lower.replacingOccurrences(of: "heading", with: "")) ?? 4
                        mdPrefix = String(repeating: "#", count: min(level, 6)) + " "
                        hasMarkupElements = true
                    }
                }
                if isList {
                    mdPrefix = "- "
                }

                paragraphs.append(plain)
                markdownParagraphs.append(mdPrefix + currentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines))
            default:
                break
        }
    }
}


// MARK: Word ODF delegate

/// Parses ODF `content.xml` (`text:` namespace) to extract paragraphs.
private final class WordODFDelegate: NSObject, XMLParserDelegate {

    var paragraphs: [String] = []

    private var currentText: String = ""
    private var inTextContent: Bool = false
    private var headingLevel: Int?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "p", "h":
                // text:p and text:h both start a paragraph/heading
                currentText = ""
                inTextContent = true
                if elementName == "h" {
                    headingLevel = Int(attributes["outline-level"] ?? attributes["text:outline-level"] ?? "1")
                } else {
                    headingLevel = nil
                }
            case "span", "a":
                // Inline elements — just collect characters; already inside a p/h
                break
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard inTextContent else { return }
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        guard elementName == "p" || elementName == "h" else { return }
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        paragraphs.append(text)
        inTextContent = false
        headingLevel = nil
        currentText = ""
    }
}


// MARK: Spreadsheet OOXML — shared strings

/// Parses `xl/sharedStrings.xml` and builds a 0-based string index.
///
/// Each `<si>` element holds one shared string; within it, `<t>` elements provide
/// text runs (there may be multiple `<r><t>` runs for rich text — we concatenate them).
private final class SharedStringsDelegate: NSObject, XMLParserDelegate {

    var strings: [String] = []

    private var currentSI: String = ""
    private var inSI: Bool = false
    private var inT: Bool = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "si":
                inSI = true
                currentSI = ""
            case "t":
                inT = true
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard inT else { return }
        currentSI += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        switch elementName {
            case "t":
                inT = false
            case "si":
                strings.append(currentSI)
                inSI = false
                currentSI = ""
            default:
                break
        }
    }
}


// MARK: Spreadsheet OOXML — workbook

/// Parses `xl/workbook.xml` to obtain the ordered list of sheet names and relationship IDs.
///
/// The relevant XML fragment is:
/// ```xml
/// <workbook>
///   <sheets>
///     <sheet name="Sheet1" sheetId="1" r:id="rId1"/>
///   </sheets>
/// </workbook>
/// ```
/// The `name` attribute is in no namespace; `r:id` is in the relationships namespace.
/// With `shouldProcessNamespaces = true`, attribute keys keep their qualified names,
/// so we check both `r:id` and `id` (falling back), and accept any value that looks
/// like a relationship ID.
private final class WorkbookDelegate: NSObject, XMLParserDelegate {

    struct Sheet {
        let name: String
        let rId: String
    }

    var sheets: [Sheet] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        guard elementName == "sheet" else { return }

        // name attribute has no namespace prefix — arrives as "name"
        let name = attributes["name"] ?? "Sheet\(sheets.count + 1)"

        // r:id is the relationship ID; sheetId is a numeric sequence ID (not a rel ID).
        // We want the value that starts with "rId".
        var rId: String?
        for (key, value) in attributes {
            if (key == "r:id" || key.hasSuffix(":id")) && value.hasPrefix("rId") {
                rId = value
                break
            }
        }
        if rId == nil {
            rId = attributes.values.first(where: { $0.hasPrefix("rId") })
        }

        if let rId, !rId.isEmpty {
            sheets.append(Sheet(name: name, rId: rId))
        }
    }
}


// MARK: Spreadsheet OOXML — relationships

/// Parses a `.rels` XML file and builds a dictionary of `rId → target`.
private final class RelationshipsDelegate: NSObject, XMLParserDelegate {

    /// Maps relationship ID (e.g. "rId1") to the target path relative to the containing folder.
    var relationships: [String: String] = [:]

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        guard elementName == "Relationship" else { return }
        let id = attributes["Id"] ?? ""
        let target = attributes["Target"] ?? ""
        if !id.isEmpty && !target.isEmpty {
            relationships[id] = target
        }
    }
}


// MARK: Spreadsheet OOXML — worksheet

/// Parses a single `xl/worksheets/sheetN.xml` and builds a row-major 2-D array of cell values.
///
/// Shared strings are resolved by index into `sharedStrings`.
/// Inline strings (`t="str"` or `t="inlineStr"`) are used as-is.
/// Numeric cells without a type attribute are raw numbers.
private final class WorksheetDelegate: NSObject, XMLParserDelegate {

    var rows: [[String]] = []

    private let sharedStrings: [String]

    private var currentRow: [String] = []
    private var currentCellValue: String = ""
    private var currentCellType: String = ""    // "s" = shared string, "str" = inline, "" = numeric, "b" = bool
    private var inV: Bool = false               // inside <v>
    private var inIS: Bool = false              // inside <is> (inline string container)
    private var inISText: Bool = false          // inside <is><t> or <is><r><t>
    private var currentISText: String = ""
    private var inRow: Bool = false

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "row":
                inRow = true
                currentRow = []
            case "c":
                currentCellValue = ""
                currentCellType = attributes["t"] ?? ""
                currentISText = ""
            case "v":
                inV = true
                currentCellValue = ""
            case "is":
                // Inline string container — reset accumulator
                inIS = true
                currentISText = ""
            case "t":
                // <t> appears inside <is> (inline string) or inside <r><t> rich-text runs in <is>
                if inIS { inISText = true }
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        if inV {
            currentCellValue += string
        } else if inISText {
            currentISText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        switch elementName {
            case "v":
                inV = false
            case "t":
                inISText = false
            case "is":
                inIS = false
            case "c":
                let resolved: String
                switch currentCellType {
                    case "s":
                        // Shared string — value is a 0-based integer index
                        if let idx = Int(currentCellValue.trimmingCharacters(in: .whitespaces)),
                           idx >= 0, idx < sharedStrings.count
                        {
                            resolved = sharedStrings[idx]
                        } else {
                            resolved = currentCellValue
                        }
                    case "str", "inlineStr":
                        resolved = currentISText.isEmpty ? currentCellValue : currentISText
                    case "b":
                        // Boolean: 1 → TRUE, 0 → FALSE
                        resolved = currentCellValue == "1" ? "TRUE" : "FALSE"
                    default:
                        resolved = currentCellValue
                }
                currentRow.append(resolved)
            case "row":
                if inRow {
                    rows.append(currentRow)
                    inRow = false
                }
            default:
                break
        }
    }
}


// MARK: Spreadsheet ODF delegate

/// Parses ODF `content.xml` to extract all `<table:table>` → rows → cells.
private final class SpreadsheetODFDelegate: NSObject, XMLParserDelegate {

    struct Table {
        let name: String
        var rows: [[String]]
    }

    var tables: [Table] = []

    private var currentTableName: String = ""
    private var inTable: Bool = false
    private var currentRow: [String] = []
    private var inRow: Bool = false
    private var currentCellText: String = ""
    private var inCell: Bool = false
    private var inP: Bool = false
    private var columnsRepeated: Int = 1

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "table":
                // table:table
                inTable = true
                currentTableName = attributes["name"] ?? attributes["table:name"] ?? "Sheet\(tables.count + 1)"
                tables.append(Table(name: currentTableName, rows: []))
            case "table-row":
                inRow = true
                currentRow = []
            case "table-cell", "covered-table-cell":
                inCell = true
                currentCellText = ""
                let repStr = attributes["number-columns-repeated"] ?? attributes["table:number-columns-repeated"] ?? "1"
                columnsRepeated = Int(repStr) ?? 1
            case "p":
                if inCell { inP = true }
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard inP else { return }
        currentCellText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        switch elementName {
            case "p":
                inP = false
            case "table-cell", "covered-table-cell":
                let value = currentCellText.trimmingCharacters(in: .whitespacesAndNewlines)
                // Cap repetitions for empty cells: ODF pads rows with large repeat counts (e.g. 1024)
                // to fill the grid. Repeating 1024 empty fields per row makes huge, useless CSVs.
                let effectiveReps: Int
                if value.isEmpty {
                    effectiveReps = 1  // don't replicate empty trailing cells
                } else {
                    effectiveReps = max(columnsRepeated, 1)
                }
                for _ in 0..<effectiveReps {
                    currentRow.append(value)
                }
                inCell = false
                currentCellText = ""
                columnsRepeated = 1
            case "table-row":
                if inRow && !tables.isEmpty {
                    tables[tables.count - 1].rows.append(currentRow)
                    inRow = false
                }
            case "table":
                inTable = false
            default:
                break
        }
    }
}


// MARK: Presentation OOXML — presentation.xml

/// Parses `ppt/presentation.xml` to extract the ordered list of slide relationship IDs.
///
/// The relevant XML fragment is:
/// ```xml
/// <p:sldIdLst>
///   <p:sldId id="256" r:id="rId2"/>
///   <p:sldId id="257" r:id="rId3"/>
/// </p:sldIdLst>
/// ```
/// With `shouldProcessNamespaces = true`, `XMLParser` delivers `elementName` as the local name
/// (e.g. `sldId`) and the `attributes` dictionary keyed by **qualified name** (e.g. `r:id`).
/// We look for `r:id` first, then fall back to the plain `id` numeric (which is the sequence ID,
/// not the relationship ID).
private final class PresentationDelegate: NSObject, XMLParserDelegate {

    /// Relationship IDs from `<p:sldIdLst><p:sldId r:id="rId…"/>` in document order.
    var slideRIds: [String] = []

    private var inSldIdLst: Bool = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "sldIdLst":
                inSldIdLst = true
            case "sldId":
                guard inSldIdLst else { return }
                // r:id is the relationship ID (e.g. "rId2"), which is what we need.
                // With namespace processing, the qualified name key is "r:id".
                // The plain "id" attribute is an integer sequence number — not a relationship ID.
                // We match on the value format: relationship IDs start with "rId".
                var rId: String?
                for (key, value) in attributes {
                    if key == "r:id" || key.hasSuffix(":id") {
                        // Prefer the value that looks like a relationship ID
                        if value.hasPrefix("rId") {
                            rId = value
                            break
                        }
                    }
                }
                // Last resort: any value starting with "rId"
                if rId == nil {
                    rId = attributes.values.first(where: { $0.hasPrefix("rId") })
                }
                if let rId, !rId.isEmpty {
                    slideRIds.append(rId)
                }
            default:
                break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        if elementName == "sldIdLst" {
            inSldIdLst = false
        }
    }
}


// MARK: Presentation OOXML — single slide

/// Parses a `ppt/slides/slideN.xml` file and gathers all `<a:t>` text runs.
private final class SlideOOXMLDelegate: NSObject, XMLParserDelegate {

    /// All text runs from the slide in document order.
    var textRuns: [String] = []

    private var currentText: String = ""
    private var inT: Bool = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        if elementName == "t" {
            inT = true
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard inT else { return }
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        if elementName == "t" {
            let trimmed = currentText  // preserve interior spacing
            if !trimmed.isEmpty {
                textRuns.append(trimmed)
            }
            inT = false
        }
    }
}


// MARK: Presentation ODF delegate

/// Parses ODF `content.xml` to extract slide text from `<draw:page>` elements.
private final class PresentationODFDelegate: NSObject, XMLParserDelegate {

    /// Each element of `slides` is an array of paragraph strings for that slide (in order).
    var slides: [[String]] = []

    private var inSlide: Bool = false
    private var inP: Bool = false
    private var currentSlideTexts: [String] = []
    private var currentPText: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {

        switch elementName {
            case "page":
                // draw:page — a new slide
                inSlide = true
                currentSlideTexts = []
            case "p":
                if inSlide {
                    inP = true
                    currentPText = ""
                }
            default:
                break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {

        guard inP else { return }
        currentPText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {

        switch elementName {
            case "p":
                if inSlide {
                    let text = currentPText.trimmingCharacters(in: .whitespacesAndNewlines)
                    currentSlideTexts.append(text)
                    inP = false
                    currentPText = ""
                }
            case "page":
                slides.append(currentSlideTexts)
                inSlide = false
            default:
                break
        }
    }
}
