# PRP 04 — Smart Naming

**Section:** Draft features  ·  **CoreNG status:** PARTIAL (difficulty 2/5)

## 1. What it is (user-facing)

A new draft is named from its first line and given the right file ending for its language, on its own.

## 2. Legacy (v1) implementation

**File:** `CodeDraft/Sources/Models/DraftNaming.swift`

- `DraftNaming.slug(fromContent:maxLength:) -> String` — maxLength defaults to 60
- Skips leading blank lines; skips first non-blank line if it starts with `#!` (shebang)
- `slugify()` — single-pass ASCII-only: keeps `[a-z0-9]`, collapses everything else to `-`, trims leading/trailing `-`
- `truncate(_:to:)` — hard-cuts at maxLength then trims back to last `-` to avoid mid-word cuts; never returns empty string

**File:** `CodeDraft/Sources/Document/Document.swift`

- `draftFileExtension: String` — resolves active syntax's first extension via `SyntaxManager.shared.setting(name:).fileMap.extensions?.first`; falls back to `"md"`
- Archive filename format: `yyyy-MM-dd_HH-mm-ss_<slug>.<ext>` — carries the language extension when syntax is detected

## 3. Current state in CoreNG

**File:** `CoreNG/Editor/Sources/Features/Drafts/DraftNaming.swift`

- `DraftNaming.slug(fromContent:) -> String` — maxLength 48 (vs v1's 60)
- Takes `split(whereSeparator: \.isNewline).first(where:)` — **does not skip shebangs**
- `slugify()` uses `CharacterSet.alphanumerics` — includes Unicode letters/digits; v1 only keeps ASCII `[a-z0-9]`
- Hard-truncates at maxLength during the loop (no trailing-hyphen trim like v1)

**File:** `CoreNG/Editor/Sources/Features/Drafts/DraftStore.swift`

- `allocateURL(title:) -> URL` — always appends `.draft` extension regardless of detected language
- `list()` filters `pathExtension == "draft"` — language-extension files never listed

**Gap:** The "right file ending for its language" part of the promise is **not implemented**. Draft files are always `.draft`. `DraftLanguageGuesser` is available and used in `PasteToDraftFeature` and `RunnerFeature` but not wired into `DraftStore.allocateURL`.

## 4. Implementation plan to parity

**Step 1 — Shebang skip in `DraftNaming.slug`**
In `DraftNaming.swift`, after finding the first non-blank line, add a check:
```swift
if candidate.hasPrefix("#!") { /* advance to next non-blank */ }
```
Mirror v1's logic exactly.

**Step 2 — Trailing-hyphen trim in slug truncation**
After hard-cutting at maxLength, trim back to the last `-` if the cut falls mid-word (prevents `my-scrip` → prefer `my`). Matches v1 `truncate(_:to:)`.

**Step 3 — Language-aware extension in `DraftStore`**
Add an overload:
```swift
func allocateURL(title: String, fileExtension: String?) -> URL
```
When `fileExtension` is non-nil and non-empty, use it instead of `"draft"`. Update `DraftStore.list()` to enumerate all files (not just `.draft`) or maintain a known-extension allowlist matching `DraftLanguageGuesser` outputs.

**Step 4 — Wire language extension from `DraftsFeature`**
In `DraftArchiver.archiveIfNeeded()`, after reading buffer content, call `DraftLanguageGuesser.guess(content:)` to get a language name, resolve its canonical extension, pass to `store.allocateURL(title:fileExtension:)`. Cache the resolved extension per `draftURL` session to avoid re-guessing every tick.

**Step 5 — Harmonise slug length** (optional polish)
Align maxLength to 60 to match v1 and avoid unnecessarily short filenames.

**HostKit seams used:** `DocumentLifecycle` (via `DraftsFeature`), `TextChangeStream` (buffer reads for guesser), `StatusContributions` (none needed here).

## 5. Test scenarios

- New scratch, type `#!/usr/bin/env python3\nprint("hello")` → slug is `print-hello`, not `usr-bin-env-python3`.
- New scratch, first line `# My shopping list` → slug is `my-shopping-list`.
- Paste Python code → archive file extension is `.py` (post step 3/4).
- Paste Shell script → archive extension is `.sh`.
- Long first line (>60 chars) → slug truncated cleanly at a word boundary, not mid-word.
- Unicode first line (`café résumé`) → slug uses `-cafe-resume-` style output (ASCII) or clean Unicode-aware output — consistent with whichever policy is chosen.
- Existing draft with same slug → collision suffix `-2` applied, not overwritten.
