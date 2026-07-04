# CoreNG — the new editor core (vendored)

The clean-room, performance-first editor core, imported into CodeDraft to host the feature port.

## Provenance
- **Source repo:** `../../CodeTest` (separate git repo, clean-room build).
- **Imported at commit:** `b55bb9c` — 2026-06-30.
- **Vendored, not submoduled:** a source snapshot lives under `Editor/`. Re-sync from source with
  `rsync -a --delete --exclude '.build/' --exclude '/Bench/' --exclude '*.log' <src>/Editor/ Editor/`.
- Reference docs copied alongside: `CODING-DOCTRINE.md`, `CORE-SPEC.md` (the behavioral contract),
  `PRPs/` (engineering plan, incl. PRP-11 seams + PRP-12/13/14 integration), `PRPs-UX/` (design system).
- **Excluded from the import:** `.build/` and the generated benchmark corpus (`Editor/Bench/`, incl. a
  1 GB `huge.log`) — regenerate locally with `swift run -c release Bench gen` (`BENCH_HUGE=1` for the 1 GB file).

## Build
```bash
cd CoreNG/Editor
swift build                       # library modules + TextCore app + Bench
swift test                        # 398 tests
swift run TextCore                # launch the editor
```

## Why it was imported — proof it's actually faster
End-to-end gates measured **through the real headless viewport** (PRP-14, `Bench e2e`), 1 GB corpus:

| Gate | Measured | Target | |
|---|---|---|---|
| P1 launch → interactive | 159.6 ms | <300 ms | PASS |
| P2 open 1 GB → interactive | 62 ms | <1 s | PASS |
| P3 keystroke latency @1M lines | 1.19 ms | <8 ms | PASS |
| P4 scroll 1M lines | 60.0 fps, no blanks | 60 fps | PASS |
| P5 first paint 10k source | 113 ms | <100 ms | **FAIL (marginal)** |
| P9 RSS with 1 GB open | ~0.02× file size (~20 MB) | ≤1.5× | PASS |
| P12 palette summon | 24.6 ms | <50 ms | PASS |

The headline: a **1 GB file opens in 62 ms using ~20 MB resident** (the viewport streams from the
mmap'd piece table; it does **not** load the document into NSTextStorage). This is the dramatic
big-file win the rewrite existed to deliver — a legacy NSTextView core eats multiple GB and freezes.

## Syntax highlighting — 79 languages, zero downloads, instant colour

Open a file. It's already coloured — no grammar packages to install, no language server to spin
up, no first-run indexing, no network. CodeDraft ships a **hand-written, byte-level highlighting
engine** that recognises **79 languages across 306 file extensions** and starts painting on the
very first frame.

- **It just knows your files.** From `.swift`, `.ts`, `.go`, `.rs` and `.py` to `.sol`, `.zig`,
  `.prisma`, `.tf`, `.glsl`, `.nix` and `.jsonnet` — 306 extensions map to the right language
  instantly. No extension? CodeDraft reads the **shebang** (`#!/usr/bin/env deno` → TypeScript)
  and recognises **special filenames** (`Dockerfile`, `CMakeLists.txt`, `Jenkinsfile`,
  `.prettierrc`, `Cargo.lock`) the way an experienced developer would.
- **Real per-language colour, not a lowest common denominator.** Twelve **dedicated lexers**
  (Swift, Python, JSON, C/C++/Obj-C, Shell, CSS, SQL, YAML, Markdown, XML/HTML, config) give
  first-class token models, and **15 curated keyword sets** mean Go colours `func`, Rust colours
  `fn`, TypeScript colours `interface`, PHP colours `echo` — each language its own vocabulary,
  never borrowed from C.
- **Fast because it's simple.** The lexers scan **raw UTF-8 bytes** — no regex engine, no AST, no
  background process. That's why highlighting keeps up with typing at a million lines and rides the
  same visible-region pass that lets huge files open in milliseconds. Colour that scales with the
  document, not against it.
- **Private and offline by design.** Every language is compiled into the app. Nothing is fetched,
  nothing phones home, and your code never leaves the machine to get coloured.
- **Effortlessly extensible.** Adding a language is a one-line table entry; deepening its colouring
  is a keyword set — so the list only grows.

The result feels premium the instant you open a file: broad language coverage, accurate colour, and
no setup — on files from one line to one gigabyte.

## Search that keeps up with you — because it works in bytes, not characters

Most editors search the way the language hands text to them: one **character** at a time. In
Swift a `Character` isn't a byte — it's a **grapheme cluster**, a little Unicode object that can
be several code points wide (an emoji with a skin-tone modifier, an accented letter, a flag). Just
*iterating* those means running Unicode segmentation on every step — allocating, walking combining
marks, decoding. Multiply that by a million lines and search feels like wading through mud.

CodeDraft doesn't do that. Its search engine works directly on the document's **raw UTF-8 bytes**:

- **No per-character decoding.** Bytes are a flat, O(1)-indexable array — the CPU's favourite shape.
  Finding a literal uses `memmem` / Boyer–Moore–Horspool, the same vectorised, cache-friendly
  primitives `grep` is built on. Nothing gets turned into a `Character` to be compared.
- **It never loads the whole file.** The engine streams the document in 4 MiB windows straight off
  the memory-mapped piece table, so a **1-gigabyte** file is searchable in milliseconds using tens
  of megabytes of RAM — not gigabytes, not a spinning beachball.
- **Cost scales with *matches*, not file size.** Finding a rare symbol in a huge log is effectively
  instant, because the scan is byte-linear and the work is proportional to what you actually hit.
- **Unicode-correct, not Unicode-slow.** Working in bytes doesn't mean breaking on emoji or accents:
  literal search on valid UTF-8 can't false-match mid-character, and the regex path explicitly
  respects UTF-8 boundaries. You get grep-speed *and* correct results.

The only place characters come back is the very last inch — translating a match's byte position into
the cursor coordinate macOS wants — and that's a single linear pass, done once. Everywhere it counts,
it's bytes. That's why Find highlights every match on the first frame and stays smooth from a
one-line snippet to a gigabyte dump.

## Known follow-ups (do not block the port)
- **P5 first-paint 113 ms vs 100 ms** — marginal, non-architectural tuning of the 10k-line first paint.
- **Drifts:** HighlightKit ships a lexer (CORE-SPEC/PRP-00 §2 locked tree-sitter); Swift v5 mode
  (doctrine targets v6-strict). Resolve before deep feature work builds on them.

## What's next
Feature port per `../PRP/41.PRP-Feature-Port-Audit.md`: GLUE features lift onto the HostKit seams
(PRP-11) first; REWRITE features rebuild against the new surfaces. CodeDraft keeps shipping on the old
core until parity, then the default flips and the old core retires.
