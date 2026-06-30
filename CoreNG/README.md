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

## Known follow-ups (do not block the port)
- **P5 first-paint 113 ms vs 100 ms** — marginal, non-architectural tuning of the 10k-line first paint.
- **Drifts:** HighlightKit ships a lexer (CORE-SPEC/PRP-00 §2 locked tree-sitter); Swift v5 mode
  (doctrine targets v6-strict). Resolve before deep feature work builds on them.

## What's next
Feature port per `../PRP/41.PRP-Feature-Port-Audit.md`: GLUE features lift onto the HostKit seams
(PRP-11) first; REWRITE features rebuild against the new surfaces. CodeDraft keeps shipping on the old
core until parity, then the default flips and the old core retires.
