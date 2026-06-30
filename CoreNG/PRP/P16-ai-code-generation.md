# PRP P16 — AI Code Generation

**Section:** AI assistant  ·  **CoreNG status:** PARTIAL (difficulty 4/5)

## 1. What it is (user-facing)

"Chat with Claude on the right and the code it writes drops straight into the editor on the left."

You type a request in the inspector chat strip; Claude runs as a CLI subprocess (`--permission-mode acceptEdits`), edits the file on disk, and when the turn finishes the editor buffer on the left updates to match — as a **single undoable step** named "Claude Edit". Without this write-back, the chat works but the buffer and disk silently diverge.

## 2. Legacy (v1) implementation   (real paths/symbols)

`CodeDraft/Sources/Document Window/Inspector/`

- **`ClaudeService.swift`** — `actor ClaudeService` (one per chat tab; holds `sessionID`, `runningProcess: DisclaimedProcess?`). Emits `ClaudeEvent`: `.delta`, `.toolStarted`, `.toolFinished`, `.usage(ClaudeUsage)`, `.done(sessionID:)`, `.failed`, `.quotaExceeded(resetAt:)`. `send(_:documentContext:workingDirectory:) -> AsyncStream<ClaudeEvent>`, `cancel()`. Spawns via `DisclaimedProcess` so TCC prompts attribute to that process, not CodeDraft.
- **`DocumentInspectorView.swift`** — `struct DocumentInspectorView: View, HostedPaneView`. The keystone:
  - Before the turn, snapshots the buffer (`preTurn`, line 261) and calls `flush(_ document:)` to save unsaved changes.
  - On `case .done:` (line 316) it calls `Self.reconcile(document:fileURL:preTurn:)` (line 324).
  - **`private static func reconcile(document:fileURL:preTurn:)`** (line 444) reads the file from disk (`String(contentsOf:encoding:)`), no-ops if disk == in-memory, else casts the text view to `EditorTextView` and applies the whole post-turn string as **one undoable replace**: `textView.replace(with: post, range: fullRange, selectedRange: nil, actionName: String(localized: "Claude Edit"))` (lines 453-454). Fallback `document.revert()` if no `EditorTextView`.
  - v1 extras not in scope here: `QuotaBanner`, `scheduleResume`/`resumeNow`/`cancelResume` quota auto-retry.

## 3. Current state in CoreNG       (real files/symbols; exists vs missing)

`CoreNG/Editor/Sources/Features/Chat/` — `ChatFeature.swift`, `ChatView.swift`, `ClaudeService.swift`, `ChatInputTextView.swift`, `ChatHistoryStore.swift`, `ChatMessageContent.swift`

**Exists:**
- `ChatFeature.swift` — `@MainActor final class ChatFeature: AppFeature`. `registerApp` registers `Command(id: "chat.toggle")` + a ⌃⌘C local monitor. `wireDocument` builds `ChatView(documentContext:workingDirectory:)`, mounts it via `ctx.surfaces.mount(view, in: .inspector)` → `MountToken` (line 66), 280pt trailing strip, hidden by default. `makeContext(buffer:info:)` reads ≤ `contextByteCap = 8_192` bytes via `await buffer.readString(byteRange:)` — no full-buffer read.
- `ChatView.swift` — `struct ChatView: View`, injected `documentContext: @MainActor () async -> String?` and `workingDirectory: @MainActor () -> URL?` (no `Document` dependency). `ChatSession` carries `messages`, `usage`, `draft`, `history`, `isWaiting`, `service = ClaudeService()`. Same event model / stream-json as v1.
- `ClaudeService.swift` — same `ClaudeService` actor + `ClaudeEvent`/`ClaudeUsage` as v1.

**Missing (the gap):**
- On `case .done:` (`ChatView.swift` line 225) the handler only does `self.sessions[sIdx].isWaiting = false` (line 226). **There is NO `reconcile`** — Claude's on-disk edits never flow back into the buffer, so disk and editor diverge. CoreNG chat has no `Document`; the write-back must go through the HostKit `Editor` seam instead of `EditorTextView.replace`.

## 4. Implementation plan to parity (steps against HostKit seams)

**Keystone:** port `reconcile` onto the CoreNG `.done` path, routed through `ctx.editor.applyEdit(... provenance: .programmatic(tag:"ai") ... emittingTo: ctx.changes)` so the edit is one undoable step **and** so it emits a `TextChange` that lights up ChangeMarkers (see P17). This single change is shared between P16 (buffer write-back) and P17 (decorations).

1. **Plumb the document context into `ChatView`/`ChatFeature`.** `ChatView` is `Document`-free, so inject a write-back closure from `ChatFeature.wireDocument`, which already holds `ctx: DocumentContext` (`buffer`, `editor`, `changes`, `lifecycle`). Add e.g. `reconcileFromDisk: @MainActor (_ preTurn: String) async -> Void` to `ChatView`, built in `wireDocument` over the same `ctx`.

2. **Snapshot pre-turn buffer.** In `ChatView.send(...)` before `service.send(...)`, capture `preTurn` via the injected context closure (the ≤8 KB `makeContext` cap is for the prompt; the reconcile snapshot must be the **full** buffer — use a dedicated full-buffer read from `ctx.buffer`, not `makeContext`). Also flush/save unsaved edits to disk first (via `ctx.lifecycle`) so Claude reads current content, mirroring v1 `flush`.

3. **Reconcile on `.done`.** Replace the bare `isWaiting = false` at `ChatView.swift:226` with: read the file Claude edited from disk (the document URL via `workingDirectory`/`info.url`), no-op if disk == buffer, else apply it as one compound replace:
   ```
   try await ctx.editor.applyEdit(
       [EditCommand(replace: fullRange, with: postTurnString)],
       provenance: .programmatic(tag: "ai"),
       undoName: "Claude Edit",
       emittingTo: ctx.changes)
   ```
   (`Provenance`, `TextChange`, `TextChangeStream`, `Editor.applyEdit` all live in `HostKit/TextChange.swift`.) Then `isWaiting = false`.

4. **Verify the change-marker handoff.** Because `applyEdit` emits one `TextChange` with `.programmatic` provenance per edit, `ChangeMarkersFeature`'s `for await batch in ctx.changes.stream` will pick it up. **This depends on P17's DecorationStore→DocumentView wiring** to actually render — call out that dependency, but P16's own scope ends at "buffer matches disk as one undo step."

5. **Edge cases:** binary/undecodable disk content → skip (don't replace); read failure → leave buffer untouched and surface nothing (v1 fell back to `revert`, which CoreNG lacks — prefer a no-op + log). Preserve selection sensibly (`fullRange` replace; v1 passed `selectedRange: nil`).

## 5. Test scenarios

- Ask Claude to add a function; on turn end the new code appears in the left editor and `⌘Z` removes the **entire** Claude edit in one step (undo name "Claude Edit").
- Ask Claude to make NO file change; buffer is untouched, no spurious undo entry.
- Edit the buffer manually, then ask Claude to edit the same file: the pre-turn flush saves your edit first, and the reconcile merges Claude's result without clobbering it.
- After a Claude edit, change markers (P17) appear in the margin (confirms the `.programmatic` `TextChange` reached `ctx.changes`).
- Open a binary/non-text file, run a chat turn: no crash, buffer not corrupted.
