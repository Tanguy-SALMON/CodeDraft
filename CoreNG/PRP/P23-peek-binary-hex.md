# PRP P23 — Peek Inside Any Binary (Hex View)

**Section:** Open, run & convert  ·  **CoreNG status:** MISSING (difficulty 2/5)

---

## 1. What it is (user-facing)

Open a database, image, or program and CodeDraft shows it as a hex and text dump, with its magic bytes and structure laid out.

- Opening any unrecognized binary (`.db`, `.bin`, `.exe`, `.o`, `.png`, `.jpg`, compiled files, etc.) produces a readable hex dump
- Format: `offset | hex bytes | ASCII representation`
- Header shows: filename, size, binary kind, magic bytes in hex
- Magic bytes are called out explicitly at the top
- The dump is a plain text document — searchable, copyable, editable, runnable

---

## 2. Legacy (v1) implementation

**Hex dump generation** — `CodeDraft/Sources/Document/BinaryFileExtractor.swift`

`writeBinaryDump(url:destination:label:) async -> ExtractionResult`:
- Reads up to 4096 bytes via `readHeader(of:maxBytes:)`
- Emits a header block:
  ```
  File: <filename>
  Size: <N bytes>
  Kind: <label>  (e.g. "binary", "image", "git object")
  Magic: <first 8 bytes as hex, e.g. "89 50 4E 47 0D 0A 1A 0A">
  ```
- Then `--- First N bytes (hex + ASCII) ---` section
- Body: `hexDump(data)` — 16 bytes per row, `xxd`-style: `OFFSET:  HH HH HH … HH  ASCII`
- Format string: `String(format: "%04X:  %@  %@", offset, hexPadded, ascii)` — offset in uppercase hex, hex bytes space-separated, ASCII with `.` for non-printables
- Writes to `destination/_binary_content.txt`
- `BinaryFileDetector.magicBytes(of:)` provides the first 8 bytes for the header

**Invocation points:**
- `.image` kind → `writeBinaryDump(url:destination:label: "image")`
- `.unknownBinary` (non-legacy-OLE) → `writeBinaryDump(url:destination:label: "binary")`
- `.gitObject` (fallback) → `writeBinaryDump(url:destination:label: "git object")`
- PDF image-only (PDFKit extracted 0 pages) → `writeBinaryDump(url:destination:label: "image-only PDF")`

**Focus-file selection** — `pickFocusFile` priority 9: `_binary_content.txt` as last-resort file

**Hex formatting details (v1 `hexDump`):**
```swift
let bytesPerRow = 16
// hex field padded to: bytesPerRow * 3 - 1 = 47 chars
// format: "%04X:  %-47s  %s"
// ASCII: byte 0x20–0x7E as char, else "."
```

**`BinaryFileDetector.magicBytes(of:) -> Data?`** — reads first 8 bytes only

---

## 3. Current state in CoreNG

**Partial stub only.**

`Features/Extraction/BinaryProbe.swift`:
- `BinaryProbe.readableFallback(url:) -> String`:
  ```
  Binary file: <name>
  Type: <EXT>
  Size: <human-readable>
  Modified: <ISO8601>
  Path: <path>

  This file is not displayable as plain text.
  ```
  No hex dump. No magic bytes. No offset table.

`ExtractionInterceptor.intercept(_:)`:
```swift
if BinaryProbe.isBinary(url) {
    let text = BinaryProbe.readableFallback(url: url)
    return writeTemp(content: text, name: …, ext: "txt", displayName: …)
}
```

This path fires for images, unknown binaries, and anything not otherwise intercepted. The output is a 6-line stub — useful as a fallback, but not a hex view.

**Missing:**
- Hex+ASCII dump (offset table, 16-byte rows)
- Magic bytes header line
- File kind label (image / binary / executable / etc.)
- Typed classification to choose the label (`NGBinaryKind` from P20, Step A)

---

## 4. Implementation plan to parity

### Step 1 — Add `hexDump` function to `BinaryProbe` (or a new `HexDumper`)

The hex formatter is a pure function; it belongs in `BinaryProbe.swift` (or a tiny `HexDumper` helper struct if cleaner):

```swift
static func hexDump(_ data: Data) -> String {
    let bytesPerRow = 16
    var lines: [String] = []
    var offset = 0
    while offset < data.count {
        let end = min(offset + bytesPerRow, data.count)
        let row = data[data.startIndex + offset ..< data.startIndex + end]
        let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = row.map { ($0 >= 0x20 && $0 < 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()
        let hexPadded = hex.padding(toLength: bytesPerRow * 3 - 1, withPad: " ", startingAt: 0)
        lines.append(String(format: "%04X:  %@  %@", offset, hexPadded, ascii))
        offset += bytesPerRow
    }
    return lines.joined(separator: "\n")
}

static func magicHex(_ url: URL) -> String {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return "n/a" }
    defer { try? fh.close() }
    let data = (try? fh.read(upToCount: 8)) ?? Data()
    return data.map { String(format: "%02X", $0) }.joined(separator: " ")
}
```

### Step 2 — Replace `readableFallback` with a proper hex dump

Replace `BinaryProbe.readableFallback(url:) -> String` with a richer version:

```swift
public static func hexDumpFallback(url: URL, kind: String = "binary") -> String {
    let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
    let size = (attrs[.size] as? Int) ?? 0
    let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    let name = url.lastPathComponent
    let magic = magicHex(url)

    // Read up to 4096 bytes for the dump
    let data: Data
    if let fh = try? FileHandle(forReadingFrom: url) {
        data = (try? fh.read(upToCount: 4096)) ?? Data()
        try? fh.close()
    } else {
        data = Data()
    }

    return """
    File: \(name)
    Size: \(sizeStr)
    Kind: \(kind)
    Magic: \(magic)

    --- First \(data.count) bytes (hex + ASCII) ---
    \(hexDump(data))
    """
}
```

Keep the old `readableFallback` as a fast path for when `BinaryProbe.isBinary` is used without extraction (e.g., fallback when no kind is available).

### Step 3 — Integrate typed kind into `ExtractionInterceptor`

After P20 Step A (`NGBinaryClassifier.classify`) is available:

In `ExtractionInterceptor.intercept(_:)`, replace:
```swift
if BinaryProbe.isBinary(url) {
    let text = BinaryProbe.readableFallback(url: url)
    …
}
```
with:
```swift
let kind = NGBinaryClassifier.classify(url)
if kind != .text && !kind.isArchive && ext not in officeExtensions {
    let label: String
    switch kind {
    case .image:         label = "image"
    case .unknownBinary: label = "binary"
    case .pdf:           label = "pdf"   // shouldn't reach here; PDF is caught above
    default:             label = "binary"
    }
    let text = BinaryProbe.hexDumpFallback(url: url, kind: label)
    return writeTemp(content: text, name: baseName(url) + "-hex", ext: "txt", displayName: url.lastPathComponent)
}
```

### Step 4 — Syntax hint for hex dump

Pass `syntax: "Text"` (or a future `"HexDump"` syntax if one is defined) in `writeTemp`:

```swift
return writeTemp(content: text, name: …, ext: "txt", displayName: …)
// change syntax: nil → syntax: "Text"
```

Until a custom HexDump syntax grammar exists (highlighting offsets, hex columns, ASCII column in different colors), plain text is sufficient.

### Step 5 — (optional) Larger dump size

v1 dumps 4096 bytes. For larger files, a "full dump" command could be registered:

```swift
Command(id: "peek.fullhex", title: "Full Hex Dump", …)
```

This command reads the entire file and replaces the current document's content with a full `hexDump`. Not required for parity — implement only if user requests it.

---

## 5. Test scenarios

1. **PNG image** → hex dump opens with `Magic: 89 50 4E 47 …` header + offset table
2. **JPEG image** → `Magic: FF D8 FF …` header
3. **Mach-O binary (compiled app or .o)** → `Magic: CF FA ED FE …`, kind "binary"
4. **SQLite `.db` file** → magic bytes `53 51 4C 69 74 65 20 66` ("SQLite format 3")
5. **`.bin` unknown binary** → kind "binary", hex dump of first 4096 bytes
6. **ELF binary** → `Magic: 7F 45 4C 46 …`
7. **Small file (< 16 bytes)** → partial last row in hex dump (no padding overflow)
8. **Empty file** → `--- First 0 bytes ---` section with empty body
9. **Unreadable / permission-denied file** → graceful: `Magic: n/a`, 0-byte dump with error note
10. **Hex dump is searchable** — ⌘F finds "FF D8" in the document text
11. **Office doc that failed extraction** → fallback to hex dump, not a blank window
