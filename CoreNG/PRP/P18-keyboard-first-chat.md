# PRP P18 — Keyboard-First Chat

**Section:** AI assistant  ·  **CoreNG status:** PORTED (difficulty 1/5)

## 1. What it is (user-facing)

"Enter sends, Shift+Enter adds a line, Up/Down recall past prompts, Esc cancels. Each chat keeps its own draft."

The chat input behaves like a keyboard-first composer: Return submits, ⇧Return inserts a newline, ⌘Return also sends, ↑/↓ at the edges of the field recall prior prompts, Esc cancels the in-flight turn. Each chat session retains its own unsent draft and prompt history.

## 2. Legacy (v1) implementation   (real paths/symbols)

`CodeDraft/Sources/Document Window/Inspector/`

- `ChatInputTextView.swift` — `NSTextView`-backed input (PRP 30): Enter=send / ⇧⏎=newline / ⌘↩ send, ↑↓ prompt history, Esc/Stop cancel, per-tab draft + history + waiting, auto-grow, a11y.
- `ChatHistoryStore.swift` — persistent prompt history at `~/.local/CodeDraft/chat-history`, cap 500.
- Per-session `draft` / `history` / `isWaiting` lived on the v1 `ChatSession`.

## 3. Current state in CoreNG       (real files/symbols; exists vs missing)

`CoreNG/Editor/Sources/Features/Chat/`

**Ported (present and equivalent to v1):**
- `ChatInputTextView.swift` — `struct ChatInputTextView: NSViewRepresentable` wrapping `private final class ChatNSTextView: NSTextView`.
  - Bindings: `text`, `height`, `isFocused`. Callbacks: `onSubmit`, `onArrowUpAtTop: () -> Bool`, `onArrowDownAtBottom: () -> Bool`, `onEscape: () -> Bool`.
  - `enum ChatKeyIntent { .submit, .newline, .historyPrevious, .historyNext, .cancel, .passthrough }`.
  - `enum ChatKeymap { isReturnKey(_:) -> Bool, returnIntent(flags:) -> ChatKeyIntent }` — pure keymap logic (Return → `.submit`, ⇧Return → `.newline`, etc.).
  - `class Coordinator: NSTextViewDelegate` — `textDidChange`, `updateHeight(for:)`.
  - `ChatNSTextView` overrides `keyDown(with:)`, `doCommand(by:)`, `draw(_:)`, `becomeFirstResponder()`, `resignFirstResponder()`; private `isCaretOnFirstLine()` / `isCaretOnLastLine()` so ↑/↓ only recall history at the field edges.
- `ChatHistoryStore.swift` — `enum ChatHistoryStore`, `fileURL` = `~/.local/CodeDraft/chat-history`, `cap = 500`, `static func load() -> [String]`, `static func append(_ prompt: String)`. Identical to v1.
- Per-session state on CoreNG `ChatSession` (`ChatView.swift`): `draft`, `history`, `isWaiting` — each session keeps its own draft + history.
- Wiring in `ChatView.swift`: input view receives `onSubmit`/`onArrowUp...`/`onArrowDown...`/`onEscape`; Esc/Stop routes to cancel and clears `isWaiting`.

**No functional gap.** Differences from v1 are scoped to other PRPs (no `reconcile` → P16; no quota `QuotaBanner`/auto-resume — separate concern).

## 4. Implementation plan to parity (steps against HostKit seams)

Already at parity. No HostKit seam work required — `ChatInputTextView` is self-contained SwiftUI/AppKit inside the `.inspector` surface that `ChatFeature` mounts. Verification only:

1. Confirm `ChatKeymap.returnIntent(flags:)` maps Return→`.submit`, ⇧Return→`.newline`, ⌘Return→`.submit`.
2. Confirm ↑/↓ call `onArrowUpAtTop`/`onArrowDownAtBottom` only when the caret is on the first/last line (`isCaretOnFirstLine`/`isCaretOnLastLine`), and that they walk `ChatHistoryStore` history.
3. Confirm Esc routes through `onEscape` to cancel the in-flight turn (`ChatView.send` / `ClaudeService.cancel`).
4. Confirm switching chat sessions preserves each session's `draft` and `history` independently.
5. Confirm `ChatHistoryStore.append` is called on submit and persists across launches.

## 5. Test scenarios

- Type and press Return → message sends; the input clears.
- ⇧Return → newline inserted, no send; the field auto-grows.
- ⌘Return → sends (alias for Return).
- With caret on the first line, press ↑ repeatedly → recalls previous prompts in order; ↓ walks forward. Mid-text ↑/↓ just moves the caret (no recall).
- Esc during a running turn → cancels; `isWaiting` clears, Stop button reverts to Send.
- Type a draft in session A, switch to session B (empty draft), switch back to A → A's draft is intact.
- Quit and relaunch → ↑ still recalls prompts from `~/.local/CodeDraft/chat-history`.
