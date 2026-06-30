# UX-08 — Adaptive Mode UI (Fast/Scan chip, encoding & EOL)

> Inherits everything in [`UX-00-design-system.md`](./UX-00-design-system.md): the three Apple
> principles, the look-&-feel tokens, the shared component vocabulary (Inline Banner, Popover,
> Status Strip), and the §4 per-surface template. This file follows that template exactly.

---

## 1. Header

| Field | Value |
|---|---|
| **ID** | UX-08 |
| **Surface** | Adaptive mode UI — the **mode chip** in the bottom Status Strip, its **explain Popover** (with *Force Rich*), the **auto-degrade Inline Banner** shown on open, plus the **encoding indicator + picker Popover** and the **line-ending indicator** (display only). |
| **Appears when** | Always, while a document window is open: the Status Strip's mode/encoding/EOL/language cells are persistent. The Inline Banner appears transiently **on open** only when a degraded tier (Fast/Scan) was auto-selected. The Popovers appear on click of their anchor cell. |
| **Binds to APIs** | **ProfileKit / PRP-10** — `EditorEngine.tier`, `.capabilities`, `.statusLabel`, `supports(_:)`, `DocumentProfile` signals, `resolvePolicy(for:)`, `makeEngine(forcingRich:)`. **FileKit / PRP-04** — `OpenMetadata` (encoding, hadBOM, lineEnding, isBinary, isReadOnly, confidence), `FileService.reopen(_:as:)`, `TextEncoding.displayName`. |
| **Status** | DRAFT |

---

## 2. The feature

The product owner's favourite idea is that the editor **quietly adapts** to each file — a 1 GB log
opens in **Fast** mode, a binary in **Scan** mode, a normal source file in **Rich** mode — so the
window never freezes. The risk of any automatic system is that it feels **mysterious**: the user
notices highlighting is gone, or a menu item is greyed, and has no idea why or whether something is
broken.

This surface makes the adaptation **legible and trustworthy**:

- The user can **see** the active tier at a glance — a single **mode chip** in the Status Strip.
- The user can **understand why** — one click opens a Popover that names the signals that drove the
  decision (size, file type, line shape, read-only, growing, slow disk).
- The user can **override** — a single *Force Rich mode* button hands control back, honouring the
  PRP-10 user-override path.
- The user can **see the file's identity** — detected encoding and line-ending style, both shown
  ambiently, with a "Reopen as…" path for encoding when the guess was wrong.

**Apple-principles intent.** *Clarity:* one word ("Rich" / "Fast" / "Scan") plus a precise SF
Symbol, never a jargon dump. *Deference:* a **chip, not a dashboard** — the document stays the hero;
the adaptive machinery lives in a slim strip and a transient popover, never a permanent panel.
*Depth:* explanations and pickers float above the document as system-blurred Popovers and dismiss on
outside click. The whole feeling is "the app is honest about what it's doing," achieved with the
lightest possible chrome.

---

## 3. Design — Think Apple

**Material & placement.** The mode/encoding/EOL/language indicators live in the **Status Strip**
(shared component, UX-00 §3) — the slim bar along the **bottom** of the document window. It uses the
window's own background (`controlBackgroundColor` / under-window tint), separated from the text by a
single hairline `separatorColor`. It is part of the chrome, not a floating surface, so it gets no
blur — it must read as the quiet footer of a native document window (think the bottom bars of
Finder/Preview), never a coloured toolbar.

**The explain Popover and the encoding picker** are **Popovers** (UX-00 §3): `NSPopover` anchored to
their Status-Strip cell, `.popover` material, system blur, rounded, **dismiss-on-outside-click**,
Esc to close. They are transient and keyboard-reachable.

**The auto-degrade notice on open** is an **Inline Banner** (UX-00 §3): a thin, non-modal strip
docked at the **top** of the document content area, `.underWindowBackground` material, one SF Symbol,
a one-line label, and **one** trailing text button (*Use full editor*). It never blocks input and
auto/user-dismisses. It is **not** a Sheet — auto-degradation is *status*, not a *decision* the user
must make before proceeding (UX-00 §5 "Tell, don't trap").

**Typography.** Status-Strip labels are SF Pro at the system small control size in
`secondaryLabelColor`; the **active mode word** is in `labelColor` so it reads as the live fact. The
line:column counter (owned by UX-02, shown for context) uses **monospaced digits** so it doesn't
jitter. Popover body text is SF Pro, secondary for explanatory prose, primary for the chosen values.

**Symbols (SF Symbols, from UX-00 §2 palette).**

| Tier / state | Symbol | Tint |
|---|---|---|
| Rich | none, or `sparkles`/plain text "Rich" | `labelColor` |
| Fast | `bolt.fill` | `labelColor` (accent only on hover/active) |
| Scan | `eye.slash` | `secondaryLabelColor` |
| Binary / hex | `eye.slash` + "Scan · Hex" | `secondaryLabelColor` |
| Read-only (modifier) | `lock.fill` appended | `secondaryLabelColor` |
| Following (growing log) | `arrow.down.to.line` (tail) | `labelColor` |
| Encoding cell | text (e.g. "UTF-8"), `chevron.up.chevron.down` on hover to signal it's a menu | `secondaryLabelColor` |
| Reopen action | `arrow.triangle.2.circlepath` | `controlAccentColor` |

Icon weight matches adjacent text (UX-00 §2). Colours are **semantic** only — the chip is **never**
a red/yellow "warning" colour; degradation is normal, not an error.

**Motion.** The Inline Banner slides/fades in with standard `NSAnimationContext` timing (like
Safari's find bar) and respects **Reduce Motion** (appears without animation). Popovers use the
system popover transition. The chip itself does **not** animate on tier changes beyond a label
crossfade — restraint over spectacle.

**Light/dark & accessibility.** Everything adapts automatically via dynamic system colours and
`NSAppearance`. Every cell and button has a full **VoiceOver** label (see §7). The strip is fully
**keyboard-reachable** and works at any Dynamic Type size; Increase Contrast is honoured by the
system materials/colours we lean on.

**What we deliberately DON'T add (owner overrides — do not invent these):**

- **No power / battery / thermal UI.** There is no "Low Power", no battery readout, no fps/energy
  toggle. The chip never mentions power. (PRP-10 §3, UX-00/PRP-00 overrides.)
- **No line-ending *conversion* UI.** The EOL cell is **display only** — it shows the detected style
  (LF/CRLF/CR) because line endings are single-path, LF-normalized internally and restored to the
  original on save (PRP-04 §3). There is **no** "Convert to CRLF…" menu, no EOL mode switcher.
- **No tier "dashboard."** No graph, no per-feature toggles, no performance meter. One chip, one
  explain popover, one override button.
- **No modal for degradation.** Auto-degrade is ambient (Banner/chip), never a Sheet.
- **No "broken" controls.** Features the tier lacks are **greyed or hidden**, never present-and-
  failing (UX-00 §5, capability-driven UI).

---

## 4. Layout

### 4.1 The Status Strip (bottom of the document window)

```
┌──────────────────────────────────────────────────────────────────────────────────────┐
│                                                                                        │
│                              ( document text — the hero )                              │
│                                                                                        │
├────────────────────────────────────────────────────────────────────────────────────── │ ← hairline separator
│ Ln 128, Col 4      ⚡ Fast — highlighting limited      UTF-8 ⌄      LF      Swift      │ ← Status Strip
└──────────────────────────────────────────────────────────────────────────────────────┘
   └─ line:col ─┘     └──── mode chip (click) ─────┘    └ enc.(click)┘  └EOL┘  └language┘
   (UX-02)            (this surface — opens explain   (this surface   (this   (UX-02 /
                       Popover)                         — opens         surface  HighlightKit)
                                                        encoding        — read-
                                                        picker)         only)
```

Order, **leading → trailing**: line:column (UX-02), **mode chip**, **encoding cell**, **EOL cell**,
**language cell** (UX-02/HighlightKit). The mode chip, encoding cell, and EOL cell are owned by this
surface; line:col and language are shown here for context but specified elsewhere.

### 4.2 The mode-explanation Popover (anchored to the mode chip)

```
                                   ▲  (anchor caret points at the chip)
        ┌─────────────────────────────────────────────────────┐
        │  ⚡  Fast mode                                        │  ← title: symbol + tier
        │  Highlighting is limited and wrap is off so this      │  ← statusLabel / one-line why
        │  file stays fast to scroll and type.                  │
        │                                                       │
        │  Why this mode                                        │  ← "Why" section header
        │  • Large file — 412 MB                                │  ← signal: size
        │  • Type — log                                         │  ← signal: kind
        │  • Long lines — avg 240, no soft-wrap                 │  ← signal: line shape
        │  • Read-only                                (if set)  │  ← signal: writability
        │  • Following a growing file                 (if set)  │  ← signal: isGrowing
        │  • On a network volume                      (if set)  │  ← signal: slow disk
        │                                                       │
        │  In Fast mode                                         │  ← capability summary
        │  ✓ Find & jump   ✓ Tail/follow   ✓ Line coloring     │     (what works)
        │  — Syntax highlighting   — Multi-cursor   — Wrap      │     (what's off, dimmed)
        │                                                       │
        │              [ Force Rich mode ]                      │  ← override button (trailing)
        │  Uses the full editor. May be slower on this file.    │  ← quiet caption under the button
        └─────────────────────────────────────────────────────┘
```

For a **Rich** file the Popover title is "Rich mode", the "Why" reads e.g. "• Code file — 18 KB •
Type — Swift", the capability summary shows everything on, and the **Force Rich** button is **hidden
or replaced** by a disabled "Already in full editor" caption (nothing to override).

For a **Scan** file the title is "Scan mode" with `eye.slash`; "Why" names the trigger (≥1 GB, or
one-huge-line/minified, or binary→hex); the *Force Rich* button is present but its caption warns more
strongly (e.g. "This file is very large — the full editor may be slow.").

### 4.3 The auto-degrade Inline Banner (top of content, on open)

```
┌──────────────────────────────────────────────────────────────────────────────────────┐
│ ⚡  Large file — Fast mode for speed. Highlighting is limited.        [ Use full editor ]  ✕ │
└──────────────────────────────────────────────────────────────────────────────────────┘
  └symbol┘ └──────────────── one-line ambient message ───────────────┘ └ trailing button ┘ └dismiss┘
```

Leading SF Symbol matches the tier (`bolt.fill` Fast / `eye.slash` Scan). The message is one line,
plain language. The single trailing **text button** *Use full editor* triggers the same Force-Rich
path as the Popover button. A trailing **✕** (or auto-dismiss after a few seconds / on first edit)
removes it. It appears **only** when the auto-selected tier is Fast or Scan; a Rich open shows **no**
banner (silence = normal).

### 4.4 The encoding picker Popover (anchored to the encoding cell)

```
                         ▲
   ┌─────────────────────────────────────────┐
   │  Text encoding                            │  ← header
   │  Detected: UTF-8  (high confidence)       │  ← current + confidence (from OpenMetadata)
   │  ───────────────────────────────────────  │
   │  Reopen as…                               │  ← section: the only action verb here
   │   • UTF-8                          ✓       │  ← current marked with checkmark
   │   • UTF-8 (BOM)                            │
   │   • UTF-16 LE                              │
   │   • UTF-16 BE                              │
   │   • Windows-1252                           │
   │   • ISO-8859-1 (Latin-1)                   │
   │  ───────────────────────────────────────  │
   │  Reopening re-reads the file from disk.    │  ← quiet caption (no data loss note)
   └─────────────────────────────────────────┘
```

A flat, scrollable list of `TextEncoding` display names; the current one carries a checkmark;
selecting one triggers `FileService.reopen(_:as:)`. **No** EOL list exists here — encoding only.

### 4.5 Block-by-block

| # | Region (where it sits) | What it is |
|---|---|---|
| B1 | **Status Strip → mode chip** (centre-leading, after line:col) | Symbol + tier word + short qualifier from `statusLabel`. Click target → B2. |
| B2 | **Mode-explanation Popover** (floats above B1) | Title, one-line why, "Why this mode" signal list, capability summary (on/off), and the **Force Rich** button (B3). |
| B3 | **Force Rich button** (trailing, inside B2; mirrored in B6) | Single button → user override to Rich. |
| B4 | **Status Strip → encoding cell** (after the chip) | Encoding display name + hover chevron. Click → B5. |
| B5 | **Encoding picker Popover** (floats above B4) | "Detected: …" line + "Reopen as…" list of encodings → reopen. |
| B6 | **Auto-degrade Inline Banner** (top of content, on open) | Tier symbol + one-line message + *Use full editor* (same action as B3) + dismiss. |
| B7 | **Status Strip → EOL cell** (after encoding) | "LF" / "CRLF" / "CR" — **display only**, no popover, no menu. |
| B8 | **Capability-gated controls** (across menus/toolbar/strip) | Every command queries `supports(_:)`; greyed/hidden if unsupported. Not a single widget — a rule the whole UI obeys. |

---

## 5. Blocks — behavior & API binding

| Block | States / interactions | API it calls (module · intent) |
|---|---|---|
| **B1 Mode chip** | Renders tier word + symbol from the active engine. Updates if the engine is replaced (e.g. promote or force-Rich). Hover → subtle highlight; click → opens B2. VoiceOver reads the full `statusLabel`. | **ProfileKit** · read `engine.tier` (→ word + symbol) and `engine.statusLabel` (→ qualifier text). No mutation. |
| **B2 Explain Popover** | On open, lists the **signals** behind the choice and a **what-works / what's-off** capability summary. Static while open; dismiss on outside click / Esc. | **ProfileKit** · read the `DocumentProfile` the engine was built from — `byteCount` (size line), `kind` (type line), `avgLineLength`/`maxLineLength`/`isOneHugeLine` (line-shape line), `isWritable` (read-only line), `isGrowing` (following line), `isSlowVolume` (network line). Capability summary derived from `engine.capabilities` mapped to human labels; "off" rows = the Rich-set minus current caps. |
| **B3 Force Rich** | Enabled when tier ≠ Rich (and not blocked). Click → rebuild the engine in Rich over the **same buffer**; chip + popover refresh; caption warns it may be slower. Hidden/disabled when already Rich. | **ProfileKit** · `makeEngine(forcingRich: buffer, profile:, deps:)` → returns a `RichEngine` whose `statusLabel` notes "(forced Rich by user)". App swaps the active engine; buffer instance unchanged. |
| **B4 Encoding cell** | Shows `OpenMetadata.encoding` display name. Click → B5. Low-confidence detections may show a subtle hint (e.g. dimmed "UTF-8?") inviting a reopen. | **FileKit** · read `OpenMetadata.encoding` → `TextEncoding.displayName`; read `confidence` for the hint. |
| **B5 Encoding picker** | Lists supported encodings; current marked ✓. Selecting one re-reads the file in that encoding from the original mapped bytes (no data loss) and replaces the document's buffer/metadata; the chip may re-resolve tier. If the chosen encoding can't decode, surface a quiet inline note, not a crash. | **FileKit** · `FileService.reopen(_: OpenResult, as: TextEncoding)` → new `OpenResult`. App then re-profiles (`Profiler.profile(open:)`) and rebuilds the engine via `makeEngine`. |
| **B6 Auto-degrade Banner** | Shown on open **iff** auto-selected tier ∈ {Fast, Scan}. One-line message from a short form of `statusLabel`; *Use full editor* = same as B3; ✕ / auto-dismiss / dismiss-on-first-edit. Never shown for Rich. | **ProfileKit** · read `engine.tier` (decide whether to show) + `engine.statusLabel` (message). Button → `makeEngine(forcingRich:)` (as B3). |
| **B7 EOL cell** | Static text LF/CRLF/CR. **No interaction.** VoiceOver: "Line endings: LF (display only)". | **FileKit** · read `OpenMetadata.lineEnding` (informational). **No conversion call exists.** |
| **B8 Capability gating** | Before showing/enabling any tier-dependent command (multi-cursor, soft-wrap toggle, invisibles, syntax-theme actions, fold, hex view, tail/follow…), the UI asks the engine and greys/hides accordingly. Re-evaluated when the engine changes (force-Rich, promote, reopen). | **ProfileKit** · `engine.supports(_ cap: Capability)` per command (each AppShell command is gated on its capability, PRP-10 §4.4). |

**State-change choreography (who refreshes when).** Any of {force-Rich (B3/B6), promotion on first
edit (PRP-10 `promote()`), reopen-as-encoding (B5)} **replaces the active engine**. On replacement
the app re-reads `tier`, `statusLabel`, `capabilities` and refreshes B1, B7 stays as-is unless the
file was reopened, and B8 re-evaluates every gated control. This keeps the chip and greying always
truthful — never stale.

---

## 6. Building the API (no code)

These are the engine-side capabilities this surface needs. All are **owned by the engineering PRPs**;
this UX PRP only specifies what the UI must be able to ask for. **No code** — behavioural contracts.

1. **Expose the chosen tier and its human label (read).**
   *Job:* hand the UI a stable tier value (`rich`/`fast`/`scan`) and a one-line human string for the
   chip and banner. *Inputs:* none (read-only property on the active engine). *Outputs:* `EngineTier`
   + `statusLabel` string. *Edge:* the label must already encode situation suffixes (read-only,
   following, slow volume) appended, not overwritten, so the chip stays accurate. *Threading:* a
   plain property read; the UI reads it on the main thread after the engine is built off-main.
   *Owner:* **PRP-10 / ProfileKit** (`EditorEngine.tier`, `.statusLabel`).

2. **Expose the profile signals that drove the choice (read).**
   *Job:* let the explain Popover state *why*. *Inputs:* the `DocumentProfile` the engine was
   resolved from (kept alongside the engine, e.g. on `EngineDeps`). *Outputs:* the human-relevant
   fields — `byteCount`, `kind`, `avgLineLength`, `maxLineLength`, `isOneHugeLine`, `isWritable`,
   `isGrowing`, `isSlowVolume`. *Edge:* every field shown must be one already computed cheaply at open
   (no new file reads to populate the Popover). *Threading:* pure value read. *Owner:* **PRP-10**
   (`DocumentProfile`); the app retains the profile so the UI can read it.

3. **Capability query for greying controls (read).**
   *Job:* answer "can I show/enable feature X right now?" for every tier-dependent command. *Inputs:*
   a `Capability` value. *Outputs:* `Bool`. *Edge:* must be total — an unknown/unsupported feature
   returns `false`, never throws; default implementation = `capabilities.contains(cap)`. *Threading:*
   synchronous, main-thread-safe read. *Owner:* **PRP-10** (`EditorEngine.supports(_:)`).
   *Contract the UI relies on:* **every** tier-dependent command in the app is gated on a capability
   (PRP-10 §4.4), so the UI can grey uniformly and **no greyed command, if somehow invoked, ever
   crashes** — edits/inserts always route to the same buffer in all tiers.

4. **Force-Rich override path (action).**
   *Job:* rebuild the editor in Rich over the **same buffer** at the user's request. *Inputs:* the
   live `DocumentBuffer`, the current `DocumentProfile`, the engine `deps`. *Outputs:* a new
   `RichEngine` whose `statusLabel` notes "(forced Rich by user)". *Edge:* must not re-open or re-read
   the file; must reuse the existing buffer instance (so no edits are lost); on a genuinely huge file
   it still succeeds (the user accepted the cost) — the UI's job is only to caption the trade-off, not
   to block. *Threading:* engine construction is cheap and synchronous; any first Rich layout/parse
   happens off the main thread via RenderKit/HighlightKit so the swap never beachballs. *Owner:*
   **PRP-10** (`makeEngine(forcingRich:profile:deps:)`).

5. **Reopen-as-encoding (action).**
   *Job:* reinterpret the file's original bytes in a user-chosen encoding without data loss, then let
   the app re-profile and rebuild the engine. *Inputs:* the current `OpenResult` (which still holds
   the original mapped bytes) + a chosen `TextEncoding`. *Outputs:* a fresh `OpenResult` with new
   metadata (encoding = chosen, confidence = 1.0). *Edge:* original bytes are never mutated, so a
   wrong first guess loses nothing; if the chosen encoding can't decode, surface a value/error the UI
   shows as a quiet inline note (no crash, per PRP-04 "errors are values"). *Threading:* runs on the
   FileKit `actor` off the main thread; the UI awaits the result then updates the encoding cell and
   re-resolves the chip. *Owner:* **PRP-04** (`FileService.reopen(_:as:)`).

6. **Encoding & line-ending display values (read).**
   *Job:* feed the encoding cell, the picker's "Detected:" line, and the EOL cell. *Inputs:* none.
   *Outputs:* `OpenMetadata.encoding` (+ `displayName`), `hadBOM`, `confidence`, and
   `OpenMetadata.lineEnding`. *Edge:* the line-ending value is **read-only** — there is intentionally
   **no** API to convert or set it (PRP-04 §3 locked single-path). The UI must not offer one.
   *Threading:* value read. *Owner:* **PRP-04** (`OpenMetadata`, `TextEncoding.displayName`).

**Threading summary.** Profiling, opening, and reopening run **off the main thread** (PRP-04/PRP-10
actors); the UI reads finished values and performs engine swaps on the main thread. No status read or
control-greying blocks the main thread (UX-00 §5 "Never a blank freeze"). A force-Rich on a giant
file must keep the window responsive — the swap is instant; heavy layout/highlight streams in behind
it.

---

## 7. Tests to validate

### UX acceptance (looks/feels right, HIG, keyboard, light/dark, VoiceOver)

- **Legibility.** The mode chip reads at a glance as one of "Rich" / "Fast — highlighting limited"
  (with `bolt.fill`) / "Scan" (with `eye.slash`); the chip is never a warning colour and never
  jargon. Verified in light **and** dark mode and at small/large Dynamic Type sizes.
- **Explained, not mysterious.** Clicking the chip opens a Popover that states the tier and lists the
  **actual signals** (size, type, line shape, plus any of read-only/following/network) — the
  rationale matches the file. The Popover dismisses on outside click and Esc.
- **Restraint check.** The surface is a chip + popover + at-most-one banner — **no** dashboard, **no**
  per-feature toggles, **no** graphs/meters. (Visual/HIG review.)
- **No forbidden UI exists.** Audit the whole surface (chip, both Popovers, banner, every menu it
  touches): there is **no** power/battery/thermal control anywhere, and **no** line-ending
  *conversion* control anywhere — the EOL cell is display-only and has no click/menu.
- **Banner is ambient, not modal.** On opening a Fast/Scan file, an Inline Banner (not a Sheet)
  appears at the top of content, never blocks typing, and offers exactly one *Use full editor* action
  plus dismiss; opening a Rich file shows **no** banner.
- **Keyboard-only.** The chip and encoding cell are reachable and actionable by keyboard; *Force Rich*
  and the encoding list are operable with arrows/Return; Esc closes Popovers.
- **VoiceOver.** Chip announces the full `statusLabel` ("Fast mode, highlighting limited"); encoding
  cell announces "Text encoding: UTF-8, button"; EOL cell announces "Line endings: LF, display only";
  *Force Rich* announces its label and the trade-off caption.
- **Reduce Motion.** The banner appears without slide animation when Reduce Motion is on.

### Functional (does each block call the right API and do the right thing)

- **Correct tier per file.** Opening reference-corpus files yields the expected chip: small source →
  **Rich**; 1 GB / 1 M-line log → **Fast** (with follow/level-colouring qualifier); ≥1 GB or
  one-huge-line/minified or binary → **Scan** (binary → "Scan · Hex"). Matches `resolvePolicy`
  (PRP-10 §7 table).
- **Capabilities match the tier.** The Popover's "what works / what's off" and the greyed/hidden
  state of menu items agree with `engine.capabilities`: e.g. multi-cursor is on/greyed in Rich/Fast
  respectively; tail-follow appears only when supported.
- **Greyed controls never crash.** Programmatically invoking a capability-gated command while in a
  tier that lacks it is a no-op (edits still route to the buffer); nothing throws or beachballs.
- **Force Rich works.** *Force Rich* (from chip Popover **or** banner) on a Fast/Scan file swaps the
  active engine to **Rich** over the **same buffer instance** (no content lost); chip updates to
  "Rich (forced Rich by user)"; previously-greyed Rich features become enabled.
- **Reopen-as-encoding works.** Selecting a different encoding re-reads from the original bytes with
  **no data loss** (e.g. a UTF-16 file first mis-shown reopens correctly as UTF-16 LE); the encoding
  cell updates and the tier re-resolves.
- **EOL is display-only.** The EOL cell reflects detected LF/CRLF/CR and exposes **no** way to change
  it; saving preserves the original style (verified against PRP-04 round-trip).
- **State stays truthful.** After promote (first edit of a Fast file), force-Rich, or reopen, the
  chip, capability summary, and all gated controls re-evaluate — no stale "Fast" chip on a now-Rich
  engine.

### Felt-performance (the §7 targets as experienced)

- **Open of a degraded file feels instant, with an explanation.** A 1 GB log is usable in **< 1 s**
  (P2) and the Fast chip + banner are present from first paint — the user never wonders "is it
  frozen?"; the banner answers "why" immediately.
- **Force-Rich stays responsive.** Toggling *Force Rich* swaps the engine without a beachball; the
  window stays interactive while richer layout/highlight stream in behind the swap (no main-thread
  block).
- **Switching/explaining is one-frame.** Clicking the chip shows the explain Popover within a frame;
  the encoding picker likewise; selecting an encoding shows progress, never a blank freeze (UX-00 §5).
- **Typing never degrades from this surface.** Reading the chip, opening Popovers, or greying controls
  imposes no per-keystroke cost — typing latency stays within P3 in every tier.
