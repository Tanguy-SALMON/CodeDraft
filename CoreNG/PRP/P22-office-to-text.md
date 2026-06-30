# PRP P22 — Office Docs to Text

**Section:** Open, run & convert  ·  **CoreNG status:** PORTED (minus iWork) (difficulty 1/5)

---

## 1. What it is (user-facing)

Word, Excel, PowerPoint, and PDF turn into plain text and CSV you can read, search, and edit.

- Open `.docx`, `.odt`, `.xlsx`, `.ods`, `.pptx`, `.odp`, `.pdf`, `.doc`, `.xls`, `.ppt`
- The file is converted to plain text or CSV and opens directly in the editor
- Word → `.txt` (and `.md` when headings/lists detected)
- Spreadsheet → one `.csv` per sheet
- Presentation → `slides.txt` with per-slide sections
- PDF → text per page via `textutil`
- Legacy Office 97–2003 (`.doc`/`.xls`/`.ppt`) → `textutil`
- iWork (`.pages`, `.numbers`, `.key`) → partial (modern `.iwa` format produces an unsupported note)

---

## 2. Legacy (v1) implementation

**Extraction entry point** — `CodeDraft/Sources/Document/BinaryFileExtractor.swift`
- After ZIP extraction, `BinaryFileDetector.classifyDocument(extractedFolder:ext:)` returns a `DocumentClass`
- If the class is `.word` / `.spreadsheet` / `.presentation`, calls `OfficeDocumentReader.makeReadable(extractedFolder:documentClass:)`

**Readable artifact generation** — `CodeDraft/Sources/Document/OfficeDocumentReader.swift`
- `enum OfficeDocumentReader`
- `makeReadable(extractedFolder:documentClass:) async` — dispatcher
- OOXML word: `readWordOOXML` → parses `word/document.xml` via `WordOOXMLDelegate`; writes `_readable/document.txt` and optionally `_readable/document.md` (if headings/lists detected)
- ODF word: `readWordODF` → parses `content.xml` via `WordODFDelegate`; writes `_readable/document.txt`
- OOXML spreadsheet: `readSheetOOXML` → `SharedStringsDelegate` + `WorkbookDelegate` + `RelationshipsDelegate` + `WorksheetDelegate`; writes one `_readable/<SheetName>.csv` per sheet
- ODF spreadsheet: `readSheetODF` → `SpreadsheetODFDelegate`; one CSV per `<table:table>`
- OOXML presentation: `readSlidesOOXML` → `RelationshipsDelegate` + `PresentationDelegate` + `SlideOOXMLDelegate`; writes `_readable/slides.txt`
- ODF presentation: `readSlidesODF` → `PresentationODFDelegate`; writes `_readable/slides.txt`
- iWork: `readIWork` → legacy `index.xml` as raw dump; modern `.iwa` → writes `_readable/_unsupported.txt` with instructions
- Legacy OLE: `readLegacy(sourceURL:extractedFolder:)` → `/usr/bin/textutil -convert txt`
- PDF: extracted by `BinaryFileExtractor.extractPDF` (PDFKit page-by-page) → `_readable/page_NNN.txt` files

**XML delegates** (all private, in `OfficeDocumentReader.swift`):
- `WordOOXMLDelegate`, `WordODFDelegate`, `SharedStringsDelegate`, `WorkbookDelegate`, `RelationshipsDelegate`, `WorksheetDelegate`, `SpreadsheetODFDelegate`, `PresentationDelegate`, `SlideOOXMLDelegate`, `PresentationODFDelegate`

**CSV builder** — `OfficeDocumentReader.buildCSV(from:)` (RFC-4180 compliant, double-quotes fields with `,`/`"`/CR/LF)

**Failure handling** — each path writes a descriptive `.txt` note (`_word_failed.txt`, `_textutil_failed.txt`, etc.) instead of silently dropping; focus-file selection then picks that note to show the user

---

## 3. Current state in CoreNG

**Ported and working:**
- `Features/Extraction/OfficeExtractor.swift` — `enum OfficeExtractor`
  - `extract(url:) async -> String?` — dispatcher for all office/PDF extensions
  - PDF: `extractPDF` → `textutil -convert txt` (system tool, avoids PDFKit import)
  - OOXML word: `extractWordText(from:)` via ported `WordOOXMLDelegate`
  - ODF word: same, via `WordODFDelegate`
  - OOXML spreadsheet: `extractXLSX(from:)` with `SharedStringsDelegate`, `WorkbookDelegate`, `RelationshipsDelegate`, `WorksheetDelegate`
  - ODF spreadsheet: `extractODS(from:)` via `SpreadsheetODFDelegate`
  - OOXML presentation: `extractPPTX(from:)` via `RelationshipsDelegate` + `PresentationDelegate` + `SlideOOXMLDelegate`
  - ODF presentation: `extractODP(from:)` via `PresentationODFDelegate`
  - Legacy OLE: `extractLegacyOffice(url:)` → `textutil`
  - ZIP unpack: `extractZipDocument(url:kind:)` → `ditto -xk` then classify + extract
  - All XML delegates ported inline in `OfficeExtractor.swift`
- `Features/Extraction/ExtractionInterceptor` wires `OfficeExtractor.extract` into `OpenRouter` via `OpenInterceptor`
- `OfficeDocumentClassifier` in `BinaryProbe.swift` — classifies extracted folder (OOXML / ODF / genericZip)

**Result delivery:** output is a single `String`; written to a UUID temp file, opened as `.openTransformed(temp:displayName:syntax:)`. Temp file is auto-deleted by `ExtractionInterceptor` via `writeTemp`.

**Missing / gaps:**

| Gap | Detail |
|-----|--------|
| **iWork** | `readIWork` not ported. Modern `.pages`/`.numbers`/`.key` (`.iwa` protobuf) and legacy `index.xml` path are absent. CoreNG would route these to the generic ZIP path and open a raw XML file. |
| **PDF via PDFKit** | CoreNG uses `textutil` for PDF (avoids adding PDFKit to `Package.swift`). v1 used PDFKit page-by-page extraction which handles more PDF types and gives per-page granularity. `textutil` works for most PDFs but fails on image-only or encrypted files. |
| **Markdown output for word docs** | v1 `readWordOOXML` writes `_readable/document.md` when headings/lists are present. CoreNG `WordOOXMLDelegate` only accumulates `paragraphs: [String]` (plain text); no markdown output, no `hasMarkupElements` flag. |
| **Persistent extracted folder** | v1 keeps a sibling `.extracted/` folder on disk (reuse, repack). CoreNG writes to a UUID temp dir deleted after use. No reuse, no repack (see P21). |
| **Multi-sheet CSV** | v1 writes one `_readable/<SheetName>.csv` per sheet as separate files; CoreNG `extractXLSX` concatenates all sheets into a single string ("`# Sheet1\n<csv>\n\n# Sheet2\n<csv>`"). Correct but less navigable. |
| **Focus-file priority chain** | v1 has a 10-priority `pickFocusFile` that selects the best `_readable/` artifact. CoreNG opens the single concatenated string. |

---

## 4. Implementation plan to parity

### Step 1 — Add iWork support

In `OfficeExtractor.swift`, add iWork extension routing to `extract(url:)`:

```swift
case "pages", "numbers", "key":
    return await extractIWork(url: url)
```

Implement `extractIWork(url: URL) async -> String`:

```swift
static func extractIWork(url: URL) async -> String {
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
    // Legacy iWork (pre-2013): index.xml as raw dump
    let legacyXML = tmp.appendingPathComponent("index.xml")
    if FileManager.default.fileExists(atPath: legacyXML.path),
       let text = try? String(contentsOf: legacyXML, encoding: .utf8) {
        return text
    }
    // Modern iWork (.iwa Snappy protobuf): unsupported
    let iwaURL = tmp.appendingPathComponent("Index/Document.iwa")
    let isModern = FileManager.default.fileExists(atPath: iwaURL.path)
    let ext = url.pathExtension.lowercased()
    let appName = ext == "numbers" ? "Numbers" : ext == "key" ? "Keynote" : "Pages"
    return """
    iWork document detected (\(url.lastPathComponent)).
    \(isModern
        ? "Modern \(appName) format (.iwa binary). Cannot extract text without Apple's proprietary SDK."
        : "iWork package structure recognized but no readable content found.")

    To get readable text:
      1. Open in \(appName) on macOS.
      2. File → Export To → \(ext == "numbers" ? "CSV" : "Word / PDF").
      3. Re-open the exported file in CodeDraft.
    """
}
```

Update `ExtractionInterceptor.officeExtensions` to include `"pages"`, `"numbers"`, `"key"`.

### Step 2 — Markdown output for Word OOXML

In `WordOOXMLDelegate` (inside `OfficeExtractor.swift`), add:
- `var markdownParagraphs: [String] = []`
- `var hasMarkupElements: Bool = false`
- Heading detection from `pStyle` attribute (port from v1 `WordOOXMLDelegate`)

In `extractWordText(from:)`, if `hasMarkupElements`, return the markdown output instead of plain text.

### Step 3 — Per-sheet CSV files (optional improvement)

For better navigability, modify `extractXLSX(from:)` to write each sheet as a separate temp file and return a table-of-contents string with file paths. However, since `ExtractionInterceptor` currently returns a single `String`, this would require either:
- Concatenation (current behavior — acceptable)
- Or waiting for P21's `NGArchiveExtractor` + `pickFocusFile` path, which writes multiple files and picks the first CSV

The P21 approach is architecturally cleaner. Until P21 lands, keep concatenated CSV with `# SheetName` headers.

### Step 4 — PDFKit upgrade (optional)

When `Package.swift` allows adding `PDFKit`:
- Replace `extractPDF` textutil path with PDFKit page-by-page extraction (port from v1 `BinaryFileExtractor.extractPDF`)
- Benefit: handles image-only PDFs more gracefully, gives per-page granularity

This is low priority as `textutil` handles the common case.

---

## 5. Test scenarios

1. **`.docx` with headings** → markdown output, opens with `.md` syntax if headings detected
2. **`.docx` plain text** → `document.txt`, opens as plain text
3. **`.odt`** → ODF word path, `document.txt`
4. **`.xlsx` with 3 sheets** → CSV with `# Sheet1 / # Sheet2 / # Sheet3` sections
5. **`.ods`** → ODF spreadsheet path, CSV
6. **`.pptx`** → `slides.txt` with `--- Slide N ---` sections
7. **`.odp`** → ODF presentation path, `slides.txt`
8. **`.pdf` (selectable text)** → textutil extracts, text opens
9. **`.pdf` (image-only or encrypted)** → error note with explanation
10. **`.doc`** → `textutil -convert txt`, plain text result
11. **`.pages` (modern)** → iWork unsupported note with export instructions
12. **`.pages` (legacy, index.xml)** → raw XML dump opens
13. **`.numbers`** → iWork unsupported note
14. **`.key`** → iWork unsupported note
15. **Empty `.docx`** → `_word_empty.txt` note (not a blank window)
