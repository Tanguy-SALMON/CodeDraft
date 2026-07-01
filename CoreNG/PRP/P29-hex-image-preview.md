# PRP P29 — Hex ⇄ Picture (live image preview over the hex view)

**Section:** Open, run & convert · **CoreNG status:** MISSING (difficulty 4/5) · **Builds on:** [[P23-peek-binary-hex]], [[P14-minimap]] (mount pattern)

---

## 0. One line

Any picture opens as a **hex dump by default**; one tap on a **contextual toolbar switcher** renders the real image — and if you edit the raw bytes, the picture re-renders live, showing **glitched pixels** wherever your edit broke the format.

---

## 1. What it is — think Apple (user-facing)

### The moment
You open `logo.png`. Because it's binary, CodeDraft shows the **hex view** — `offset · hex bytes · ASCII`, exactly as today. Nothing new so far.

But now, in the **top-right of the toolbar**, a single new control has quietly faded in: a small **`photo` glyph**. It only appears for files CodeDraft can decode as an image — it is *contextual*, present for `logo.png` and absent for `database.db`. Its tooltip reads **"Show Picture."**

You click it. The hex text doesn't disappear abruptly — the **picture cross-fades in over it** (120 ms, ease-out), centered on a soft, checkerboarded backdrop (the classic "transparency" board, so PNGs with alpha read correctly). The toolbar glyph **morphs** from `photo` to `chevron.left.forwardslash.chevron.right` (a "code" glyph), tooltip now **"Show Hex."** The window feels like it turned the same object over in your hand — same document, two faces.

### The layout (Preview mode)
```
┌───────────────────────────────────────────────┐
│  [C] [◧]  New  Open  Save  Run   …   [</>]  ⚙︎ │  ← toolbar; [</>] = the contextual switcher
├───────────────────────────────────────────────┤
│                                                 │
│        ▚▚▚  (checkerboard backdrop)  ▚▚▚         │
│         ┌───────────────────────┐               │
│         │                       │               │
│         │     the rendered      │   ← image, aspect-fit, max 1:1 (never upscales past 100 %
│         │       picture         │               │     unless you zoom), drop-shadowed card
│         │                       │               │
│         └───────────────────────┘               │
│                                                 │
│   PNG · 1024×1024 · 8-bit RGBA · 41 KB          │  ← a slim, frosted info pill, bottom-center
└───────────────────────────────────────────────┘
```

- **Backdrop:** subtle checkerboard so alpha is legible; tinted to the active theme (very low contrast, never garish).
- **Image card:** aspect-fit, centered, with a 1 px hairline border + soft shadow so it floats above the backdrop. Fits by default; scroll-to-zoom and ⌘0 (fit) / ⌘1 (100 %) later (Phase 3, optional).
- **Info pill:** frosted `.hudWindow` material, bottom-center, auto-hides after 2.5 s of no interaction, reappears on mouse-move. Shows `FORMAT · W×H · depth/space · file size`.
- **Everything animates:** the switcher glyph morphs, the image cross-fades, the info pill slides up 6 px as it fades in. Muted, fast, Apple-quiet.

### Editing the bytes → the picture reacts
Switch back to **Hex** (`</>`). Change one byte in the middle of the image's pixel data — say `A3` → `FF`. As soon as the edit lands (the same debounce the buffer already uses), flip to **Preview**: the picture now shows a **horizontal streak of wrong-colored pixels** from that offset onward — the visible signature of a broken scanline. You didn't get an error dialog; you got the *truth of the bytes*.

Push it further — delete the PNG's `IDAT` CRC or truncate the stream. The decoder can no longer produce a clean image, so CodeDraft falls back to a **raw-byte pixel field**: every byte painted as a pixel, producing the unmistakable **"TV static / datamosh"** look. A small amber **`exclamationmark.triangle` badge** appears in the corner of the card with the tooltip **"Decode failed — showing raw bytes."** The picture is never blank; corruption is *shown*, not hidden.

### Why this is the right shape
- **Default hex, opt-in picture** — respects that CodeDraft is a *code/bytes* tool first; the image is a lens you reach for, not the default.
- **Contextual control** — the switcher exists only when it's meaningful; the toolbar stays clean for non-images.
- **Bytes are the source of truth** — the picture is a *projection* of the same bytes the hex shows, so edit→render is honest and every format "just works."
- **Corruption is a feature** — showing glitch pixels turns CodeDraft into a tiny reverse-engineering / glitch-art bench.

---

## 2. How it works (architecture)

### 2.1 The key realization — one buffer, two projections
From the render-pipeline research:

- A binary file is routed by `resolvePolicy` → `viewMode: .hex`, `tier: .scan` → **ViewportSurface** (`AppShell/ViewportSurface.swift`).
- The hex text is **not stored**; `ProfileKit/Engines/ScanEngine.swift → renderHex(viewport:budget:)` **projects** the raw bytes of `ctx.buffer` (`BufferKit/DocumentBuffer.swift`) into `OFFSET  HH … HH  ASCII` lines on demand.
- Therefore **`ctx.buffer` holds the real image bytes.** The hex view and the picture are *two projections of the same bytes*:

```
                 ┌──────────────────────────┐
   ctx.buffer ──►│  raw image bytes (truth) │
   (DocumentBuffer)└───────────┬────────────┘
                     │                     │
        ScanEngine.renderHex        CGImageSource decode
                     │                     │
              hex text lines         CGImage / raw pixels
             (ViewportSurface)      (P29 ImagePreview overlay)
```

- Edits flow `DocumentView → LiveEditController → EditSession → DocumentBuffer`, and every applied edit yields a `TextChange` batch on **`ctx.changes.stream`** (`HostKit/TextChange.swift`). The preview subscribes to that stream and re-decodes. **No new edit plumbing is required** — the preview is a pure observer of bytes that already change.

> **Phase-2 caveat (byte-accurate hex editing).** `ScanEngine` is a *one-way* bytes→hex projection; the viewport is currently read-mostly. Making a hex *nibble edit* map back to a *byte* edit is the hard part and is scoped as **Phase 2** (§3.4). Phases 0–1 (contextual switcher + live read-only preview that already re-renders on any buffer mutation) ship first and are independently valuable.

### 2.2 New pieces
| Piece | Kind | Where |
|---|---|---|
| `HexImageFeature` | `AppFeature` | `Features/HexImage/HexImageFeature.swift` |
| `HexImageController` | per-document controller | same file |
| `ImageDecoder` | pure decode + corruption fallback | `Features/HexImage/ImageDecoder.swift` |
| `ImagePreviewView` | SwiftUI preview (card, checkerboard, pill, badge) | same folder |
| `editorPaneOverlay` seam | `(() -> NSView?)?` on `WindowSurfaces` | `HostKit/Surfaces.swift` |
| contextual toolbar item `tbPeek` | `NSToolbarItem` | `AppShell/EditorWindowController.swift` |
| `hexImage.toggle` command | palette + ⌃⌘I | `HexImageFeature.registerApp` |

### 2.3 Image decoding + corruption model (`ImageDecoder`)
Use **ImageIO** (`CGImageSource`) so every format ImageIO knows works for free: PNG, JPEG, GIF, TIFF, BMP, HEIC/HEIF, WebP, ICO, ICNS, camera RAW, etc. Format list = `CGImageSourceCopyTypeIdentifiers()`.

```swift
enum DecodeResult {
    case ok(CGImage, meta: ImageMeta)              // clean decode
    case partial(CGImage, meta: ImageMeta)          // decoder returned an incomplete image
    case corrupt(rawField: CGImage, note: String)   // structured decode failed → raw-byte pixel field
}
```

Decision ladder (tolerant by design):
1. `CGImageSourceCreateWithData(data, [kCGImageSourceShouldCache: false])`.
2. Check `CGImageSourceGetStatusAtIndex`:
   - `.complete` → `.ok`.
   - `.incomplete` / `.readingHeader` / `.invalidData` but an image is still producible → `.partial` (ImageIO commonly returns a partially-decoded raster for truncated JPEG/PNG — that *is* the glitch streak).
3. If no `CGImage` at all → **raw-byte pixel field**: interpret the bytes as pixels and build a CGImage directly, so there is always something on screen:
   - `side = max(1, floor(sqrt(byteCount / bytesPerPixel)))`, `bytesPerPixel = 4` (RGBA) — pad/truncate to `side*side*4`.
   - `CGContext(data:width:height:bitsPerComponent:8, bytesPerRow:, space: sRGB, bitmapInfo: premultipliedLast)` wrapping the byte array → `makeImage()`.
   - This is deterministic "static" — the datamosh look — and is *format-independent*, satisfying "works with every picture format" even when the format is unknowable.
4. `ImageMeta` = width, height, bit depth, color model (`CGImageSourceCopyPropertiesAtIndex`), UTType, byte count.

**Eligibility (is this an image at all?):** `CGImageSourceCreateWithData` succeeds *or* the file UTI conforms to `UTType.image`. Read only the first `min(byteLength, 32 MB)` for the eligibility probe (guard huge files). The contextual switcher appears iff eligible.

### 2.4 Contextual toolbar switcher
- New identifier `tbPeek` ("peek"), inserted into `toolbarDefaultItemIdentifiers` right before `tbAppearance`, but the item is only *populated* (and visible) when the front document is image-eligible.
- `HexImageController` sets window state and calls a small hook on the window controller to **insert/remove** the item live via `NSToolbar.insertItem(withItemIdentifier:at:)` / `removeItem(at:)` (mirrors how `pinToolbarItem` is held weakly).
- Glyph is **stateful**: `photo` while showing hex (→ "Show Picture"), `chevron.left.forwardslash.chevron.right` while showing picture (→ "Show Hex"). Swapping the image animates via a quick `NSImage` cross-set (or `contentTransition` on a hosted SwiftUI label in Phase 3).

### 2.5 Overlay mounting
Add one seam so the preview can cover exactly the editor pane (not the whole window, not just a slot):

```swift
// HostKit/Surfaces.swift
/// The editor pane's container view (centerContainer). Full-pane overlays (image preview) mount
/// here, pinned to its bounds, so they cover the hex/text without covering toolbar or sidebar.
public var editorPaneOverlay: (() -> NSView?)?
```
Filled in `EditorWindowController.buildUI`: `ctx.surfaces.editorPaneOverlay = { [weak centerContainer] in centerContainer }`.

`HexImageController` mounts an `NSHostingView(rootView: ImagePreviewView(model:))` into that view, pinned to all four edges, **hidden by default** (`isHidden = true` / alpha 0). Toggling animates alpha 0↔1 and flips `isHidden`. The hex viewport stays mounted underneath — toggling is instant and preserves scroll position.

---

## 3. Implementation plan

### Phase 0 — Seam + scaffolding
1. **`HostKit/Surfaces.swift`** — add `editorPaneOverlay: (() -> NSView?)?`.
2. **`EditorWindowController.buildUI`** — after the split is built, capture `centerContainer` weakly:
   `ctx.surfaces.editorPaneOverlay = { [weak centerContainer] in centerContainer }`.
3. **`Features/FeatureBootstrap.swift`** — append `HexImageFeature()` to `makeFeatures()` (one line; AppShell otherwise untouched).

### Phase 1 — Read-only picture preview + contextual switcher (MVP, ships alone)

4. **`Features/HexImage/ImageDecoder.swift`** — pure struct implementing §2.3. No AppKit view code; returns `CGImage` + `ImageMeta`. Unit-testable with `swiftc` harness.

5. **`Features/HexImage/HexImageFeature.swift`**
   - `registerApp`: register command `hexImage.toggle` (title "Show Picture / Show Hex", symbol `photo`, run → toggle front doc).
   - `wireDocument(ctx, info)`: create `HexImageController`; store keyed by `ObjectIdentifier(ctx.buffer)`; clean up on `.willClose` (copy the Minimap lifecycle pattern exactly).

6. **`HexImageController`**
   - On init: read head bytes (`ctx.buffer.read(byteRange: 0..<min(byteLength, 32 MB))`), run `ImageDecoder.isImage`. If not an image → do nothing (no toolbar item, no overlay). If image → tell the window controller to **insert `tbPeek`**, mount the (hidden) preview overlay, decode once, populate `ImagePreviewModel`.
   - `toggle()`: flip `showingImage`; animate overlay alpha; ask WC to update the toolbar glyph/tooltip; when showing, ensure the latest decode is applied.
   - Subscribe to `ctx.changes.stream`: on any batch, **debounce 150 ms**, re-read bytes, re-decode, update the model (only actually re-render if `showingImage`, but keep a dirty flag so switching to image is instant + fresh). This is the "edit hex → picture updates" path (works today for any buffer mutation; full nibble-editing is Phase 2).

7. **`ImagePreviewView` (SwiftUI)** — checkerboard backdrop, aspect-fit image card with hairline + shadow, frosted auto-hiding info pill, amber corruption badge for `.partial`/`.corrupt`. Theme-tinted via the existing `ThemeProvider` (accent + background), matching Minimap's theme subscription.

8. **`EditorWindowController`** — add `tbPeek` identifier + `peekItem(_:)` builder (stateful glyph, `target: self`, `action: #selector(togglePeek)`); `togglePeek` runs `appContext.commands.command(id: "hexImage.toggle")?.run()`. Add public helpers `showPeekItem()` / `hidePeekItem()` / `setPeekShowingImage(_:)` that the controller calls. Add **View → Show Picture (⌃⌘I)** menu item in `MainMenuBuilder` (parity with Minimap's ⌃⌘M).

### Phase 2 — Byte-accurate hex editing → live glitch
9. Make the scan/hex projection **editable at byte granularity**. Two options, pick in build:
   - **(a) Hex-cell editor:** give `ScanEngine`/viewport a reverse map (line+column → byte offset + nibble) so typing a hex digit issues a single-byte `EditCommand` on `EditSession` (overwrite semantics, not insert). Cleanest UX, more work in RenderKit — must respect [[feedback-protect-perf-core]] (touch only the scan path, re-run BenchKit).
   - **(b) Editable ASCII/hex text buffer:** allow edits to the projected text and parse `HH` tokens back to bytes on debounce, rebuilding the byte buffer. Simpler, but loses precise offset mapping and undo granularity.
   - Recommendation: **(a)**, overwrite-mode hex cells; it's what a real hex editor does and keeps `ctx.buffer` authoritative.
10. Preview already reacts via `ctx.changes.stream` — once (a) lands, editing a nibble re-renders the picture with the glitch. No preview changes needed.

### Phase 3 — polish (optional)
11. Zoom (scroll + ⌘0 fit / ⌘1 100 %), pan when zoomed.
12. Animated glyph morph via SwiftUI `contentTransition(.symbolEffect)` in a hosted toolbar label.
13. GIF/animated formats: show frame 0 by default, a tiny play control to step frames (`CGImageSourceGetCount`).
14. "Save picture as…" export of the decoded image.

---

## 4. APIs used (no guessing)
- **Read bytes:** `ctx.buffer.read(byteRange:) async throws -> [UInt8]`, `ctx.buffer.byteLength` (`BufferKit/DocumentBuffer.swift`).
- **Observe edits:** `for await batch in ctx.changes.stream` where batch is `[TextChange]` (`HostKit/TextChange.swift`).
- **Mount overlay:** new `ctx.surfaces.editorPaneOverlay` → `NSHostingView` pinned to bounds (pattern: `MinimapController.mountOverlay`).
- **Decode:** `CGImageSourceCreateWithData`, `CGImageSourceCreateImageAtIndex`, `CGImageSourceGetStatusAtIndex`, `CGImageSourceCopyPropertiesAtIndex`, `CGImageSourceCopyTypeIdentifiers`; raw fallback via `CGContext(data:...)` + `makeImage()`.
- **Toolbar:** `NSToolbar.insertItem(withItemIdentifier:at:)`, `removeItem(at:)`, weak-held `NSToolbarItem` (pattern: `pinToolbarItem`).
- **Command:** `appContext.commands.register([Command(...)])` / `.command(id:)?.run()`.

---

## 5. Test scenarios
1. **PNG (RGBA)** → toolbar `photo` appears; toggle shows the image on a checkerboard; alpha is transparent (board shows through). Info pill: `PNG · 1024×1024 · 8-bit RGBA · …`.
2. **JPEG** → renders; toggling back to hex preserves scroll offset.
3. **HEIC / WebP / TIFF / BMP / GIF / ICO** → each shows the picture (ImageIO formats "just work").
4. **Non-image binary (`.db`, Mach-O, `.bin`)** → **no** `photo` toolbar item (contextual absence). Hex only.
5. **Text file / source code** → no toolbar item, no overlay (not routed to hex at all).
6. **Edit one pixel byte in hex, switch to picture** → a colored streak appears from that offset; no error dialog.
7. **Truncate the image (delete tail bytes)** → `.partial` render (image cut off / garbled bottom) with amber badge.
8. **Corrupt the header magic** → structured decode fails → **raw-byte static field** shown + "Decode failed — showing raw bytes" badge. Never blank.
9. **Empty file** → not image-eligible; no toolbar item.
10. **Huge image (e.g. 60 MB TIFF)** → eligibility probe reads ≤32 MB; decode is off the main thread; UI never blocks; if over budget, show raw-field fallback with a "large file" note.
11. **Toggle spam (rapid ⌃⌘I)** → no flicker, no leaked hosting views (mount guarded like Minimap).
12. **Two image windows open** → switcher is per-window; toggling one never affects the other (per-document controller keyed by buffer).
13. **Theme switch while in Preview** → checkerboard + pill re-tint live.
14. **Close the window while decoding** → controller removed on `.willClose`; no crash, no dangling task.
15. **Live edit while Preview is showing** → editing bytes (Phase 2) re-renders the picture within ~150 ms of the edit.

---

## 6. Non-goals / guardrails
- Not a full image *editor* (no brush/filters) — it renders bytes, it doesn't paint.
- Phase 1 preview is **read-only** decode; it re-renders on *any* buffer mutation but true nibble-level hex editing is Phase 2.
- Must honor [[feedback-protect-perf-core]]: Phase 1 lives entirely in `Features/` + one `Surfaces` seam + toolbar glue; only Phase 2 touches the scan/RenderKit path, and only there, with a BenchKit re-run.
- Decode + eligibility probing run **off the main thread**; the main thread only receives a finished `CGImage`.
