# PRP P20 — Open Anything

**Section:** Open, run & convert  ·  **CoreNG status:** PARTIAL (difficulty 3/5)

---

## 1. What it is (user-facing)

Drag and drop any archive, Office file, or binary and it opens in a second — then you can run it.

- Drop a `.zip`, `.tar.gz`, `.docx`, `.pdf`, `.db`, `.png`, etc. onto the window or the Dock icon
- The file is classified and routed automatically
- Office/PDF → extracted text opens as an editable document (P22)
- Archive → extracted folder with best-file selection opens (P21)
- Unknown binary → hex/text dump opens (P23)
- Everything saves (or completes extraction) before run is available

---

## 2. Legacy (v1) implementation

**Detection** — `CodeDraft/Sources/Document/BinaryFileDetector.swift`
- `enum BinaryKind` — `.zip`, `.pdf`, `.gzip`, `.bzip2`, `.tar`, `.sevenZip`, `.rar`, `.xar`, `.image`, `.unknownBinary`, `.gitObject`, `.text`
- `BinaryFileDetector.classify(_ url: URL) -> BinaryKind` — 3-layer: magic bytes (8 bytes) → binary-ratio (1 KB sample) → UTF-8/UTF-16 decode probe
- `kindFromExtension(_:)` — fallback for cloud-placeholder files whose content can't be read
- `magicBytes(of:) -> Data?` — public, used by hex-dump in `BinaryFileExtractor`

**Open routing** — `CodeDraft/Sources/Document/DocumentController.swift`
- `openDocument(withContentsOf:display:)` intercepts before `makeDocument`
- Git objects: decompressed inline via `openGitObject`
- Extractable kinds (`.isExtractable`): routed to `openBinaryFile` → `BinaryFileExtractor.extract(_:kind:)`
- Result: a `DirectoryDocument` window showing the `.extracted/` folder and best focus file

**Extraction** — `CodeDraft/Sources/Document/BinaryFileExtractor.swift`
- `struct BinaryFileExtractor` — no state, `Sendable`
- `extract(_ url: URL, kind: BinaryKind) async -> ExtractionResult`
- Result type: `ExtractionResult` — `.success(folderURL:focusFileURL:)` or `.failure(failureNoteURL:)`
- Destination: sibling `<name>.extracted/` folder (writable) or per-file cache fallback (`~/Library/Caches/SmartBinaryOpen/<hash>/`)
- Reuse semantics: if destination exists and is not stale, returns cached result immediately

**Document class post-extraction** — `BinaryFileDetector.classifyDocument(extractedFolder:ext:) -> DocumentClass`
- OOXML markers (`word/document.xml`, `xl/workbook.xml`, `ppt/presentation.xml`)
- ODF `mimetype` + `content.xml` namespace sniff
- iWork markers (`Index/Document.iwa`, `index.xml`)

**Focus-file selection** — `BinaryFileExtractor.pickFocusFile(in:) -> URL?`
- 10-priority chain: `_readable/*.csv` → `_readable/document.md` → `.txt` → slides → PDF pages → any readable → README/index/named patterns → known text extensions → non-binary → `_binary_content.txt`

**Drop-to-open** — `CodeDraft/Sources/Document Window/` (NSTextView override `shouldChangeTextIn`): dropping a file URL into the editor triggers `DocumentController.openDocument` rather than pasting the path; this is the v1 "PRP 8 drop-to-open" behavior.

---

## 3. Current state in CoreNG

**Ported (working):**
- `Features/Extraction/BinaryProbe.swift` — `BinaryProbe.isBinary(_ url:)` (3-layer: magic, ratio, UTF-8/16); `BinaryProbe.readableFallback(url:)` — text stub (file name / size / type / path / "not displayable")
- `Features/Extraction/ExtractionFeature.swift` — `ExtractionFeature: AppFeature` registers one `ExtractionInterceptor: OpenInterceptor`
- `ExtractionInterceptor.intercept(_ url:)` — handles known office extensions via `OfficeExtractor.extract(url:)` → `.openTransformed(temp:displayName:syntax:)`; handles binary probe hits via `BinaryProbe.readableFallback` → `.openTransformed`
- `HostKit/OpenRouter.swift` — `OpenRouter` (interceptor chain), `OpenInterceptor` protocol, `OpenOutcome` enum; `AppShell/OpenCoordinator.swift` uses `ctx.openRouter.route(url)` for every open call

**Missing / gaps:**

| Gap | Detail |
|-----|--------|
| **Archive extraction → folder open** | `BinaryProbe` detects `.zip`, `.tar.gz`, `.rar`, etc. as binary and emits only a text stub. No equivalent to `BinaryFileExtractor.extract(_:kind:)` exists in CoreNG. Archives are never unpacked. |
| **`BinaryKind` classification** | CoreNG has `BinaryProbe.isBinary` (bool) only; no typed `BinaryKind` enum. The interceptor can't distinguish archive from image from binary. |
| **`OpenOutcome.openFolder`** | `OpenOutcome` has `.openText`, `.openTransformed`, `.handled` — but no outcome for opening a folder/project (needed for extracted archives). This is a HostKit seam gap tied to Project mode (P02). |
| **Cached extraction / reuse** | v1 reuses `<name>.extracted/` if non-stale. CoreNG writes to a fresh UUID temp dir on every open (deleted after). |
| **Git object inline decompression** | `GitObjectReader` + inline decompression path in `DocumentController` not ported. |
| **Drag-drop into editor window** | CoreNG `CodeEditorView.swift` has no `NSDraggingDestination` override; dropping a file pastes the path rather than opening it. |

---

## 4. Implementation plan to parity

### Step A — Typed binary classifier (`NGBinaryKind`)

Create `Features/Extraction/NGBinaryKind.swift`:

```swift
public enum NGBinaryKind: Equatable {
    case zip, pdf, gzip, bzip2, tar, sevenZip, rar, xar
    case image, unknownBinary, text

    public var isArchive: Bool { [.zip, .gzip, .bzip2, .tar, .sevenZip, .rar, .xar].contains(self) }
    public var isExtractable: Bool { self != .text }
}
```

Extend `BinaryProbe` (or create `NGBinaryClassifier`) to return `NGBinaryKind` rather than `Bool`:

```swift
public static func classify(_ url: URL) -> NGBinaryKind { … }
```

Port the magic-bytes table from `BinaryFileDetector.magicKind(from:)` (v1). `BinaryProbe.hasBinaryMagic` already has most of the cases; extend it to return a typed kind.

### Step B — Add `OpenOutcome.openFolder` to HostKit

In `HostKit/OpenRouter.swift`, add a new outcome case:

```swift
// Requires Project mode (P02) to be meaningful; until then AppShell opens the folder
// as a flat file list or falls back to Finder reveal.
case openFolder(URL, displayName: String)
```

Update `AppShell/OpenCoordinator.open(url:)` to handle `.openFolder`:
- If Project mode is available: open as project.
- Otherwise: reveal in Finder + show a banner "Archive extracted — open in Finder".

### Step C — Port `NGArchiveExtractor` (from `BinaryFileExtractor`)

Create `Features/Extraction/NGArchiveExtractor.swift` as a direct port of v1 `BinaryFileExtractor`:

- `struct NGArchiveExtractor` (stateless, `Sendable`)
- `func extract(_ url: URL, kind: NGBinaryKind) async -> NGExtractionResult`
- Destination: sibling `<name>.extracted/` with writable fallback to `~/Library/Caches/SmartBinaryOpen/<hash>/`
- Reuse logic: skip if destination exists and is not stale (only failure artifacts present)
- Sub-routes: `.zip` → `ditto -xk` then `OfficeDocumentClassifier.classify` → `OfficeExtractor.makeReadable`; `.gzip`/`.tar.bz2` → tar; `.pdf` → PDFKit text extraction (or `textutil` fallback); images + unknown binaries → `writeHexDump` (feeds P23)
- `pickFocusFile(in:) -> URL?` — 10-priority chain (port from v1)

### Step D — Wire archive interception into `ExtractionFeature`

In `ExtractionInterceptor.intercept(_:)`, before the office-extension check:

```swift
let kind = NGBinaryClassifier.classify(url)
if kind.isArchive {
    let result = await NGArchiveExtractor().extract(url, kind: kind)
    switch result {
    case .success(_, let focus):
        // Open the focus file as text; folder browsing comes with P02.
        return .openText(focus)
    case .failure(let note):
        return .openTransformed(temp: note, displayName: url.lastPathComponent + " (failed)", syntax: nil)
    }
}
```

### Step E — Drag-drop into editor window

In `AppShell/CodeEditorView.swift` (or the AppKit `NSTextView` subclass), override drag destination:

```swift
override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) { return .copy }
    return super.draggingEntered(sender)
}
override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
          !urls.isEmpty else { return super.performDragOperation(sender) }
    for url in urls { coordinator?.open(url: url) }
    return true
}
```

> Note: `OpenCoordinator` is already the single open funnel; drag-drop just adds another entry point.

---

## 5. Test scenarios

1. **Drag `.zip` onto window** → archive extracted, focus file opens as text
2. **Drag `.tar.gz` onto window** → tar.gz unpacked, focus file opens
3. **Drag `.docx` onto window** → office extraction runs, text opens (P22 path)
4. **Drag `.pdf` onto window** → PDF text extracted and opens
5. **Drag `.png` (image)** → hex dump opens (P23 path)
6. **Drag unknown `.db` (SQLite)** → typed `NGBinaryKind.unknownBinary`, hex dump opens
7. **Second open of same `.zip`** → cached `.extracted/` reused, no re-extraction
8. **Cloud on-demand file (no content)** → extension-fallback classification routes correctly
9. **Drag multiple files** → each opens in its own window
10. **Drag folder** → beep / Finder reveal (no project mode yet)
