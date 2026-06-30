# PRP — New Editor Core: Functional Specification

> **Status:** Spec only — no implementation in this document.
> **Purpose:** Define *what* a macOS plain-text editor core must do, behavior-only, so it can be
> built **clean-room** — from a blank slate, with no existing code, library choice, or design to
> imitate. This PRP prescribes **no architecture** and references **no prior work**: the engineer
> is free to invent any design, as long as it satisfies every behavior here and beats the
> performance bar in §7.

---

## 0. What we are building

A **fast, light macOS text editor core**: the engine and the native shell that let a person open
any file, read and edit it, search it, and save it — with no perceptible lag, even on enormous
files, and a tiny footprint at rest.

This document is the **contract**. Build a core that satisfies §2–§6 and beats §7. Design it
however you judge best — there is no legacy to match and nothing to be "compatible" with.

**Success = every behavior in §2–§6 works, and §7's targets are met or beaten.**

---

## 1. Scope

### In scope — "the core"
Everything a person needs to open, read, edit, search, and save a text file, plus the macOS shell
that hosts it.

- Text engine (typing, caret, selection, scrolling, undo)
- File I/O (open, save, encoding, line endings)
- Code presentation (syntax color, line numbers, indentation, wrapping)
- Search (find & replace, literal + regex)
- macOS integration (menu-bar icon, native menus, Spotlight-style modal, system behaviors)

### Out of scope — higher-level product features
Anything beyond the list above (richer tooling, panels, automation, intelligence features) is a
**later layer**, not part of this core. The core must expose **clean extension seams** so such
features can attach later, but must contain **none** of their logic.

---

## 2. Text engine — behavior

- **Typing feels instant.** Inserting, deleting, and replacing text shows no perceptible lag,
  including in very large files and on lines that are extremely long.
- **Caret is precise.** Click, arrow-key, word-jump, line-jump, document start/end all land
  exactly where expected, including around emoji, accents, and other multi-byte characters
  (one visible character = one caret step).
- **Multiple cursors.** The user can place several insertion points and type/delete at all of
  them at once; add-next-occurrence and column (vertical) selection are supported.
- **Selection.** Extend by character/word/line/paragraph; select-all; selection survives
  scrolling; replacing a selection by typing works.
- **Scrolling is smooth.** Dragging the scrollbar or flicking through a million-line file stays
  fluid; no blank flashes, no stutter on jump-to-end.
- **Undo / redo.** Unlimited history; each logical action (a typed run, a paste, a find-replace,
  an indent reflow) undoes as **one** step, not character-by-character; redo restores exactly.
- **Never blocks.** No edit, scroll, or selection ever freezes the window — long work happens
  without locking the UI.

---

## 3. Files — behavior

- **Open anything.** Any file opens: any size (multi-GB), any text encoding, and unknown/binary
  content opens in a safe readable form rather than failing. Opening never freezes the app —
  a large file becomes usable quickly and progressively, not after a long blank wait.
- **Encoding detection.** The core guesses the text encoding correctly for common cases
  (UTF-8, UTF-16, common legacy encodings) and shows what it picked; the user can **reopen with
  a chosen encoding** if the guess is wrong, with no data loss for round-trippable content.
- **Line-ending detection.** Detects LF / CRLF / CR, shows the current style, and can **convert**
  the whole document to a chosen style on request.
- **Save is safe and fast.** Saving is atomic (no half-written files on crash/power loss),
  preserves the file's encoding and line endings unless the user changed them, and is quick even
  for large files. Read-only files are clearly marked and not silently overwritten.
- **External-change awareness.** If a file changes on disk underneath an open document, the user
  is told and can reload or keep their version.

---

## 4. Code presentation — behavior

- **Syntax highlighting.** Recognizes many languages and colors keywords, strings, comments,
  numbers, etc. Highlighting is **incremental** — editing recolors only what changed, not the
  whole file — and appears fast enough to feel immediate while typing.
- **Graceful degradation on giant files.** Above a size where full highlighting would hurt
  responsiveness, the core scales back (e.g. highlight the visible region only, or disable
  color) **automatically**, keeping typing and scrolling fast. The user is never punished with
  a frozen window for opening a big file.
- **Theme-able color.** Colors come from a theme; switching theme recolors the document
  immediately.
- **Line numbers & gutter.** Accurate line numbers that stay in sync while editing; current line
  is highlighted; the gutter has room for future markers (left as a clean seam).
- **Invisibles & wrapping.** Optional display of spaces/tabs/newlines; soft-wrap on/off; with
  wrap off, horizontal scrolling works on long lines.
- **Indentation.** Tabs or spaces with a configurable width; auto-indent on new lines; indent /
  outdent of selections; **reflow** existing indentation to a chosen style/width on request.

---

## 5. Search — behavior

- **Find.** Literal and regular-expression search; case-sensitive toggle; whole-word; wrap-around.
- **Find feedback.** Shows match count and current position; next/previous navigation jumps and
  selects each match; search can be scoped to the current selection.
- **Replace.** Replace one or all; regex capture-group replacement; replace-all is a single undo
  step and previews/counts what it will change.
- **Scales.** Find-all and replace-all work on very large files (≥1 GB) without freezing — results
  stream in and navigation works before the whole scan finishes.

---

## 6. macOS integration — behavior

- **Menu-bar (top-bar) icon, always present.** A status-bar icon lives in the macOS menu bar
  whenever the app is running — **even with no document window open** — giving a persistent home
  for the app.
- **Drag-and-drop onto the icon.** Dropping a file on the menu-bar icon opens it immediately;
  the icon is a reliable "open anything, anytime" target.
- **Quick access from the icon.** Clicking the icon offers recent files, favorites, and core
  actions (New, Open, the command palette) without needing a window first.
- **Native menu bar, curated.** A standard macOS menu bar (App / File / Edit / Find / View /
  Window / Help) with only the items this editor actually uses. **Simplified is fine; empty
  placeholders are acceptable** where a section is reserved for later — the shape should read as
  a real, native Mac app, not a stripped toy.
- **Spotlight-style command modal.** A floating, centered, **macOS-Spotlight-like** palette
  (keyboard-summoned) that searches commands and files and runs them by keyboard alone — fast to
  open, fuzzy-matched, arrow-key + Enter, Esc to dismiss. It looks and feels native (blur,
  rounded, system materials), not a custom-styled box.
- **System-native everything.** Real window chrome and title bar, automatic light/dark mode,
  full-screen, Services menu, standard drag-and-drop, and Quick-Look-grade responsiveness.
  Standard system shortcuts behave exactly as Mac users expect.
- **Lifecycle done right.** Proper launch, reopen-from-dock, restore-last-window/position,
  multi-window, and a **graceful quit** that never loses unsaved work and never hangs.
- **Light footprint at rest.** Idle (icon-only, no window) uses minimal CPU and memory; the app
  is a good citizen in the menu bar, not a resource drain.

---

## 7. The performance bar — measurable targets

These make quality objective. Numbers are *targets to beat*, measured on the reference corpus
(§9). The core should hit or beat **every** row.

| # | Scenario | Target |
|---|----------|--------|
| P1 | Cold launch to interactive (icon + empty window) | < 300 ms |
| P2 | Open a 1 GB plain-text/log file to first interaction | < 1 s to usable, full nav < 3 s |
| P3 | Typing latency at 1,000,000 lines loaded | < 8 ms per keystroke (no dropped frames) |
| P4 | Scroll a 1 M-line file end-to-end | sustained 60 fps, no blank frames |
| P5 | Syntax-highlight a 10,000-line source file (first paint) | < 100 ms |
| P6 | Re-highlight after a single keystroke | < 5 ms (incremental, visible region) |
| P7 | Find-all of a common term in a 1 GB file | first results < 200 ms, full < 2 s, streaming |
| P8 | Replace-all (10k matches) as one undo step | < 500 ms |
| P9 | Memory while a 1 GB file is open | ≤ 1.5× file size resident |
| P10 | Idle footprint (icon only, no window) | < 30 MB, ~0% CPU |
| P11 | Save a 100 MB file (atomic) | < 500 ms |
| P12 | Summon the Spotlight modal (key to visible & typable) | < 50 ms |

> Exact thresholds may be tuned once the harness exists, but the **shape** stands: sub-second
> big-file open, sub-frame typing/highlight, streaming search, tiny idle cost.

---

## 8. Freedoms (explicit non-constraints)

- **No architecture is prescribed.** Text storage model, process model, rendering stack, and
  language tooling are all yours to choose. Pick whatever wins §7.
- **No prior code, library, or design to match.** Start from a blank slate. There is no legacy
  behavior to preserve beyond what is written in this document.
- **No higher-level product logic** — only clean seams for later layers.
- **No features beyond this spec.** This is a *core*, not a product redesign.

---

## 9. Reference corpus & measurement

A fixed set of files, identical across every measurement run:

- A 1 GB log file
- A 1,000,000-line plain-text file
- A 10,000-line source file (a highlightable language)
- A UTF-16 file and a CRLF file
- A binary file
- A handful of everyday small files

Each §7 scenario is run on this corpus and recorded (time / fps / memory). The build is judged by
the §10 checklist.

---

## 10. Acceptance checklist

- [ ] Every behavior in §2 (text), §3 (files), §4 (presentation), §5 (search), §6 (macOS) works.
- [ ] All §7 targets met or beaten on the reference corpus.
- [ ] Extension seams present and documented (no higher-level logic inside the core).
- [ ] Idle menu-bar-only mode is light (P10) and the icon opens dropped files.
- [ ] Spotlight modal summons in < 50 ms and runs commands/files by keyboard alone.
- [ ] Graceful quit never loses unsaved work and never hangs.
