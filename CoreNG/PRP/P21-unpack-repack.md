# PRP P21 — Unpack & Repack

**Section:** Open, run & convert  ·  **CoreNG status:** MISSING (difficulty 3/5)

---

## 1. What it is (user-facing)

Many modern files are really ZIP archives. CodeDraft unzips them, lets you edit inside, then zips them back up.

- Open a `.zip`, `.docx`, `.jar`, `.apk`, `.epub`, etc.
- The archive is unpacked to a sibling `.extracted/` folder
- The best focus file opens in the editor for immediate editing
- A "Repack" command zips the folder back into the original archive

---

## 2. Legacy (v1) implementation

**Unpack** — `CodeDraft/Sources/Document/BinaryFileExtractor.swift`
- `BinaryFileExtractor.extract(_ url: URL, kind: BinaryKind) async -> ExtractionResult`
- ZIP path: `extractArchive(url:destination:fallbackToTar:)` → `/usr/bin/ditto -xk`
- gzip: `extractGzip` (tar.gz → tar, plain .gz → gunzip stream to disk)
- bzip2/tar/7z/rar/xar: `extractArchive(..., fallbackToTar: true)` → tries ditto then tar
- Destination: sibling `<name>.extracted/` or `~/Library/Caches/SmartBinaryOpen/<hash>/` if not writable
- Reuse semantics: existing non-stale `.extracted/` is returned immediately; stale (failure-only) is deleted and re-extracted

**Focus file selection** — `BinaryFileExtractor.pickFocusFile(in:) -> URL?`
- 10-priority chain from `_readable/` artifacts down to raw first non-binary file (see P20 §2)

**Sub-classification after ZIP** — `BinaryFileDetector.classifyDocument(extractedFolder:ext:)`
- Distinguishes OOXML / ODF / iWork / genericZip by inner structure
- Triggers `OfficeDocumentReader.makeReadable` for office ZIPs (P22), leaving `_readable/` artifacts alongside raw XML

**Office ZIP detection chain:**
```
ZIP extracted → BinaryFileDetector.classifyDocument → if office class → OfficeDocumentReader.makeReadable
                                                      → if .genericZip → no readable/ artifacts
```

**Repack (zip back)** — v1 implementation in `DocumentController` (or `DocumentWindowController`):
- User chooses "Repack" from a menu item / toolbar; searches for parent `*.extracted/` folder
- Runs `/usr/bin/ditto -ck --sequesterRsrc <folder> <original>` to recreate the archive
- Preserves macOS resource forks (Ditto flag) for .docx/.zip compatibility

**DirectoryDocument** — `CodeDraft/Sources/Document/DirectoryDocument.swift`
- Opened for extracted folder; hosts multiple child `DataDocument` objects (one per opened inner file)
- Save-all / revert path triggers repack for office documents

---

## 3. Current state in CoreNG

**Nothing ported.** CoreNG has:
- `BinaryProbe.isBinary` (bool detector) — no archive extraction
- `ExtractionInterceptor` — for binary hits, only emits `BinaryProbe.readableFallback` text stub
- `OpenOutcome` — no `.openFolder` case; can't represent "open this extracted folder as a project"
- No `ditto`/`tar` invocation anywhere in `Features/`
- No repack command

**Blockers for the full vision:**
- **Project mode (P02)** — folder/multi-file view is needed to let users browse and edit the extracted tree. Until P02 exists, only the focus file can open; repack must act on the full `.extracted/` folder, not just the focus file.
- **`OpenOutcome.openFolder`** — not yet in `HostKit/OpenRouter.swift`

**What can be done before P02:**
- Unpack + open focus file (single-file path, `.openText(focusFile)` — fully implementable now)
- Repack command on the focus-file window (since the `.extracted/` parent folder is always recoverable from the file's URL)

---

## 4. Implementation plan to parity

### Phase 1 — Unpack → focus-file open (before P02)

This phase is a prerequisite of P20 Step C. The two PRPs share `NGArchiveExtractor`; implement it once in P20 and reference it here.

**Step 1** — Create `Features/Extraction/NGArchiveExtractor.swift` (see P20 §4 Step C):
- `struct NGArchiveExtractor` + `NGExtractionResult`
- Handles `.zip` (ditto), `.gzip` (tar.gz or stream gunzip), `.bzip2`/`.tar`/`.sevenZip`/`.rar`/`.xar` (ditto then tar fallback)
- After ZIP: calls `OfficeDocumentClassifier.classify` → if office class, calls `OfficeExtractor.makeReadable` (already exists)
- `pickFocusFile(in:)` — 10-priority chain

**Step 2** — In `ExtractionInterceptor.intercept(_:)`, route archive kinds:
```swift
let kind = NGBinaryClassifier.classify(url)
if kind.isArchive {
    let result = await NGArchiveExtractor().extract(url, kind: kind)
    switch result {
    case .success(_, let focus): return .openText(focus)
    case .failure(let note):     return .openTransformed(temp: note, displayName: …, syntax: nil)
    }
}
```

The focus file opens in a normal text window. Its URL path contains `.extracted/`, which is enough context for the repack command.

### Phase 2 — Repack command

**Step 3** — Add `repack.archive` to `CommandRegistry` from `ExtractionFeature.registerApp`:

```swift
Command(
    id: "repack.archive",
    title: "Repack Archive",
    subtitle: "Zip the extracted folder back into the original archive",
    symbolName: "archivebox.fill",
    isEnabled: { NGArchiveExtractor.canRepack(NSApp.keyWindow?.representedURL) },
    run: { ExtractionFeature.repackFrontDocument() }
)
```

**Step 4** — `NGArchiveExtractor.canRepack(_ url: URL?) -> Bool`
- Returns `true` when `url` is inside a `*.extracted/` folder (same logic as `SmartRunner.originalURL(forExtractedURL:)`)

**Step 5** — `repackFrontDocument()`:
```swift
guard let url = NSApp.keyWindow?.representedURL,
      let extractedFolder = /* walk up to *.extracted dir */,
      let originalURL = extractedFolder.deletingPathExtension() /* strip .extracted */
else { return }

// Save all open documents first
await saveAllDocumentsInFolder(extractedFolder)

// Re-zip using ditto
let r = await ExtractionProcessRunner.run(
    executable: "/usr/bin/ditto",
    arguments: ["-ck", "--sequesterRsrc", "--keepParent",
                extractedFolder.path, originalURL.path]
)
// Show result banner via RunnerBannerView or a new ExtractionBannerView
showBanner(r.exitCode == 0 ? "Repacked → \(originalURL.lastPathComponent)" : "Repack failed")
```

> `--sequesterRsrc` preserves macOS resource forks needed for correct `.docx` / `.pages` round-trips.
> `--keepParent` is omitted if we want the zip to contain the *contents* of the folder, not the folder itself — match v1 behavior.

### Phase 3 — Folder open (depends on P02)

When P02 (Project mode) is implemented:
- Add `OpenOutcome.openFolder(URL, displayName: String)` to `HostKit/OpenRouter.swift`
- Update `NGArchiveExtractor` to emit `.openFolder` for non-office ZIPs with multiple notable files
- `OpenCoordinator` handles `.openFolder` by opening a project window

---

## 5. Test scenarios

1. **Open `.zip` with text files** → ditto extracts, `pickFocusFile` returns best match, file opens
2. **Open `.tar.gz`** → tar decompresses, focus file opens
3. **Open `.jar` (genericZip)** → extracted, `Main.java` or `MANIFEST.MF` opened
4. **Open `.epub`** → extracted, `OEBPS/content.opf` or first `.html` opened
5. **Open same `.zip` twice** → second open reuses `.extracted/` (no re-extraction)
6. **Stale `.extracted/` (only failure note)** → re-extracted on next open
7. **Repack** — after editing a file inside `.extracted/`, run "Repack Archive" → `ditto -ck` runs, original archive updated, banner confirms
8. **Repack on non-extracted file** → command disabled (greyed out)
9. **Non-writable destination** → falls back to cache dir, extraction still succeeds
10. **Office ZIP (`.docx`)** → after ZIP extraction, `OfficeExtractor.makeReadable` runs, `_readable/document.txt` is focus — flows into P22
