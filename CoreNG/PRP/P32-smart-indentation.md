# PRP P32 — Smart indentation (Python-first)

**Section:** Writing & editing  ·  **CoreNG status:** NOT STARTED (new feature, not a v1 port)

## 1. What it is (user-facing)

> "Type Tab, get spaces. Press Enter, land already indented. Never fight indentation in a Python file again."

Today, pressing **Tab** in CoreNG inserts a literal tab character, and pressing **Enter** always
starts the new line at column 0 — you retype the indent by hand every time. That's a minor
annoyance in most languages, but in **Python it's a correctness problem**: indentation *is*
syntax, so mixed tabs/spaces or a wrong indent level can silently break the file.

**The feature, end to end:**

- **Tab** inserts spaces (not a tab character), sized to the file's indent width.
- **Enter** copies the previous line's indentation onto the new line automatically. If the
  previous line ends with `:` (Python's block-open token), the new line gets **one extra
  indent level** — same as every Python-aware editor.
- **Backspace at the start of an indent** removes one whole indent level (e.g. 4 spaces) in
  one keystroke, not one space at a time.
- **Shift+Tab** un-indents the current line (or every selected line) by one level.
- **Opening an existing file** sniffs its indentation (tabs vs. spaces, width) from the first
  indented lines already in the file, so a file that uses 2-space indents doesn't get
  silently rewritten to 4 on the next edit.

**Where the user sees/controls it — a status-island chip, not a settings dialog:**

The status island (`StatusStripView`, already shows char/word count, encoding-free now,
timing) gets one more small chip, e.g. **"Spaces: 4"** (or **"Tabs: 4"**), right where VS
Code puts its indentation indicator. This is the entire UI:

- **Click the chip** → a small popover with two controls: a **segmented control** (Spaces /
  Tabs) and a **stepper or 2/4/8 quick-picks** for width. Changing it re-tags the *current
  document* only (not a global setting) — matches the "detect per file" philosophy above.
- **No separate Settings pane needed for v1 of this feature.** A **global default** (used for
  new/untitled documents, and as the fallback when sniffing an empty file) can live as one
  segmented control in the existing **General** settings pane — reuse the row, don't build a
  new pane.
- The chip **hides** under the same width-priority rules the status island already uses for
  its other chips (`StatusStripView`'s hide-priority) — it's a nice-to-have indicator, not
  load-bearing, so it's fine for it to disappear first on a narrow window.

No modal, no menu tree, no per-language settings matrix — one chip, one popover, two controls.

## 2. Why Python-first (scope decision)

Every language *could* use this, but only Python has indentation as **syntax** — a wrong
level is a crash, not a style nit. Scoping the smart *auto-indent-after-`:`* behavior to
Python (via `Language.python`, already present in `HighlightKit/Language.swift:27`) keeps the
feature simple to reason about and avoids guessing block-open tokens for C-family
`{`/`}` languages, which is a different (and separately backlog-able) problem. **Tab-inserts-
spaces / Enter-copies-indent / Backspace-removes-a-level** apply to every language uniformly —
only the "add one extra level after a line ending in `:`" rule is Python-specific.

## 3. Current state in CoreNG (real files/symbols)

- `AppShell/CodeEditorView.swift:214` `final class CodeEditorView: NSView`, `:670`
  `extension CodeEditorView: NSTextViewDelegate` — the only existing per-keystroke text hook.
  **No `insertTab`/`insertNewline`/`shouldChangeTextIn` override exists today** — confirmed,
  zero hits for `insertTab|shouldChangeTextIn|tabWidth|indentWidth|autoIndent` in this file.
- `HighlightKit/Language.swift:27` `case python`, `:204` content-sniff already resolves
  `"Python"` by shebang/content — reusable to gate the Python-only auto-indent-after-`:` rule.
- `AppShell/StatusStripView.swift` — existing chip pattern (timing, char/word count) to clone
  for the new indentation chip; already has a documented hide-priority order to slot into.
- `Settings/GeneralPane` (`EditorFontStore`-adjacent) — existing pane to add one global-default
  row to, no new pane needed.
- **v1 (legacy) reference:** `CodeDraft/Sources/Settings Window/Panes/EditSettingsView.swift` /
  `FormatSettingsView.swift` had a fuller tab-width/indent settings UI — worth a glance for
  what NOT to copy (this PRP deliberately narrows v1's scope down to one chip + one popover).

## 4. Implementation plan (no code yet — steps only)

1. **Per-document indent state.** Add an `IndentSettings` value (spaces/tabs + width) owned
   per open document (same lifecycle as the document's `Language`/theme), not global mutable
   state — so two open files can each have their own detected/chosen indentation
   simultaneously.
2. **Sniff on open.** When a file loads, scan its first N indented lines: if any use a literal
   tab, set `.tabs`; else find the smallest non-zero leading-space run and use it as the width.
   Fall back to the global default (from Settings → General) when the file has no indented
   lines yet (empty file, or a file with no block structure).
3. **Tab key.** Hook `NSTextView`'s tab-insertion path (delegate `textView(_:doCommandBy:)` for
   `insertTab:` / `insertBacktab:`) — insert `width` spaces (or a real `\t` if the document is
   in `.tabs` mode) instead of the default single tab character; `insertBacktab:` (Shift+Tab)
   removes one indent level from the current line/selection.
4. **Enter key.** Hook `insertNewline:` — copy the current line's leading whitespace onto the
   new line. If `Language == .python` and the trimmed current line ends with `:`, append one
   more indent level after copying.
5. **Backspace at indent boundary.** Hook `deleteBackward:` — when the caret is inside leading
   whitespace only (nothing but spaces/tabs before it on the line) and sits exactly on an
   indent-width boundary, delete the whole trailing indent unit instead of one character.
6. **Status chip.** Clone `StatusStripView`'s existing chip pattern; label reflects the
   document's *live* `IndentSettings` ("Spaces: 4" / "Tabs: 4"); click opens a small
   `NSPopover` (segmented control + width picker) that writes back to the document's
   `IndentSettings` and re-labels the chip immediately — no reload needed.
7. **General settings row.** One segmented control (Spaces/Tabs) + width stepper in the
   existing General pane, backing the *global default* used only by step 2's fallback.

## 5. Test scenarios

1. Open a **new untitled document**, type a Python `def foo():`, press Enter → the next line
   starts already indented one level with spaces (matching the global default width).
2. Open an **existing `.py` file that uses 2-space indents** → the chip reads "Spaces: 2"
   without any user action, and pressing Tab inserts 2 spaces, not 4.
3. Open a file that uses **real tab characters** → chip reads "Tabs: <width>"; Tab key inserts
   a literal tab.
4. Type a Python line ending in `:`, press Enter → new line is indented **one level deeper**
   than the `:` line. Type a line that does *not* end in `:`, press Enter → new line matches
   the **same** indent level, no extra step-in.
5. Place the caret right after an indent (nothing but whitespace to its left), press
   Backspace once → the whole indent unit (e.g. 4 spaces) is removed in one keystroke, not
   one space.
6. Select several lines, press Shift+Tab → every selected line un-indents by one level;
   pressing it again when a line is already at column 0 is a no-op for that line (doesn't go
   negative).
7. Click the status-island chip → popover opens with Spaces/Tabs + width controls; changing
   width immediately affects the next Tab/Enter keystroke in that document, and the chip
   label updates without needing to reopen the file.
8. Open **two different Python files** with different detected indent widths side by side →
   each keeps its own Tab/Enter behavior; changing one's chip doesn't affect the other.
9. Narrow the window until the status island starts hiding chips → the indent chip disappears
   at the same priority tier as the other "nice to have" chips (verify against
   `StatusStripView`'s documented hide-priority order), never before something more important.
10. A non-Python file (e.g. `.js`) still gets Tab-inserts-spaces / Enter-copies-indent /
    Backspace-removes-a-level, but **not** the after-`:` extra-indent rule (verify by ending a
    JS line with `:` inside an object literal — no extra indent should trigger).
