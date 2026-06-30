# CodeDraft — Core Rewrite & Feature Port: Living Plan

> Single status dashboard for replacing the CotEditor-derived core with **CoreNG** (the clean-room,
> performance-first engine) while keeping this folder as the shipping home. The detailed specs live in
> `PRP/40`–`48`; this file is the **map + current state**. Update it as waves land.

---

## The 3-phase arc

| Phase | What | Status |
|---|---|---|
| **1 — Build the core** | Clean-room engine in `../CodeTest`, proven faster via PRP-14 end-to-end gates | ✅ Done (2026-06-30) |
| **2 — Import the core** | Vendored snapshot at `CoreNG/Editor`, builds standalone, re-syncs from CodeTest | ✅ Done |
| **3 — Port the features** | Lift/rebuild the 30 CodeDraft features onto the HostKit seams, then flip + retire old core | ⏳ **In progress — Wave 0 next** |

**Phase-1 proof (PRP-14, 1 GB corpus):** P9 ~0.02× RSS · P2 open 62 ms · P3 keystroke 1.19 ms @1M lines ·
P4 60 fps · P1 160 ms · P12 24.6 ms. Only P5 first-paint marginal (113 vs 100 ms). Headline: **1 GB opens
in ~62 ms at ~20 MB resident** — the viewport streams the mmap'd piece table; it never loads the doc whole.

---

## Build & ship the CoreNG app

`CoreNG/build.sh` (+ `CoreNG/Makefile`) turns the SwiftPM package into a signed `CodeDraft.app`.
Auto-signs with the **Developer ID** in the keychain (ad-hoc fallback, no account needed). Full guide:
`CoreNG/DEPLOY.md`.

```bash
cd CoreNG
make run        # fastest loop — swift run TextCore, no bundle
make app        # release CodeDraft.app, signed, launched
make install    # → /Applications, launched
make notarize   # Developer-ID sign + notarize + staple (one-time creds in DEPLOY.md)
```

App identity is already set: bundle id `com.codedraft.CodeDraft`, hardened runtime, sandbox **off**
(for the `claude`/runner subprocesses), icon from `app-icon.png`. This front-loads most of Wave 4 §1–2.

## The documents

| Doc | Role |
|---|---|
| `PRP/40` | Clean-room functional spec (lineage-free; perf targets P1–P12) |
| `PRP/41` | **Feature-port audit** — 30 features → GLUE/REWRITE/HYBRID/NATIVE → 9 seams. The master **checklist**. |
| `PRP/42` | New-core good ideas / back-port shortlist |
| `PRP/43` | **Feature-Port Playbook** — locked decisions, sync model, GLUE/REWRITE recipes, waves. The **how**. |
| `PRP/44`–`48` | Per-wave implementation specs (one per wave below) |
| `CoreNG/PRPs/PRP-11` | HostKit seam contract (the 9 seams every feature attaches to) |
| `CoreNG/README.md` | Provenance, build, re-sync command, perf proof table |

---

## Locked decisions (PRP/43 §0)

1. **The product shell is CoreNG's AppShell.** Features port *onto* HostKit seams; the old
   `NSDocument`/`NSTextView` shell **retires** at the end.
2. **Features are isolated from the core.** All ported code lives in a new `Features` SPM target the
   core re-sync never overwrites. **Three boundary files** are forked: `Package.swift` (Features target),
   `AppShell/AppDelegate.swift` (`registerAll`), `AppShell/EditorWindowController.swift` (`wireDocument`).
   Adding a feature = one line in `FeatureBootstrap.makeFeatures` — AppShell is never edited again.

**Re-sync (core only, never clobbers our work):**
```bash
rsync -a --delete \
  --exclude '.build/' --exclude '/Bench/' --exclude '*.log' --exclude '.DS_Store' \
  --exclude '/Sources/Features/' --exclude '/Tests/FeaturesTests/' \
  --exclude '/Package.swift' \
  --exclude '/Sources/AppShell/AppDelegate.swift' \
  --exclude '/Sources/AppShell/EditorWindowController.swift' \
  ../CodeTest/Editor/ CoreNG/Editor/
```

---

## Waves (Phase 3) — tick features in PRP/41

| Wave | PRP | Goal | Features | Status |
|---|---|---|---|---|
| **0 — Skeleton** | 44 | `Features` target + `FeatureBootstrap`; prove seams end-to-end | Drafts silent-close (#1) · ⌘⇧K search (#2/#26) | ✅ **Done** — build green, 17 tests, launches |
| **1 — GLUE** | 45 | Lift core-agnostic features | favorites #12 · runners #23/#23a · extraction #11/#15 · paste #29 · chat #20/#30 · semantic #27 · drop #8 · grammars #17/#22 | 🟢 **Done:** Favorites ✅ Extraction ✅ Chat ✅ Runner ✅ Paste ✅ Semantic ✅ Drop-to-open #8 ✅ (125 tests). **Deferred:** grammar verify #17/#22 |
| **2 — HYBRID** | 46 | Service lift + thin surface rebuild | themes #7 · reformat #24 | 🟢 **Done** — both, 167 tests; edit-provenance seam proven |
| **3 — REWRITE** | 47 | Surface-coupled rebuilds | **change-markers #28 (keystone, first)** · minimap #16 · find #10/#14 · multi-cursor #19 · results #25 · grid #3 | 🟢 **Done** — all 6, 210 tests; **keystone proven** (DecorationStore carried #28, no seam gaps) |
| **4 — Package & flip** | 48 | Ship it | CoreNG → signed `CodeDraft.app`, parity, flip default, retire old core | 🟡 **Tooling done** (build.sh sign/notarize, icon, v2 tag, ~/Builds archive). **Left:** parity check · perf-gate re-run · flip default · retire old core |

**NATIVE already (verify-only, no port):** menu declutter #4/#21 · keyboard shortcuts #13 · large-file
search #33 · menu-bar icon + reopen-at-position + always-on menu bar #34/#35/#36.

> **Lesson — don't fan out CoreNG ports across `isolation:"worktree"` agents.** Those worktrees were
> created at the repo **root commit** (which predates the CoreNG import), so they had **no CoreNG to
> build against**; the agents fell back to the absolute main-tree path and wrote there *concurrently*,
> colliding and leaving partial/broken files. Only **Favorites** produced complete, building, tested
> code (salvaged + vetted + committed `8802601`). **Do the remaining Wave 1+ ports in the main tree**
> (sequentially, or with non-worktree agents pointed at the live tree), each its own commit. The seams
> and recipes are unchanged — only the execution model changes.

---

## Per-wave rhythm (PRP/43 §6)

1. Re-sync core from CodeTest if it advanced.
2. Implement the wave (GLUE or REWRITE recipe), each feature its own commit.
3. `cd CoreNG/Editor && swift build && swift test` green.
4. `swift run TextCore`, verify each feature by hand; tick PRP/41.
5. Commit the wave on `feat/core-ng-import`.

---

## Current state (2026-06-30)

- **Branch:** `feat/core-ng-import`.
- **Done:** Phases 1–2; agent's loose polish recovered + re-synced; all port PRPs (43–48) written + indexed.
- **Immediate next step:** **Wave 0 (PRP/44)** — scaffold `Features` + `FeatureBootstrap` (the two
  boundary edits), then port Drafts silent-close + ⌘⇧K search as the seam proof. If HostKit carries it
  with zero core changes, Waves 1→4 roll mechanically.

## Open follow-ups (don't block the port)

- **Pre-existing test failure** `AppShellTests/SurfaceRouterTests.testRichFastBoundary` — fails on the
  imported HEAD *independently of the feature port* (rich/fast/viewport tier-boundary threshold drift).
  Fix upstream in CodeTest (core flows one-way), not by hand-patching CoreNG. Related to P5/routing tuning.
- P5 first-paint 113 ms vs 100 ms — non-architectural tuning (address in Wave 4).
- HighlightKit ships a lexer; spec locks tree-sitter — resolve before deep highlight-dependent features.
- CoreNG at Swift v5 mode; doctrine targets v6-strict.
- `Document.swift` title-bar rename fix (old core) committed `af56c43`, **PENDING USER VALIDATION** —
  validate behavior, then reproduce in CoreNG as #18 (Wave 4 parity).
