# PRP-04 — FileKit: Open Pipeline, Encoding Detection, Atomic Save, External-Change Watch

## 1. Header

| Field | Value |
|---|---|
| **ID** | PRP-04 |
| **Title** | FileKit — open pipeline, encoding detection, line-ending handling, atomic save, external-change awareness |
| **Module(s)** | `Editor/Sources/FileKit/` (new). Reads from `BufferKit` (PRP-01). |
| **Depends on** | **PRP-01 (BufferKit)** — must be `Status: DONE`. Provides `mmap` file backing, the piece table, the line index, and the `DocumentBuffer` actor. |
| **Status** | TODO |

---

## 2. Objective

FileKit is the layer between a path on disk and a live `DocumentBuffer`. It opens **any** file
(KB to multi-GB) without ever freezing or failing: it `mmap`s the bytes through BufferKit, detects
the text encoding (BOM + heuristic), detects the original line-ending style, normalizes line
endings to **LF** for the in-memory buffer, and streams the document into usability progressively.
On save it writes **atomically** (temp file + `rename(2)`), restoring the file's **original
line-ending style** and **original (or user-chosen) encoding** with no data loss. It watches the
open file on disk and tells the app when the file changes underneath it, offering reload-or-keep.

---

## 3. Contract coverage

Satisfies these `../PRP.md` behaviors and targets:

- **§3 "Open anything."** Any size via `mmap` (from PRP-01); any encoding via detection; unknown/
  binary content opens in a safe, readable form and never fails — see Steps 2, 4, 8.
- **§3 "Open never freezes / usable quickly and progressively."** Streaming open publishes partial
  buffer state via `AsyncStream`; first interaction before the whole file is scanned — Step 8.
- **§3 "Encoding detection."** BOM check + uchardet-style heuristic for UTF-8, UTF-16 LE/BE, and
  legacy Latin-1 / Windows-1252; detected encoding is exposed; **reopen with chosen encoding**
  with no data loss for round-trippable content — Steps 3, 4, 9.
- **§3 "Line-ending detection" (with PRP-00 §2 OWNER OVERRIDE).** Detect LF / CRLF / CR on open,
  **normalize to LF internally**, write back the file's **original** style on save. **No
  conversion UI, no modes, one path.** — Steps 5, 10. *(We deliberately do NOT build the
  "convert to a chosen style" UI that the raw §3 text mentions; PRP-00 §2 locks this simpler
  behavior and explicitly overrides it.)*
- **§3 "Save is safe and fast."** Atomic temp-write + `rename(2)`; preserves encoding + original
  line endings unless the user changed encoding; read-only files marked and never silently
  overwritten — Steps 10, 11.
- **§3 "External-change awareness."** `DispatchSource` fd monitor (+ FSEvents fallback for
  atomic-replace cases); on change, emit an event so the app can offer reload or keep — Step 12.
- **Perf — P2:** open a 1 GB file → usable < 1 s, full nav < 3 s. Asserted in Step 8 / Tests.
- **Perf — P11:** save a 100 MB file atomically < 500 ms. Asserted in Step 11 / Tests.

---

## 4. Background the executor needs

Assume you do **not** know the macOS file APIs. Read this section before writing code.

### 4.1 What PRP-01 gives you (the seam you build on)

PRP-01's `BufferKit` exposes (names assumed from PRP-01; if they differ, adapt and note it):

- `MappedFile` — wraps `mmap(2)` of a file: holds the base `UnsafeRawPointer`, `byteCount`, and
  `fileDescriptor`. Created with `MappedFile(openingAt: URL) throws`. Closing `munmap`s.
- `DocumentBuffer` — an `actor` holding a piece table over a `MappedFile` plus an "add buffer."
  Constructed with original bytes; supports async range reads and edits, and `func snapshotBytes()`
  / `func contentsAsData() async -> Data` for save. It stores **UTF-8 byte offsets**.
- The buffer's in-memory bytes are **always UTF-8 with LF line endings** (PRP-00 §6 + §2). FileKit
  is responsible for the *transcoding* into that canonical form on open and *back out* on save.

> FileKit therefore owns two transforms: **(decode bytes → UTF-8/LF) on open** and **(UTF-8/LF →
> encode + original EOL) on save.** The buffer in the middle never sees anything but UTF-8/LF.

### 4.2 `mmap(2)` — opening huge files cheaply

`mmap` maps the file into virtual memory; pages fault in lazily, so a 1 GB file "opens" instantly
and resident memory stays small (P9). PRP-01 already wraps this in `MappedFile`. FileKit calls
`MappedFile(openingAt:)`, then **scans the mapped bytes** for the BOM/heuristic (touching only the
prefix) — it does **not** read the whole file up front. Touching only the first ~64 KB for
detection is what keeps P2's "usable < 1 s" reachable on 1 GB.

Gotcha: a file can be **0 bytes**, can be a **directory**, a **device**, a **named pipe**, or
disappear between `stat` and `open`. Treat all of these as values, not crashes (PRP-00 §6 "errors
are values"). `mmap` of length 0 is undefined — special-case empty files to an empty buffer.

### 4.3 Encoding detection — BOM, then heuristic

**Order: BOM first (authoritative), then heuristic, then fall back to a never-fails decoder.**

BOMs (check the first bytes of the mapped region):

| Bytes | Encoding |
|---|---|
| `EF BB BF` | UTF-8 (with BOM) |
| `FF FE` (and not `FF FE 00 00`) | UTF-16 LE |
| `FE FF` | UTF-16 BE |
| `FF FE 00 00` | UTF-32 LE |
| `00 00 FE FF` | UTF-32 BE |

No BOM → **heuristic** over a sample window (first min(byteCount, 256 KB)). This is a small
uchardet-style classifier. uchardet/ICU work by scoring candidate encodings on byte-pattern
likelihood; we port the *idea*, not the whole library:

1. **Valid UTF-8?** Walk the sample as a UTF-8 state machine (check continuation-byte structure,
   reject overlong/surrogate/out-of-range). If the sample is well-formed UTF-8 **and** contains at
   least one multi-byte sequence (or is pure ASCII), pick **UTF-8**. Pure ASCII is a subset of
   UTF-8, so it round-trips as UTF-8 — pick UTF-8.
2. **UTF-16 without BOM?** Look at the distribution of `0x00` bytes by parity. Lots of zeros in
   **odd** positions → UTF-16 **LE** (e.g. `41 00 42 00` = "AB"); zeros in **even** positions →
   UTF-16 **BE**. Require the zero-ratio to exceed a threshold (e.g. > 0.3 of sampled pairs) to
   avoid misfiring on binary.
3. **Legacy single-byte?** If not valid UTF-8 and not UTF-16, it's a single-byte legacy encoding.
   Score **Windows-1252** vs **ISO-8859-1 (Latin-1)**: bytes in `0x80–0x9F` are *control* chars in
   Latin-1 but *printable* (smart quotes, em-dash, €) in Windows-1252. If any `0x80–0x9F` byte
   appears and decodes to a sensible printable in 1252, prefer **Windows-1252** (it is the de-facto
   web/legacy default and a superset of the printable Latin-1 range). Otherwise **ISO-8859-1**.
4. **Looks binary?** If the sample has a high ratio of NUL bytes or C0 control bytes (excluding
   `\t \n \r`) — e.g. > 5% — classify as **binary**. Binary still *opens*: we decode it with a
   **lossless** scheme so it round-trips (see 4.4).

Detection returns a `DetectedEncoding` (the choice) **plus** a `confidence` and whether a BOM was
present (so save can re-emit the BOM).

### 4.4 "Unknown/binary opens in a safe readable form" — the never-fails decoder

If a file is binary or the chosen legacy decode would lose bytes, decode with **ISO-8859-1
(Latin-1) as the fallback**: it is a **bijection** between the 256 byte values and U+0000–U+00FF,
so **every byte maps to exactly one scalar and back** — *lossless round-trip guaranteed*. This is
how we satisfy "opens in a safe readable form, never fails, no data loss for round-trippable
content." The UI shows it as e.g. "Binary (Latin-1)". When the user later "reopens with chosen
encoding," we re-run the open pipeline from the original `mmap` bytes (which we still hold), so
nothing is lost.

> **Round-trip rule:** the *only* decoder we promise is reversible is the byte we actually save
> back. For UTF-8/UTF-16 detected files we re-encode in that encoding; for the Latin-1 fallback we
> re-encode Latin-1. Because Latin-1 is total and bijective, binary files save back byte-identical.

### 4.5 Apple APIs you will use

- **`String(bytes:encoding:)`** and **`String.Encoding`** (`.utf8`, `.utf16LittleEndian`,
  `.utf16BigEndian`, `.isoLatin1`, `.windowsCP1252`). For UTF-16 *without* BOM use the explicit
  endian variants so you don't depend on host order. `String(bytes:encoding:)` returns `nil` if
  the bytes are invalid for that encoding — use that as a validity check too.
- **`Data(bytesNoCopy:count:deallocator:.none)`** to wrap the mapped pointer without copying when
  decoding the *sample* (don't copy 1 GB).
- **Atomic save (two options):**
  - *High-level:* `Data.write(to:options:.atomic)` — Foundation writes to a temp file in the same
    directory and `rename`s it. Simple, but it builds the whole `Data` in memory.
  - *Low-level (use this for large files / P11):* create a temp file in the **same directory** as
    the target (so `rename` is on the same volume → atomic), `write(2)` chunks to it, `fsync(2)`
    the temp fd, `close`, then `rename(2)` temp → target. Same-directory + `rename` is the POSIX
    atomic-replace idiom. Copy the original file's POSIX permissions/owner onto the temp before
    rename (`fchmod`, and `FileManager` attributes) so the saved file keeps its mode.
- **`FileManager`** for metadata: `isWritableFile(atPath:)`, `attributesOfItem(atPath:)`
  (`.posixPermissions`, `.modificationDate`, `.size`, `.immutable`/`uappnd`), and to detect
  read-only / locked files (P: "read-only files clearly marked, never silently overwritten").
- **External-change watch (two layers):**
  - *Primary:* **`DispatchSource.makeFileSystemObjectSource(fileDescriptor:eventMask:queue:)`**
    with mask `[.write, .extend, .delete, .rename, .attrib]`. Monitors the **open fd**. Gotcha:
    many editors save by atomic-replace (`rename` a new file over the old), which **invalidates
    the fd** — the source fires `.delete`/`.rename`, the inode is now stale, and you must **re-arm**
    on the new path.
  - *Fallback / robustness:* **`FSEventStream`** (`FSEventStreamCreate` watching the parent
    directory) catches the atomic-replace case cleanly because it watches the path, not the inode.
    Implement the `DispatchSource` fd monitor as primary and re-arm via the parent-dir watch.
- **Concurrency:** FileKit's open/save run off the main thread (PRP-00 §6). The open pipeline is an
  `actor` (`FileOpener`/`FileService`) and publishes progress via `AsyncStream`. The buffer is the
  PRP-01 `actor`; never touch it from the main thread synchronously.

### 4.6 Known gotchas checklist

- 0-byte file → don't `mmap`; make an empty buffer, default encoding UTF-8, default EOL LF.
- A file with **no** newline at all → EOL style is "none decided" → default to LF for save.
- A file whose **first** newline is CR but later ones are LF (mixed) → pick the **majority** style
  in the sample; record it; still normalize all to LF in memory.
- BOM bytes must be **stripped** from the in-memory buffer but **remembered** so save re-emits it.
- Re-encoding on save can be **lossy** if the user *changed* the buffer to contain characters the
  original encoding can't represent (e.g. typed an emoji into a Latin-1 file). Detect this
  (`String.data(using:allowLossyConversion:false)` returns `nil`) and **refuse + warn**, do not
  silently drop characters.
- `rename(2)` only atomic on the **same filesystem/volume** → temp must be in the target's dir.

---

## 5. Files

Create:

```
Editor/Sources/FileKit/
  EncodingDetector.swift      # BOM + heuristic → DetectedEncoding
  TextEncoding.swift          # encoding enum, String.Encoding mapping, BOM bytes
  LineEnding.swift            # EOL enum, detect, normalize-to-LF, denormalize-on-save
  OpenResult.swift            # value type returned by open: buffer + metadata + progress stream
  FileOpener.swift            # the streaming open pipeline (actor)
  AtomicWriter.swift          # low-level temp+fsync+rename(2) save
  FileSaver.swift             # save orchestration: encode + EOL restore + AtomicWriter + perms
  FileWatcher.swift           # DispatchSource fd monitor + FSEvents parent-dir re-arm
  FileService.swift           # public facade: open / reopen(encoding:) / save / watch
  FileKitError.swift          # typed errors (values, never fatalError)
Editor/Tests/FileKitTests/
  EncodingDetectorTests.swift
  LineEndingTests.swift
  OpenPipelineTests.swift
  AtomicSaveTests.swift
  FileWatcherTests.swift
  RoundTripTests.swift
```

Modify:

- `Editor/Package.swift` — add the `FileKit` library target (depends on `BufferKit`) and the
  `FileKitTests` test target.

---

## 6. Steps

### Step 1 — Wire the FileKit target into the package

**Goal:** FileKit compiles as an SPM module that can import BufferKit.

**Do:**
1. In `Editor/Package.swift`, add a `.target(name: "FileKit", dependencies: ["BufferKit"])`.
2. Add `.testTarget(name: "FileKitTests", dependencies: ["FileKit", "BufferKit"])`.
3. Create `FileKit/FileKitError.swift` with the typed error enum (filled in over later steps).

**Code sketch:**
```swift
// Package.swift (excerpt)
.target(name: "FileKit", dependencies: ["BufferKit"]),
.testTarget(name: "FileKitTests", dependencies: ["FileKit", "BufferKit"]),

// FileKitError.swift
public enum FileKitError: Error, Equatable {
    case notAFile(URL)
    case unreadable(URL, posixErrno: Int32)
    case lossyEncodingRefused(TextEncoding)   // user-changed bytes can't encode without loss
    case readOnly(URL)
    case saveFailed(URL, posixErrno: Int32)
    case disappeared(URL)
}
```

**Acceptance check:** `swift build --target FileKit` succeeds; `import BufferKit` resolves.

---

### Step 2 — `TextEncoding`: the encoding model + BOM table + Foundation mapping

**Goal:** one value type that names every encoding we support and knows its BOM and its
`String.Encoding`.

**Do:**
1. Create `TextEncoding.swift`.
2. Define `enum TextEncoding` with cases: `utf8`, `utf8BOM`, `utf16LE`, `utf16BE`, `utf32LE`,
   `utf32BE`, `windows1252`, `isoLatin1`.
3. `var bom: [UInt8]` returning the BOM bytes (empty for non-BOM forms).
4. `var stringEncoding: String.Encoding` mapping to Foundation.
5. `var displayName: String` (e.g. "UTF-8", "UTF-8 (BOM)", "UTF-16 LE", "Windows-1252",
   "Binary (Latin-1)").

**Code sketch:**
```swift
public enum TextEncoding: Sendable, Equatable {
    case utf8, utf8BOM, utf16LE, utf16BE, utf32LE, utf32BE, windows1252, isoLatin1

    public var bom: [UInt8] {
        switch self {
        case .utf8BOM:  return [0xEF, 0xBB, 0xBF]
        case .utf16LE:  return [0xFF, 0xFE]
        case .utf16BE:  return [0xFE, 0xFF]
        case .utf32LE:  return [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BE:  return [0x00, 0x00, 0xFE, 0xFF]
        default:        return []
        }
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE:        return .utf16LittleEndian
        case .utf16BE:        return .utf16BigEndian
        case .utf32LE:        return .utf32LittleEndian
        case .utf32BE:        return .utf32BigEndian
        case .windows1252:    return .windowsCP1252
        case .isoLatin1:      return .isoLatin1
        }
    }
}
```

**Acceptance check:** unit test asserts `TextEncoding.utf16LE.bom == [0xFF, 0xFE]` and
`TextEncoding.windows1252.stringEncoding == .windowsCP1252`.

---

### Step 3 — `EncodingDetector`: BOM check

**Goal:** detect a BOM from a byte prefix; return the encoding **and** the byte length to skip.

**Do:**
1. Create `EncodingDetector.swift`.
2. `struct DetectedEncoding { let encoding: TextEncoding; let bomLength: Int; let confidence: Double; let isBinary: Bool }`.
3. `static func bom(in prefix: UnsafeRawBufferPointer) -> DetectedEncoding?` — check UTF-32
   **before** UTF-16 (because `FF FE 00 00` starts with the UTF-16 LE BOM).

**Code sketch:**
```swift
static func bom(in p: UnsafeRawBufferPointer) -> DetectedEncoding? {
    func has(_ b: [UInt8]) -> Bool { p.count >= b.count && Array(p.prefix(b.count)) == b }
    if has([0x00,0x00,0xFE,0xFF]) { return .init(encoding:.utf32BE, bomLength:4, confidence:1, isBinary:false) }
    if has([0xFF,0xFE,0x00,0x00]) { return .init(encoding:.utf32LE, bomLength:4, confidence:1, isBinary:false) }
    if has([0xEF,0xBB,0xBF])      { return .init(encoding:.utf8BOM, bomLength:3, confidence:1, isBinary:false) }
    if has([0xFE,0xFF])           { return .init(encoding:.utf16BE, bomLength:2, confidence:1, isBinary:false) }
    if has([0xFF,0xFE])           { return .init(encoding:.utf16LE, bomLength:2, confidence:1, isBinary:false) }
    return nil
}
```

**Acceptance check:** test feeds each BOM prefix and asserts the right encoding + `bomLength`;
feeds `FF FE 00 00` and asserts **UTF-32 LE** (not UTF-16 LE).

---

### Step 4 — `EncodingDetector`: the uchardet-style heuristic

**Goal:** with no BOM, classify the sample as UTF-8 / UTF-16 LE/BE / Windows-1252 / ISO-8859-1 /
binary, per §4.3.

**Do:**
1. `static func heuristic(sample: UnsafeRawBufferPointer) -> DetectedEncoding`.
2. Implement, in order: `isValidUTF8`, `utf16ZeroParityScore`, `binaryScore`, `latin1VsCp1252`.
3. Decision flow exactly as §4.3 steps 1→4. Default fallback = `.isoLatin1` with `isBinary:true`
   if `binaryScore` is high (the never-fails decoder, §4.4).
4. Cap the sample at 256 KB (caller passes a bounded slice).

**Code sketch:**
```swift
static func heuristic(sample s: UnsafeRawBufferPointer) -> DetectedEncoding {
    let bin = binaryScore(s)                     // ratio of NUL + non-tab/nl/cr C0 bytes
    if isValidUTF8(s) && bin < 0.05 {
        return .init(encoding: .utf8, bomLength: 0, confidence: 0.9, isBinary: false)
    }
    if let utf16 = utf16ZeroParityScore(s) {     // returns .utf16LE/.utf16BE if zero-ratio > 0.3
        return .init(encoding: utf16, bomLength: 0, confidence: 0.7, isBinary: false)
    }
    if bin > 0.05 {                              // looks binary -> lossless Latin-1
        return .init(encoding: .isoLatin1, bomLength: 0, confidence: 0.5, isBinary: true)
    }
    let legacy = latin1VsCp1252(s)               // .windows1252 if 0x80..0x9F printable seen
    return .init(encoding: legacy, bomLength: 0, confidence: 0.6, isBinary: false)
}

// isValidUTF8: walk continuation bytes; reject overlong, surrogates D800..DFFF, > 10FFFF.
// utf16ZeroParityScore: count 0x00 at even vs odd indices over pairs; LE => odd zeros dominate.
```

**Acceptance check:** tests in `EncodingDetectorTests` classify: a UTF-8 sample with `é` →
`.utf8`; `41 00 42 00` → `.utf16LE`; `00 41 00 42` → `.utf16BE`; a buffer with smart-quote `0x93`
→ `.windows1252`; random bytes with NULs → `.isoLatin1, isBinary:true`.

---

### Step 5 — `LineEnding`: detect, normalize to LF, denormalize on save

**Goal:** the **one locked path** (PRP-00 §2): detect original EOL, store LF in the buffer, restore
original EOL on save. No conversion API beyond this.

**Do:**
1. Create `LineEnding.swift`. `enum LineEnding { case lf, crlf, cr }` with `var bytes: [UInt8]`.
2. `static func detect(in sample: UnsafeRawBufferPointer) -> LineEnding` — scan the sample,
   count CRLF / lone-CR / lone-LF, return the **majority** (default `.lf` if none found).
3. `static func normalizeToLF(_ data: Data) -> Data` — replace CRLF→LF and lone CR→LF. Used on the
   *decoded UTF-8 string bytes* before handing to the buffer.
4. `static func restore(_ data: Data, to style: LineEnding) -> Data` — on save, LF→original.
   For `.lf` this is identity (fast no-op path).

**Code sketch:**
```swift
public enum LineEnding: Sendable { case lf, crlf, cr
    public var bytes: [UInt8] { switch self { case .lf:[0x0A]; case .crlf:[0x0D,0x0A]; case .cr:[0x0D] } }
}

static func detect(in s: UnsafeRawBufferPointer) -> LineEnding {
    var crlf = 0, cr = 0, lf = 0; var i = 0
    while i < s.count {
        if s[i] == 0x0D { if i+1 < s.count && s[i+1] == 0x0A { crlf += 1; i += 2; continue }; cr += 1 }
        else if s[i] == 0x0A { lf += 1 }
        i += 1
    }
    if crlf >= cr && crlf >= lf && crlf > 0 { return .crlf }
    if cr > lf && cr > 0 { return .cr }
    return .lf
}
```

**Acceptance check:** `LineEndingTests` — CRLF sample → `.crlf`; CR-only → `.cr`; mixed majority
CRLF → `.crlf`; no newline → `.lf`. `restore(normalizeToLF(crlfData), to:.crlf)` round-trips to the
original bytes. `restore(_, to:.lf)` is identity (assert same `Data`).

---

### Step 6 — `OpenResult`: the value returned by an open

**Goal:** one `Sendable` value carrying the live buffer + all detected metadata + the progress
stream, so the app shows "detected UTF-8 · CRLF · read-only" without reaching into FileKit.

**Do:**
1. Create `OpenResult.swift`.
2. `struct OpenMetadata: Sendable { let url; let encoding: TextEncoding; let hadBOM: Bool; let lineEnding: LineEnding; let isBinary: Bool; let byteCount: Int; let isReadOnly: Bool; let confidence: Double; let modificationDate: Date? }`.
3. `struct OpenResult { let buffer: DocumentBuffer; let metadata: OpenMetadata; let progress: AsyncStream<OpenProgress> }`.
4. `enum OpenProgress: Sendable { case opened(byteCount: Int); case lineIndexed(upTo: Int); case completed }`.

**Acceptance check:** type compiles; a trivial test constructs `OpenMetadata` and reads back
`displayName` strings for the UI.

---

### Step 7 — `FileService.open` skeleton: mmap, stat, detect, build buffer (non-streaming first)

**Goal:** open a small/medium file end-to-end synchronously-internally, returning a usable buffer
with correct metadata. (Streaming added in Step 8.)

**Do:**
1. Create `FileService.swift` as `actor FileService`. Add `FileOpener` helper.
2. `func open(_ url: URL) async throws -> OpenResult`:
   a. `stat`/`FileManager` checks: exists, is a regular file (else `FileKitError.notAFile`), get
      size + `modificationDate` + `isWritableFile`.
   b. **0-byte** → empty buffer, encoding `.utf8`, EOL `.lf`, return.
   c. `let mapped = try MappedFile(openingAt: url)` (PRP-01).
   d. Take the detection sample = first `min(byteCount, 256 KB)` of the mapped region as an
      `UnsafeRawBufferPointer`.
   e. `let det = EncodingDetector.bom(in: sample) ?? EncodingDetector.heuristic(sample: sample)`.
   f. Detect line ending on the same sample.
   g. **Decode** the *full* mapped bytes (minus BOM length) with `det.encoding.stringEncoding` into
      a `String`; if it returns `nil`, fall back to `.isoLatin1` (never-fails, §4.4) and set
      `isBinary = true`.
   h. `let lfData = LineEnding.normalizeToLF(Data(decodedString.utf8))`.
   i. Build the `DocumentBuffer` from `lfData` (PRP-01 constructor) — the buffer now holds
      canonical UTF-8/LF.
   j. Assemble `OpenMetadata` and return `OpenResult`.

**Code sketch:**
```swift
public actor FileService {
    public func open(_ url: URL) async throws -> OpenResult {
        let attrs = try fileAttributes(url)            // size, modDate, writable; throws notAFile
        if attrs.size == 0 { return emptyResult(url, writable: attrs.writable) }

        let mapped = try MappedFile(openingAt: url)    // BufferKit / mmap(2)
        let det = mapped.withSamplePrefix(maxBytes: 256 * 1024) { sample in
            EncodingDetector.bom(in: sample) ?? EncodingDetector.heuristic(sample: sample)
        }
        let eol = mapped.withSamplePrefix(maxBytes: 256 * 1024) { LineEnding.detect(in: $0) }

        let body = mapped.bytes(droppingFirst: det.bomLength)   // UnsafeRawBufferPointer
        let decoded = String(bytes: body, encoding: det.encoding.stringEncoding)
        let (text, encoding, isBinary) = decoded.map { ($0, det.encoding, det.isBinary) }
            ?? (String(decoding: body, as: ISOLatin1.self), .isoLatin1, true)

        let lf = LineEnding.normalizeToLF(Data(text.utf8))
        let buffer = await DocumentBuffer(utf8LF: lf, backedBy: mapped)   // PRP-01
        let meta = OpenMetadata(url: url, encoding: encoding, hadBOM: det.bomLength > 0,
                                lineEnding: eol, isBinary: isBinary, byteCount: attrs.size,
                                isReadOnly: !attrs.writable, confidence: det.confidence,
                                modificationDate: attrs.modDate)
        return OpenResult(buffer: buffer, metadata: meta, progress: .finished)
    }
}
```

**Acceptance check:** `OpenPipelineTests` opens `Bench/corpus/small/*`, `utf16.txt`, `crlf.txt`,
`binary.bin` and asserts: correct `encoding`, correct `lineEnding`, buffer line count matches, and
`binary.bin` opens with `isBinary == true` and no throw.

---

### Step 8 — Make open **streaming / progressive** (P2)

**Goal:** a 1 GB file is usable < 1 s; full navigation < 3 s. Don't decode 1 GB before returning.

**Do:**
1. For files above a threshold (e.g. > 8 MB) do **not** decode the whole file before returning.
   Instead:
   a. Detect encoding + EOL from the sample (cheap, as in Step 7).
   b. Construct the `DocumentBuffer` **directly over the mmap** (PRP-01 supports a buffer whose
      original piece points into the mapped bytes). For **UTF-8/LF** files this needs *no*
      transcoding — the mapped bytes already are the buffer bytes, so "open" is O(sample).
   c. For non-UTF-8 or non-LF files, transcode **lazily/chunked** on a background `Task`, feeding
      the buffer incrementally, and publish `OpenProgress` via `AsyncStream` so the UI shows the
      head of the file immediately and the line index fills in behind it.
3. Return `OpenResult` as soon as the **first chunk** + metadata exist; keep filling via `progress`.
4. The PRP-01 line index is built incrementally; emit `.lineIndexed(upTo:)` as it advances.

**Code sketch:**
```swift
// Fast path: UTF-8 + LF + large -> zero-copy buffer over mmap, instant.
if det.encoding == .utf8 && eol == .lf && !det.isBinary {
    let buffer = await DocumentBuffer(mappedUTF8LF: mapped)     // no transcode, no copy
    return OpenResult(buffer: buffer, metadata: meta, progress: indexingStream(buffer))
}
// Slow path: transcode in 1 MB chunks on a Task, append to buffer, publish progress.
let (stream, cont) = AsyncStream<OpenProgress>.makeStream()
let buffer = await DocumentBuffer(empty: ())
Task.detached {
    var offset = det.bomLength
    while offset < mapped.byteCount {
        let chunk = mapped.slice(offset, length: min(1 << 20, mapped.byteCount - offset))
        let text  = decodeChunk(chunk, encoding) // handle char straddling chunk boundary!
        await buffer.append(LineEnding.normalizeToLF(Data(text.utf8)))
        offset += chunk.count
        cont.yield(.opened(byteCount: offset))
    }
    cont.yield(.completed); cont.finish()
}
return OpenResult(buffer: buffer, metadata: meta, progress: stream)
```

**Gotcha to call out in code comments:** when chunking a *multi-byte* encoding, a character can
straddle a 1 MB boundary — carry the trailing incomplete bytes into the next chunk's decode.

**Acceptance check:** perf test (Step in Tests) opens `Bench/corpus/huge.log` (1 GB UTF-8) and
asserts `open(...)` returns and the buffer answers `lineCount`/range reads for the first viewport
in **< 1 s** (P2), and `progress` reaches `.completed` with full nav in **< 3 s**.

---

### Step 9 — `reopen(with:)`: reinterpret bytes in a user-chosen encoding, no data loss

**Goal:** "reopen with a chosen encoding" when the guess is wrong, with no data loss for
round-trippable content (§3).

**Do:**
1. `func reopen(_ result: OpenResult, as encoding: TextEncoding) async throws -> OpenResult`.
2. Re-run the decode (Step 7 g–i) from the **same `MappedFile`** (still held in the buffer/result)
   using the chosen `encoding` instead of the detected one. The original bytes were never mutated,
   so no data is lost.
3. Return a fresh `OpenResult` with the new metadata (`encoding` = chosen, `confidence` = 1.0,
   user-selected flag set).

**Code sketch:**
```swift
public func reopen(_ r: OpenResult, as enc: TextEncoding) async throws -> OpenResult {
    let mapped = await r.buffer.mappedBacking            // original, untouched bytes
    let body = mapped.bytes(droppingFirst: enc.bom.count == 0 ? 0 : detectBOMLen(mapped, enc))
    guard let text = String(bytes: body, encoding: enc.stringEncoding) else {
        throw FileKitError.unreadable(r.metadata.url, posixErrno: 0)
    }
    let lf = LineEnding.normalizeToLF(Data(text.utf8))
    let buffer = await DocumentBuffer(utf8LF: lf, backedBy: mapped)
    var meta = r.metadata; meta.encoding = enc; meta.confidence = 1.0
    return OpenResult(buffer: buffer, metadata: meta, progress: .finished)
}
```

**Acceptance check:** `RoundTripTests` opens `utf16.txt` *forced* as `.isoLatin1` (wrong), then
`reopen(as: .utf16LE)` and asserts the text now decodes correctly — proving no data was lost by the
first wrong interpretation.

---

### Step 10 — `FileSaver`: encode buffer back out (encoding + original EOL), detect lossiness

**Goal:** turn the canonical UTF-8/LF buffer back into on-disk bytes in the **original** encoding
and **original** line-ending style, refusing lossy saves.

**Do:**
1. Create `FileSaver.swift`.
2. `func encodedBytesForSave(buffer:metadata:overrideEncoding:) async throws -> Data`:
   a. `let lfData = await buffer.contentsAsData()` (canonical UTF-8/LF, PRP-01).
   b. `let withEOL = LineEnding.restore(lfData, to: metadata.lineEnding)` (identity for `.lf`).
   c. Choose `enc = overrideEncoding ?? metadata.encoding`.
   d. If `enc` is UTF-8: `out = withEOL` (already UTF-8). Else decode UTF-8 → `String`, then
      `string.data(using: enc.stringEncoding, allowLossyConversion: false)`; if `nil`, throw
      `FileKitError.lossyEncodingRefused(enc)` (do **not** silently drop characters).
   e. Prepend `enc.bom` if `metadata.hadBOM` (or `enc == .utf8BOM`).
3. Note: when the user changes encoding (§3 "unless the user changed them"), pass `overrideEncoding`.

**Code sketch:**
```swift
func encodedBytesForSave(buffer: DocumentBuffer, metadata m: OpenMetadata,
                         overrideEncoding: TextEncoding? = nil) async throws -> Data {
    let lf = await buffer.contentsAsData()
    let withEOL = LineEnding.restore(lf, to: m.lineEnding)
    let enc = overrideEncoding ?? m.encoding
    var out: Data
    if enc.stringEncoding == .utf8 { out = withEOL }
    else {
        let s = String(decoding: withEOL, as: UTF8.self)
        guard let d = s.data(using: enc.stringEncoding, allowLossyConversion: false)
        else { throw FileKitError.lossyEncodingRefused(enc) }
        out = d
    }
    if m.hadBOM || enc == .utf8BOM { out = Data(enc.bom) + out }
    return out
}
```

**Acceptance check:** test loads `crlf.txt`, saves it (no change), and asserts saved bytes are
**byte-identical** to the original (CRLF restored, no encoding drift). Test that typing an emoji
into a Latin-1 doc then saving throws `lossyEncodingRefused`.

---

### Step 11 — `AtomicWriter`: temp + fsync + `rename(2)`, preserve perms, read-only guard (P11)

**Goal:** atomic, fast save (100 MB < 500 ms), never half-writes, never silently overwrites a
read-only file.

**Do:**
1. Create `AtomicWriter.swift`.
2. `func writeAtomically(_ data: Data, to url: URL, sourcePermissions: NSNumber?) throws`:
   a. Guard: if the target exists and `!FileManager.default.isWritableFile(atPath:)`, throw
      `FileKitError.readOnly(url)` **before** touching anything.
   b. Make a temp path in the **same directory**: `url.deletingLastPathComponent()/".\(uuid).tmp"`.
   c. `open(2)` the temp with `O_WRONLY|O_CREAT|O_TRUNC`, mode from `sourcePermissions` (default
      0644). `write(2)` in chunks (e.g. 4 MB) until done. Handle partial writes / `EINTR`.
   d. `fsync(2)` the temp fd (durability), then `close(2)`.
   e. `fchmod`/copy owner+permissions onto the temp so the result keeps the original mode.
   f. `rename(2)` temp → target (atomic same-volume replace). If `rename` fails, `unlink` the temp
      and throw `FileKitError.saveFailed(url, errno)`.
3. `FileService.save(...)` calls `FileSaver.encodedBytesForSave` then `AtomicWriter`.

**Code sketch:**
```swift
func writeAtomically(_ data: Data, to url: URL, mode: mode_t) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: url.path) && !fm.isWritableFile(atPath: url.path) {
        throw FileKitError.readOnly(url)
    }
    let tmp = url.deletingLastPathComponent()
        .appendingPathComponent(".\(UUID().uuidString).tmp")
    let fd = open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, mode)
    guard fd >= 0 else { throw FileKitError.saveFailed(url, posixErrno: errno) }
    defer { if fd >= 0 { close(fd) } }
    try data.withUnsafeBytes { raw in
        var off = 0
        while off < raw.count {
            let n = write(fd, raw.baseAddress!.advanced(by: off), raw.count - off)
            if n < 0 { if errno == EINTR { continue }
                       unlink(tmp.path); throw FileKitError.saveFailed(url, posixErrno: errno) }
            off += n
        }
    }
    if fsync(fd) != 0 { unlink(tmp.path); throw FileKitError.saveFailed(url, posixErrno: errno) }
    if rename(tmp.path, url.path) != 0 {
        unlink(tmp.path); throw FileKitError.saveFailed(url, posixErrno: errno)
    }
}
```

**Acceptance check:** test saves to a path, kills mid-... (simulate by checking the temp is gone
and target is whole); assert no `.tmp` left behind on success; assert saving over a `chmod 0444`
file throws `readOnly`. Perf test saves a 100 MB buffer in **< 500 ms** (P11).

---

### Step 12 — `FileWatcher`: external-change awareness (DispatchSource + FSEvents re-arm)

**Goal:** when the open file changes on disk, emit an event so the app can offer reload-or-keep.

**Do:**
1. Create `FileWatcher.swift`.
2. `func watch(_ url: URL) -> AsyncStream<FileChange>` where
   `enum FileChange { case modified, deleted, renamed, attributesChanged }`.
3. **Primary:** `open(url, O_EVTONLY)`, make a
   `DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write,.extend,.delete,.rename,.attrib], queue: ...)`. In the handler, map the mask to `FileChange` and yield.
4. **Atomic-replace re-arm:** on `.delete`/`.rename` the fd is stale (most editors save by replace).
   Cancel the source, close the fd, and **re-open + re-arm** on the same path after a short delay;
   if the path now resolves to a new inode, treat as `.modified`. Back this with an
   **`FSEventStream`** watching the **parent directory** so replacements are caught reliably.
5. `FileService` compares the new on-disk `modificationDate` to the open `OpenMetadata.modDate`;
   only surfaces a "changed" event if they differ (ignore self-saves: suppress the watcher around
   our own `AtomicWriter.rename`).

**Code sketch:**
```swift
public func watch(_ url: URL) -> AsyncStream<FileChange> {
    AsyncStream { cont in
        let fd = open(url.path, O_EVTONLY)
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write,.extend,.delete,.rename,.attrib], queue: queue)
        src.setEventHandler { [weak self] in
            let f = src.data
            if f.contains(.delete) || f.contains(.rename) {
                cont.yield(.modified)            // atomic replace: re-arm on parent dir
                self?.rearm(url, cont)
            } else if f.contains(.write) || f.contains(.extend) { cont.yield(.modified) }
            else if f.contains(.attrib) { cont.yield(.attributesChanged) }
        }
        src.setCancelHandler { close(fd) }
        cont.onTermination = { _ in src.cancel() }
        src.resume()
        // plus: FSEventStream on url.deletingLastPathComponent() for replace robustness
    }
}
```

**Acceptance check:** `FileWatcherTests` writes a file, starts the watcher, then (a) appends to it
→ asserts `.modified` received; (b) atomically replaces it (write temp + rename) → asserts a
`.modified` is still received after re-arm; (c) asserts our own save (suppressed window) does **not**
emit.

---

## 7. Tests

All under `Editor/Tests/FileKitTests/`. One `XCTestCase` per type (PRP-00 §6).

- **`EncodingDetectorTests.swift`** — BOM table (each BOM + the UTF-32-vs-UTF-16-LE precedence);
  heuristic on UTF-8/`é`, UTF-16 LE/BE without BOM, Windows-1252 smart quotes, ISO-8859-1, and
  random-binary → `isBinary`.
- **`LineEndingTests.swift`** — detect LF/CRLF/CR/mixed/none; `normalizeToLF` then `restore`
  round-trips for each style; `.lf` restore is identity.
- **`OpenPipelineTests.swift`** — open every `Bench/corpus` file: correct encoding + EOL + line
  count; `binary.bin` opens without throwing and `isBinary == true`; 0-byte file → empty buffer.
- **Perf P2 (in `OpenPipelineTests`)** — `measure {}` opening `huge.log` (1 GB): first viewport
  read **< 1 s**, `.completed` (full nav) **< 3 s**.
- **`AtomicSaveTests.swift`** — round-trip byte-identity (open→save unchanged == original) for
  `crlf.txt` and a UTF-16 file; no leftover `.tmp` on success; `chmod 0444` target → `readOnly`;
  lossy emoji-into-Latin-1 → `lossyEncodingRefused`.
- **Perf P11 (in `AtomicSaveTests`)** — save 100 MB buffer atomically **< 500 ms**.
- **`FileWatcherTests.swift`** — append→`.modified`; atomic-replace→`.modified` after re-arm;
  self-save suppressed.
- **`RoundTripTests.swift`** — `reopen(as:)` recovers a wrongly-guessed file with no data loss;
  binary file saves back **byte-identical** (Latin-1 bijection).

---

## 8. Definition of done

- [ ] `FileKit` target builds; `FileKitTests` all green (`swift test --filter FileKitTests`).
- [ ] BOM + heuristic detect UTF-8, UTF-16 LE/BE, Windows-1252, ISO-8859-1, and binary correctly.
- [ ] Detected encoding + confidence + line-ending + read-only flag are surfaced in `OpenMetadata`.
- [ ] `reopen(as:)` reinterprets from the original mmap with **no data loss** (RoundTripTests pass).
- [ ] Line endings: detect on open, **LF in buffer**, original style restored on save; **no
      conversion UI / modes** added (PRP-00 §2 honored).
- [ ] Save is **atomic** (temp + `fsync` + `rename(2)`), preserves encoding + EOL + permissions,
      refuses lossy re-encode, and refuses/marks read-only files.
- [ ] Open is **streaming**: large files usable before full scan; progress via `AsyncStream`.
- [ ] External-change watch (DispatchSource fd + FSEvents parent-dir re-arm) emits change events
      and ignores self-saves.
- [ ] **P2** met: 1 GB open usable < 1 s, full nav < 3 s.
- [ ] **P11** met: 100 MB atomic save < 500 ms.
- [ ] Public API has one-line `///` docs; no `fatalError` on any file input (PRP-00 §6).
- [ ] Seam documented: `FileService` is the only public facade the app calls.

---

## 9. Manual verification

Run from `Editor/`:

```bash
# 1. Build + unit tests
swift build
swift test --filter FileKitTests

# 2. Generate corpus if not present (PRP-01's generator)
swift run -c release bench-corpus   # produces Editor/Bench/corpus/*

# 3. P2 — open a 1 GB file, see usable < 1 s / full < 3 s
swift test --filter OpenPipelineTests/testOpenHugeLogMeetsP2 -c release
#   -> prints "usable: <Xms>  completed: <Yms>"  (X < 1000, Y < 3000)

# 4. P11 — atomic 100 MB save < 500 ms
swift test --filter AtomicSaveTests/testSave100MBMeetsP11 -c release
#   -> prints "save: <Xms>"  (X < 500)

# 5. Encoding sanity by eye
swift test --filter EncodingDetectorTests -c release
#   -> all green: utf16.txt -> .utf16*, binary.bin -> isBinary

# 6. Watch behaves: in two terminals
#    A) run a small harness that opens small/a.txt and prints FileChange events
#    B) `echo more >> Editor/Bench/corpus/small/a.txt`  -> harness prints ".modified"
#    B) `cp other.txt tmp && mv tmp Editor/Bench/corpus/small/a.txt` (atomic replace)
#       -> harness still prints ".modified" (re-arm worked)
```

**Success =** all filters green, P2 and P11 numbers under target, the round-trip tests prove
byte-identity, and the watcher harness reports both plain edits and atomic replacements.
