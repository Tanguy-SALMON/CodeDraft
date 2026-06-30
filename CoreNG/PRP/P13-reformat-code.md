# PRP P13 — Reformat code

**Section:** Writing & editing  ·  **CoreNG status:** PARTIAL (difficulty 2/5)

## 1. What it is (user-facing)

> "Ctrl+Opt+F unfolds a minified blob into clean readable lines. One undo puts it back."

A single command that pretty-prints / beautifies the current document — routed by language to the right tool (native XML/JSON, prettier, clang-format, php-cs-fixer, gofmt, rustfmt, black, swift-format, shfmt, taplo…). The whole reformat is **one undo**. On any failure it shows a banner and never touches the buffer.

> Note: the website copy says **Ctrl+Opt+F**, but CoreNG currently binds **⌘⇧F**. Reconcile the shortcut (P13 step 5).

## 2. Legacy (v1) implementation (real paths/symbols)

- **None.** No reformat/prettify/beautify code exists under `CodeDraft/Sources/` — this feature was authored directly in CoreNG (Wave 2). PRP 24 is the spec. So this is a CoreNG-native build, not a port; "parity" here means "complete the CoreNG implementation."

## 3. Current state in CoreNG (real files/symbols; exists vs missing)

**Exists — the spine is solid:**

- `Features/Reformat/ReformatFeature.swift` — registers `Command(id: "edit.reformat")` at **⌘⇧F**. `reformatFrontDocument()` → `ReformatRouter.strategy(for:syntaxName:)` → reads full buffer (`buffer.readString`) → `ExternalFormatter.format(_:strategy:)` off-main → `ctx.editor.applyEdit([edit], provenance: .programmatic(tag: "reformat"), undoName: "Reformat", emittingTo: ctx.changes)` = **single undo**. Verified.
- Failure path: `ReformatBannerView` via `NSHostingView` (inline banner), buffer untouched; identical-output and empty-document cases short-circuit with a banner.
- `Features/Reformat/ReformatRouter.swift` — `FormatterStrategy` enum (`nativeXML`, `nativeJSON`, `prettier(args:)`, `clangFormat`, `phpCsFixer`, `unsupported(reason:)`) and the pure `route(ext:syntax:)` table (XML/JSON native; TS/JS/JSX/HTML/CSS/SCSS/Less/MD/YAML/GraphQL→prettier; C/C++/ObjC→clang-format; PHP→php-cs-fixer).
- `Features/Reformat/ExternalFormatter.swift` — spawns external tools (resolves binaries via `$SHELL -ilc 'command -v …'`, per MEMORY "no-homebrew-hardcoding").
- Registered in `FeatureBootstrap.swift` (Wave 2).

**Missing / gaps:**

- **~6 formatters not in the table** — no `gofmt`, `rustfmt`, `black` (Python), `swift-format`, `shfmt` (shell), `taplo` (TOML). Go/Rust/Python/Swift/shell/TOML all fall to `.unsupported`.
- **Syntax-name routing is dead.** `reformatFrontDocument()` builds a fake URL from the path extension and calls `ReformatRouter.strategy(for: url, syntaxName: nil)` — it passes **nil** for `syntaxName`, so routing is **extension-only**. An untitled scratch (no extension) with detected language never routes. The router *supports* `syntax`, but the feature doesn't feed it.
- **`frontBinding()` returns `bindings.values.first`** regardless of which window is key — multi-document bug (reformats an arbitrary doc).
- Shortcut mismatch with the website (⌘⇧F vs Ctrl+Opt+F).

## 4. Implementation plan to parity

1. **Add the missing formatters (ReformatRouter + ExternalFormatter).** Extend `FormatterStrategy` with cases for `gofmt`, `rustfmt`, `black`, `swiftFormat`, `shfmt`, `taplo` (or fold into a generic `tool(name:args:stdinMode:)` case to avoid one enum case per tool). Add routing rows: `.go`→gofmt, `.rs`→rustfmt, `.py`→black, `.swift`→swift-format, `.sh`/`.bash`/`.zsh`→shfmt, `.toml`→taplo. Add their spawn paths to `ExternalFormatter` (all resolve binaries via `$SHELL -ilc 'command -v …'`).
2. **Feed the real syntax name (DocumentLifecycle / StatusContributions).** Have `wireDocument` capture the document's detected language (the same value P12 resolves / the status strip shows) and pass it as `syntaxName:` into `ReformatRouter.strategy(for:syntaxName:)`. This makes extension-less scratches route correctly and lets `syntax` win where the extension is ambiguous.
3. **Fix front-window targeting (WindowSurfaces).** Replace `bindings.values.first` with the binding for the actual key window (resolve via the key window's `DocumentContext`/buffer identity), so reformat always acts on the focused document.
4. **Use a real surface for the banner.** Route the failure banner through `ctx.surfaces.mount(_, in: .inlineBanner)` (the declared seam) instead of hand-rolling an `NSHostingView` on `NSApp.keyWindow.contentView`, so it follows the same surface lifecycle as other features.
5. **Reconcile the shortcut.** Decide Ctrl+Opt+F (website) vs ⌘⇧F; update the `KeyShortcut` and the marketing copy to match (and check for conflicts with P11's ⌘⇧F-adjacent bindings — P13 currently owns ⌘⇧F, P10/Find own ⌘F/⌘D).

## 5. Test scenarios

1. Minified `foo.json` (one line) → ⌘⇧F (or rebind) unfolds to indented JSON via native `JSONSerialization`; one undo restores the single line.
2. Minified `foo.xml` → native XML pretty-print; one undo.
3. `main.go` → gofmt; `lib.rs` → rustfmt; `app.py` → black; `tool.swift` → swift-format; `deploy.sh` → shfmt; `Config.toml` → taplo — each reformats (new formatters).
4. Untitled scratch with pasted Python (no extension) but detected language "Python" → routes to black via `syntaxName` (proves syntax-name routing).
5. Tool missing on PATH → banner "no formatter found", buffer untouched.
6. Already-formatted file → banner "already well-formatted", no undo entry created.
7. Two windows open, key window is doc B → ⌘⇧F reformats B, not A (front-window targeting).
8. clang-format on a `.cpp` still works (no regression).
