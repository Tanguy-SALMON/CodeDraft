# AppKit Gotchas — AppShell/UI layer

Concrete AppKit traps hit while building CoreNG's AppShell (cold-path UI code — see
`CODING-DOCTRINE.md` for the separate hot-path core rules, which this doesn't apply to).
Each entry: symptom → root cause → fix → where. Add to this file, don't duplicate PRP docs —
those own the feature-level narrative; this owns the reusable AppKit-specific trap.

---

## `NSTextView.selectedRanges` rejects multiple zero-length (bare-caret) entries

**Symptom:** appended a zero-length range to `selectedRanges` to add a bare multi-cursor caret —
silently did nothing. Swapping the trigger key (⌘→⌥) produced the identical no-result, ruling
out a modifier-detection bug.

**Root cause:** `NSTextView.h`'s own doc comment: array elements must be "non-overlapping,
non-contiguous, and (except for the case of a single range) non-zero-length." Multiple *real
selections* (⌘D/⌘⇧L occurrence matches) are fully within spec and work natively — a bare caret
is not.

**Fix:** don't fight the API. Track secondary bare-caret offsets in a private array, draw them
with `NSTextInsertionIndicator` (below), and replicate each edit by temporarily pointing
`selectedRange` at the tracked offset and calling through to `super` — same trick v1 used
(`NSTextView+MultiCursor.swift`'s `insertionLocations: [Int]`).

**Where:** `AppShell/CodeEditorView.swift`, `DropOpenTextView.secondaryCarets` /
`applyAtAllCarets(_:)`.

---

## `NSTextInsertionIndicator` — the only way to draw a second blinking caret

**Symptom:** a caret position was correctly tracked in code but nothing was drawn there.

**Root cause:** AppKit's classic single caret only ever renders at `selectedRanges[0]`
(`selectedRange()`). There's no automatic multi-caret drawing.

**Fix:** `NSTextInsertionIndicator` (macOS 14+, `AppKit/NSTextInsertionIndicator.h`) — a plain
`NSView` you position yourself at the caret's glyph rect (`layoutManager.lineFragmentRect(forGlyphAt:)`
+ `location(forGlyphAt:)`) and add as a subview. Same mechanism Xcode's own multi-cursor uses.
`displayMode = .visible` forces it to show without needing first-responder/focus gating.

**Where:** `CodeEditorView.swift`, `DropOpenTextView.syncSecondaryCaretIndicators()` /
`caretRect(atCharacterIndex:)`.

---

## `doCommandBySelector(_:)` isn't overridable on `NSTextView` in Swift

**Symptom:** `override func doCommandBySelector(_ selector: Selector)` on an `NSTextView`
subclass fails to compile: "method does not override any method from its superclass" AND
"value of type 'NSTextView' has no member 'doCommandBySelector'" simultaneously.

**Root cause:** it's an `NSTextInputClient` protocol requirement NSTextView conforms to, not a
plain instance method exposed for subclass override the way Swift needs.

**Fix:** override the individual `NSResponder` methods directly instead — they're real,
overridable instance methods: `deleteBackward(_:)`, `deleteForward(_:)`, `insertNewline(_:)`,
`insertTab(_:)`, `insertBacktab(_:)`, `deleteWordBackward(_:)`, `deleteWordForward(_:)`, etc.
(`NSResponder.h`). Don't try to intercept everything through one funnel point.

**Where:** `CodeEditorView.swift`, `DropOpenTextView`'s per-selector overrides.

---

## `NSColor` dynamic-color resolution needs an explicit drawing-appearance context

**Symptom:** `NSColor.textBackgroundColor.usingColorSpace(.deviceRGB)` called from a
theme-change callback (not during an actual AppKit draw pass) resolved against the *wrong*
appearance — fixed Light mode, broke Dark mode (or vice versa), depending on ambient state.

**Root cause:** resolving a dynamic system color outside of an active drawing context is
ambiguous — there's no "current" appearance to resolve against.

**Fix:** `NSAppearance.performAsCurrentDrawingAppearance { ... }` (closure-based, no return
value — capture results via an external `var` declared before the closure) forces resolution
against a specific appearance (e.g. `NSApp.effectiveAppearance`).

**Where:** `Features/Minimap/MinimapFeature.swift`, `MinimapController.applyTheme(_:)`.

---

## `NSWindow.contentViewController`'s first assignment resizes the window

**Symptom:** an explicit `window.setFrame(...)` sizing (60%W×70%H, centered) applied at window
creation was silently undone moments later — window snapped back to a small default size.

**Root cause:** the *first* `contentViewController` assignment on a window with none makes
AppKit resize the window to that view controller's fitting/preferred size, overriding any
prior explicit frame.

**Fix:** re-apply the desired sizing immediately *after* the `contentViewController` assignment,
not just once at window construction.

**Where:** `AppShell/EditorWindowController.swift`, `sizeAndCenter(_:)`'s two call sites in
`make()` and `buildUI()`.

---

## A gutter/ruler's width must derive from total document state, not the visible range

**Symptom:** the line-number gutter's width visibly changed mid-scroll (e.g. after a minimap
click jumped to a very different line number), shoving the whole text container sideways.

**Root cause:** `NSRulerView.drawHashMarksAndLabels`'s naive implementation computed width from
whichever lines happened to be in the *currently visible* glyph range — a big scroll jump can
land on a very different digit-count range than before.

**Fix:** cache the value from the *whole document* (`enumerateSubstrings(options: .byLines)`
once), invalidate only on real content edits (never on scroll/selection change), and apply the
corrected width synchronously at invalidation time — not deferred, or the first frame after any
edit still renders at the stale width before "catching up" a moment later.

**Where:** `CodeEditorView.swift`, `LineNumberRulerView.documentLineCount` /
`invalidateLineCount()`.

---

## `KeyShortcut` display strings: fixed modifier order + raw bit values

**Symptom:** needed to render a shortcut like "⇧⌘M" without importing AppKit into a
cross-platform (`HostKit`) module.

**Fix:** `NSEventModifierFlags` raw bit values are stable and documented (`NSEvent.h`):
Shift `1<<17`, Control `1<<18`, Option `1<<19`, Command `1<<20`. Every macOS menu renders
modifiers in the fixed order ⌃ ⌥ ⇧ ⌘ regardless of press order — match that, not the order the
shortcut happened to be defined in.

**Where:** `HostKit/Command.swift`, `KeyShortcut.displayString`.
