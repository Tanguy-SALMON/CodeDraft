# UX-03 — Opening a File (Open panel, drag-and-drop, recents, progressive open)

> Inherits everything in **[UX-00 — Design System & House Rules](./UX-00-design-system.md)**:
> the three Apple principles, the look-&-feel tokens (§2), the shared component vocabulary (§3),
> the per-surface template (§4), and the global UX rules (§5). This file follows UX-00 §4 exactly.

---

## 1. Header

| Field | Value |
|---|---|
| **ID** | UX-03 |
| **Surface** | Opening a file — every path a file gets *in*: the native Open panel (⌘O), drag-and-drop onto the window or the menu-bar icon, Recents/Favorites from the status menu, Finder "Open With", and the **progressive open** experience for huge files, plus the **encoding Inline Banner**. |
| **Appears when** | The user invokes Open (⌘O), drops a file on the window or the menu-bar icon, picks a Recent/Favorite, double-clicks a file in Finder, or the document finishes a streaming open and the engine has a verdict to announce. |
| **Binds to APIs** | **FileKit** (`../PRPs/PRP-04-file-io.md`) — open pipeline, encoding/EOL detection, streaming/progressive open, `reopen(as:)`, binary safe-view. **AppShell** (`../PRPs/PRP-08-macos-shell.md`) — `OpenCoordinator`, `NSOpenPanel`, `StatusDropView` drop target, window drop target, Recents/Favorites store, `EditorWindowController`. **ProfileKit** (`../PRPs/PRP-10-adaptive-engine.md`) — the chosen tier/mode shown alongside encoding (mode detail lives in UX-08). |
| **Status** | Draft |

---

## 2. The feature

The user wants **one thing**: get a file onto the screen and start reading or editing it — *now*,
not after a spinner, not after a dialog, not after an apology. Whatever the file is (a 3 KB note, a
1 GB log, a UTF-16 export from Windows, a binary blob someone mislabeled `.txt`), the act of opening
it should feel identical: pick it, and it's there.

The Apple-principles intent:

- **Deference.** Opening uses the *system's own* Open panel (`NSOpenPanel`) and the *system's own*
  drag-and-drop — nothing we styled. The file slides into a real native window. We invent no custom
  "import" UI; macOS already knows how to choose a file.
- **Clarity over interrogation.** We **never ask** "what encoding is this?" up front. We detect,
  open, and then *tell* — ambiently, in an **Inline Banner** — what we picked, with a quiet
  "Reopen as…" if we were wrong. The user reads first; the metadata waits politely above the text.
- **Never a blank freeze (UX-00 §5, PRP §3, P2).** A huge file becomes usable *while it is still
  loading*. The first screenful is interactive within a frame or two; the rest streams in behind a
  whisper-thin progress hint. No beachball, no empty window, no modal "Loading…".
- **Forgiving, no error walls.** *Any* file opens. Binary opens in a safe, readable form
  (lossless Latin-1, shown as "Binary"), not an error sheet. The only thing that ever stops an open
  is the file literally vanishing from disk — and even that is a one-line banner, not a wall.

---

## 3. Design — Think Apple

**Materials & surfaces.** The Open panel is `NSOpenPanel` verbatim — system chrome, system
sidebar, system Recents, system Tags. We add nothing to it. The drop-highlight is the *standard*
AppKit drag feedback (the system focus-ring / selection tint over the drop target), not a bespoke
glowing border. The post-open status uses the shared **Inline Banner** (UX-00 §3): a thin
`.underWindowBackground` strip docked under the title bar, one SF Symbol + one line + at most two
trailing text buttons. Decisions that could *lose data* (e.g. a lossy re-encode) escalate to a
**Sheet** (UX-00 §3); ambient facts never do.

**Type & color.** Banner label is SF Pro at `secondaryLabelColor` (it's ambient, not a headline);
the encoding/mode names are plain text, not chips that shout. The document text behind it is the
hero (UX-00 §5) and is never dimmed or blocked while the banner is present. Symbols:
`doc.text.magnifyingglass` (detecting / progressive), `text.book.closed` or `characters`
(encoding), `bolt.fill` (Fast mode, from UX-08), `eye.slash` (Scan mode), `doc.questionmark`
(binary safe-view), `arrow.triangle.2.circlepath` (Reopen as…).

**Motion.** The window appears with the standard new-window animation. The progress hint (see
Layout) fades in only if loading crosses a perceptibility threshold (~250 ms) — short opens never
flash a bar. The banner slides down like Safari's find bar (standard duration), and honors
**Reduce Motion** (UX-00 §2): with it on, banner and progress appear without slide/fade.

**Keyboard-first (UX-00 §5).** ⌘O opens the panel; the panel is fully keyboard-driven by the
system. The banner's "Reopen as…" is reachable by Tab and has a full VoiceOver label
("Reopen with a different text encoding"). Recents/Favorites in the status menu are arrow-key
navigable.

**What we deliberately DON'T add.** No custom file-picker. No "Import Wizard." No encoding
question *before* opening. No EOL/line-ending mode picker (PRP-04 / PRP-10 lock a single
LF-internal path — line ending is shown in the Status Strip, UX-02/08, and never a dialog here).
No determinate percentage spinner for normal files. No modal "Loading 1 GB…" dialog — ever. No
error dialog for binary or unknown content. No drag-preview restyling.

---

## 4. Layout

Three moments matter: **(A)** the Open panel, **(B)** the drag-drop highlight state, and **(C)** the
just-opened window with the encoding Inline Banner. ASCII fixes *placement and hierarchy only*;
pixels come from system metrics (UX-00 §2).

### Moment A — the Open panel (⌘O, or status-menu "Open…")

```
            ┌──────────────────────────────────────────────────────────┐
            │  Open                                                      │  ← system NSOpenPanel
            ├──────────────────────────────────────────────────────────┤     (we add nothing)
            │ Favorites │  ▸ Documents                                   │
            │  Recents  │    ▸ logs/                                     │
            │  Desktop  │      huge.log            1.0 GB   Today        │
            │  Documents│      app.swift           24 KB    Yesterday    │
            │  ⋮        │      export-utf16.txt    8 KB     Mon          │
            │           │      mystery.bin         512 KB   Mon          │
            │           │                                                │
            │           │                              [ Cancel ]  [ Open ]│  ← Open = default (↩)
            └──────────────────────────────────────────────────────────┘
```

### Moment B — drag-drop highlight (file dragged over the window, or over the menu-bar icon)

```
   Window drop:                                  Menu-bar-icon drop:
   ┌───────────────────────────────────┐         ▟▙  ← status icon, standard
   │ ╔═══════════════════════════════╗ │   ……    ▜▛     drag-highlight tint while
   │ ║   (standard system drop        ║ │          ↑     a file URL hovers
   │ ║    highlight over content)     ║ │       ┌──┴───────────────┐
   │ ║                                ║ │       │  Drop to open      │  (system feedback;
   │ ║      [+]  Drop to open         ║ │       └────────────────────┘   no window needed)
   │ ╚═══════════════════════════════╝ │
   └───────────────────────────────────┘
   Accepts → NSDragOperation.copy ("+") only for file URLs; anything else shows no-drop.
```

### Moment C — just-opened window with the encoding Inline Banner

```
┌─ huge.log ──────────────────────────────────────────────  ⟨proxy icon⟩ ─┐  title bar (native)
├──────────────────────────────────────────────────────────────────────────┤
│ 🔎  Opening… ▏▏▏▏▏▏▏░░░░░░░░  reading 220 MB of 1.0 GB        (auto-hides) │  progress hint
├──────────────────────────────────────────────────────────────────────────┤  (only if > ~250ms)
│  1 │ 2024-06-28T09:00:01Z  INFO  boot sequence start                      │
│  2 │ 2024-06-28T09:00:01Z  INFO  loading modules…                        │  ← TEXT IS LIVE NOW
│  3 │ 2024-06-28T09:00:02Z  WARN  cache miss for key=…                     │     (scroll/type work
│  … │                                                                      │      before load ends)
├──────────────────────────────────────────────────────────────────────────┤
│ 📖  Detected UTF-8 · Fast mode             [ Reopen as… ]            ✕    │  ← Inline Banner
├──────────────────────────────────────────────────────────────────────────┤  (auto/× dismiss)
│ Ln 1, Col 1      UTF-8      LF      Log      ⚡ Fast                       │  Status Strip (UX-02)
└──────────────────────────────────────────────────────────────────────────┘
```

### Block-by-block walkthrough

| Block | Where it sits | What it is |
|---|---|---|
| **Open panel** (A) | System-positioned, document-modal sheet on the front window, or centered if no window | Verbatim `NSOpenPanel`; system Favorites/Recents sidebar; **Open** is the default button (↩), **Cancel** trailing-left of it. Multi-select allowed (each selection opens a window). |
| **Window drop target** (B) | The entire document content area of any open window | Accepts file-URL drags; shows the **standard** system drop highlight + "Drop to open" affordance over content. Drop opens the file(s) into a window. |
| **Menu-bar icon drop target** (B) | The `NSStatusItem` button in the system menu bar — present even with **no window open** | Accepts file-URL drags onto the icon; standard drag-highlight; drop opens immediately (UX-01 owns the icon; this surface owns the *open* it triggers). |
| **Recents / Favorites** | The status-item menu (UX-01) and File ▸ Open Recent | Lists recent + favorite files; selecting one runs the same open path. |
| **Progress hint** (C) | A whisper-thin strip directly under the title bar, *above* the banner slot | Indeterminate-then-determinate hint for big files only; "reading X of Y"; **auto-hides** the instant the file is fully indexed. Never shown for sub-250 ms opens. |
| **Editing surface** (C) | The window body, the hero | Live and interactive **as soon as the first viewport exists** — before streaming completes. Scrolling past the loaded region shows a subtle "still loading" shimmer at the frontier, never a blank flash. |
| **Inline Banner** (C) | Docked under the progress slot, above the text | Announces **detected encoding** + **chosen mode** (from UX-08), e.g. "Detected UTF-8 · Fast mode" or "Opened as Binary (safe view)". Trailing **"Reopen as…"** text button → encoding **Popover**. Trailing **✕** to dismiss; also auto-dismisses after a short dwell for high-confidence text. |
| **Reopen-as Popover** | `NSPopover` anchored to the "Reopen as…" button | A short list of encodings (UTF-8, UTF-8 with BOM, UTF-16 LE/BE, Windows-1252, ISO-8859-1/Latin-1, …); arrow-key + ↩; re-runs decode from the original bytes. |
| **Status Strip** | Slim bar along the **bottom** of the window (UX-02) | The *persistent* home for encoding · EOL · language · mode after the banner dismisses. The banner is the transient announcement; the strip is the standing truth. |

---

## 5. Blocks — behavior & API binding

| Block | State / interaction | API it calls (module → intent) |
|---|---|---|
| **Open panel** | ⌘O or menu "Open…" → panel shown; user confirms a selection | **AppShell** `StatusItemController.menuOpen` / File-menu `openDocument:` → `OpenCoordinator.open(url:)` per selected URL. Panel is `NSOpenPanel.runModal`/`beginSheetModal`. |
| **Open panel** | Cancel / Esc | AppShell dismisses panel; no open; focus returns to prior key window. |
| **Window drop target** | File-URL drag enters content area | **AppShell** window content view `draggingEntered` → returns `.copy` iff pasteboard has `.fileURL`; shows standard highlight. |
| **Window drop target** | Drop | **AppShell** `performDragOperation` reads `[URL]` → `OpenCoordinator.open(url:)` for each. |
| **Menu-bar icon drop** | File-URL drag onto icon (no window needed) | **AppShell** `StatusDropView.draggingEntered` → `.copy`; `performDragOperation` → `onDropURLs` → `OpenCoordinator.open(url:)`. |
| **Recents / Favorites** | Select an entry | **AppShell** `RecentFilesStore` → `OpenCoordinator.open(url:)`. New opens recorded via `noteNewRecentDocumentURL`. |
| **Open (any path)** | Coordinator resolves a window | **AppShell** `OpenCoordinator.open(url:)` — if URL already open, bring that window front; else build `EditorWindowController.forFile(url:)`, activate, key-front (reveals menu bar under `.accessory`). |
| **Open pipeline** | Window asks FileKit to open the URL | **FileKit** `FileService.open(url:) async throws -> OpenResult` — stat, mmap, sample-detect encoding + EOL, build `DocumentBuffer`, return metadata + progress stream. |
| **Progress hint** | Big file still streaming | **FileKit** `OpenResult.progress: AsyncStream<OpenProgress>` (`.opened(byteCount:)`, `.lineIndexed(upTo:)`, `.completed`); UI shows/updates "reading X of Y", hides on `.completed`. |
| **Editing surface** | First viewport interactive before full load | **FileKit** returns `OpenResult` as soon as first chunk + metadata exist (UTF-8/LF fast path = zero-copy over mmap); **RenderKit** (PRP-02, via ProfileKit) lays out the viewport. |
| **Inline Banner** | Announce detected encoding + mode | **FileKit** `OpenMetadata` (`encoding`, `hadBOM`, `isBinary`, `confidence`, `lineEnding`, `isReadOnly`) + **ProfileKit** chosen tier/mode (UX-08). Banner reads these; no extra call. |
| **Inline Banner** | High-confidence common text | Auto-dismiss after a short dwell (confidence ≥ threshold and not binary). Low-confidence / binary / non-UTF-8 → persist until user-dismissed. |
| **Reopen-as Popover** | User picks a different encoding | **FileKit** `reopen(_ result:as: TextEncoding) async throws -> OpenResult` — re-decode from the **original untouched bytes**; replace buffer; update banner + Status Strip. No data loss. |
| **Reopen-as** | Chosen encoding can't decode the bytes | FileKit returns a failure value; banner shows a quiet "Couldn't read as <enc>" and keeps the prior view — no crash, no wall. |
| **Binary safe-view** | File detected binary | **FileKit** opens with lossless Latin-1, `isBinary == true`; **ProfileKit** selects Scan/hex tier; banner says "Opened as Binary (safe view)". Never an error. |
| **Lossy decision (escalates)** | Reopen/save would *lose* characters the user typed | **Sheet** (UX-00 §3), not a banner — the only modal in this flow. Bound to FileKit `lossyEncodingRefused` (save) / reopen warnings. |
| **External disappearance** | File deleted between pick and open | FileKit `disappeared` value → one-line banner "File no longer exists," no window forced open. |

---

## 6. Building the API (no code)

Plain-language build notes for each behavior this surface needs. *No code.* Threading rule for
all of it: **detection, decode, and I/O run off the main thread** (FileKit is an `actor`); the main
thread only ever updates UI from values handed back. The window must never block (UX-00 §5).

1. **`open(url)` pipeline (FileKit, PRP-04).** *Job:* turn a path into a live document. *Inputs:* a
   file URL. *Outputs:* an `OpenResult` = live `DocumentBuffer` + `OpenMetadata` (encoding, BOM
   flag, line ending, binary flag, byte count, read-only flag, confidence, mod date) + a `progress`
   stream. *Steps:* stat (regular file? size? writable?); 0-byte → empty buffer; mmap the bytes;
   sample only the first ~64–256 KB to detect encoding (BOM first, then heuristic) and EOL; build
   the canonical UTF-8/LF buffer. *Edge behavior:* directories/devices/pipes/missing → returned as
   *values* (e.g. `disappeared`, `notAFile`), surfaced as a one-line banner — never a crash, never
   an error wall. *Owner:* PRP-04. *Threading:* whole pipeline on the FileKit actor.

2. **Progressive / streaming "usable-quickly" contract (FileKit, PRP-04 → P2).** *Job:* a 1 GB file
   is interactive **< 1 s**, full navigation **< 3 s**, with no blank freeze. *Contract:* `open`
   returns the moment the **first viewport + metadata** exist — it does **not** decode the whole
   file first. UTF-8/LF large files take a **zero-copy** path (buffer points straight into the mmap;
   "open" is O(sample)). Non-UTF-8 / non-LF files transcode in background chunks (carrying any
   character that straddles a chunk boundary), feeding the buffer incrementally and emitting
   `OpenProgress`. *Outputs to UI:* the `progress` stream the hint subscribes to; `.completed` is
   the signal to hide the hint. *Edge:* scrolling ahead of the loaded frontier shows a subtle
   shimmer, never a blank — RenderKit/ProfileKit cap chars laid out per frame for pathological
   one-huge-line files. *Owner:* PRP-04 (with PRP-02/PRP-10). *Threading:* background `Task`;
   UI consumes the stream on the main actor.

3. **Encoding detection result surfaced to UI (FileKit, PRP-04).** *Job:* tell the user what we
   picked, ambiently. *Inputs:* the sample bytes. *Outputs:* `OpenMetadata.encoding` +
   `confidence` + `hadBOM` + `isBinary`, which the **Inline Banner** renders as a one-line phrase
   ("Detected UTF-8", "Detected UTF-16 LE", "Opened as Binary (safe view)") joined with the
   ProfileKit mode ("· Fast mode"). *Edge:* low confidence keeps the banner persistent and nudges
   toward "Reopen as…"; high confidence on common UTF-8 lets the banner auto-dismiss. *Owner:*
   PRP-04 detection + PRP-10 mode. *Threading:* values only on the main thread; no work.

4. **Reopen-with-encoding (FileKit, PRP-04).** *Job:* if the guess was wrong, re-interpret losslessly.
   *Inputs:* the current `OpenResult` + a user-chosen `TextEncoding`. *Outputs:* a fresh `OpenResult`
   decoded from the **same original mmap'd bytes** (never mutated, so nothing is lost), confidence
   1.0, user-selected flag set. *Edge:* if the chosen encoding can't decode the bytes, return a
   failure value → quiet "Couldn't read as <enc>", keep the prior buffer. The popover's encoding
   list is the set FileKit's `TextEncoding` supports. *Owner:* PRP-04. *Threading:* on the actor.

5. **Binary safe-view (FileKit, PRP-04 + ProfileKit, PRP-10).** *Job:* open *anything* readably,
   never fail. *Inputs:* bytes that fail text heuristics (high NUL/control ratio). *Outputs:* a
   buffer decoded with **ISO-8859-1 (Latin-1)** — a total, bijective byte↔scalar mapping, so the
   content round-trips byte-identically on save — flagged `isBinary`; ProfileKit picks the Scan/hex
   tier. The banner says "Opened as Binary (safe view)". *Edge:* there is **no** error path here by
   design; binary is a normal, expected outcome. *Owner:* PRP-04 (decode) + PRP-10 (tier).

6. **Open routing & window (AppShell, PRP-08).** *Job:* one path everything funnels through. *Inputs:*
   a URL (from panel, drop, recents, Finder, or restore). *Outputs:* a presented `EditorWindowController`.
   *Steps:* dedupe (same URL already open → front); else build window, host the RenderKit viewport,
   activate + key-front (so the menu bar appears under `.accessory`), record in Recents. *Edge:*
   FileKit failures shown as a banner/sheet, never a crash. *Owner:* PRP-08. *Threading:* window work
   on the main thread; the actual file read delegated to FileKit's actor.

7. **Drop targets (AppShell, PRP-08).** *Job:* accept file-URL drags on the window content area and
   on the menu-bar icon. *Inputs:* a dragging session. *Outputs:* `.copy` for file URLs (else no-drop);
   on drop, the decoded `[URL]` handed to `OpenCoordinator.open(url:)`. *Edge:* non-file drags show
   no-drop feedback; the icon drop works with **no window open**. *Owner:* PRP-08. *Threading:* drag
   callbacks on the main thread; open delegated onward.

---

## 7. Tests to validate

### UX acceptance (look / feel / HIG / keyboard / light-dark / VoiceOver)

- **Drag-drop highlight is the system standard.** Dragging a file over the window content area and
  over the menu-bar icon shows the *standard* AppKit drop highlight + "+" copy badge; non-file drags
  show no-drop. No bespoke glow.
- **No blank freeze, ever.** From the instant any open path fires, the window shows live text or a
  perceptible progress hint within ~1 frame — never an empty window, never a beachball. Verified on
  the 1 GB corpus file.
- **Banner is legible and deferential.** The Inline Banner reads as one clear line at
  `secondaryLabelColor` on `.underWindowBackground`, never dims or blocks the text behind it,
  slides in like Safari's find bar, and respects **Reduce Motion** (appears without animation).
- **Keyboard-only.** ⌘O opens and drives the panel entirely by keyboard; "Reopen as…" is Tab-
  reachable and its popover is arrow-key + ↩ navigable; Esc dismisses panel and popover.
- **VoiceOver.** Panel uses system labels; banner announces e.g. "Detected UTF-8, Fast mode" and
  "Reopen with a different text encoding, button"; progress hint announces "Opening, reading 220
  megabytes of 1 gigabyte."
- **Light/dark.** Banner, progress hint, and highlight all adapt automatically via dynamic system
  colors — no manual theming.

### Functional (each block does the right thing against the API)

- **Every entry path opens.** ⌘O panel, File ▸ Open Recent, status-menu Open/Recents/Favorites,
  drag onto window, drag onto menu-bar icon (no window open), and Finder "Open With" each result in
  a window showing the file via `OpenCoordinator.open(url:)` → `FileService.open`.
- **Dedup.** Opening an already-open URL brings the existing window front; no duplicate window.
- **Encoding announced correctly.** UTF-8, UTF-16 LE/BE (with and without BOM), Windows-1252,
  Latin-1 corpus files each show the right "Detected …" phrase and the matching Status Strip value.
- **Binary opens safely.** The corpus `binary.bin` opens with **no error sheet**, banner reads
  "Opened as Binary (safe view)", ProfileKit shows Scan/hex; saving it back is byte-identical.
- **Reopen-as is lossless.** A UTF-16 file forced to the wrong encoding, then "Reopen as… UTF-16 LE",
  decodes correctly — proving the wrong first guess lost nothing (decode is from original bytes).
- **Disappearance is graceful.** A file deleted between pick and open yields a one-line banner, not
  a crash or modal wall.

### Felt-performance (the P-target as the user experiences it)

- **P2 — 1 GB usable < 1 s.** Open the corpus 1 GB log: the first screenful scrolls and accepts a
  caret click in **< 1 s**; the progress hint appears (it crosses the 250 ms threshold), shows
  "reading X of Y", and **full navigation is available < 3 s**, at which point the hint auto-hides.
  No frame is ever blank during the stream.
- **Small files feel instant.** Everyday small files open with **no** progress hint flash (sub-250 ms
  opens never show the bar) and a high-confidence text banner that auto-dismisses without a click.
- **Reopen-as feels immediate.** Choosing a new encoding re-renders the visible region within a
  frame or two (re-decode is off the main thread; the viewport repaints from the new buffer).
