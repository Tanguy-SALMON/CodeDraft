# PRP 31 — Performance Benchmarks on the Website

**Section:** Marketing / trust  ·  **CoreNG status:** NEW (no legacy equivalent)  ·  **difficulty: 2/5**

---

## 1. What it is (user-facing)

The landing page gets a **"Performance" section** that shows, in plain numbers, how fast CodeDraft opens files of every size, how little memory it uses, and how small the app is — the same way a laptop spec sheet shows benchmarks, not marketing adjectives.

---

## 2. Page design & layout (UX/UI)

Placement: a new full-width section on `index.html`, after the feature cards, before the download CTA — performance is the closing argument right before "download it."

**Section anatomy, top to bottom:**

1. **Section header** — small eyebrow label "Benchmarks", big headline e.g. "Fast, measured, not claimed." Sub-line: "Last measured on Apple Silicon, build `v{version}` — {date}."
2. **Stat strip** (4 cards, single row on desktop, stacked on mobile) — the headline numbers, huge digits + small label underneath, matching the existing feature-card visual language (muted glass card, subtle hover lift, same border/shadow tokens as the feature grid):
   - **Cold launch** — "142 ms" / "to interactive"
   - **1 GB file open** — "0.8 s" / "to usable"
   - **Idle memory** — "24 MB" / "empty window"
   - **App size** — "38 MB" / "download"
3. **Open-time by file size** — a small horizontal bar-chart row, one bar per tier (Small · Medium · Large · Huge — matching BenchKit's own corpus tiers so the labels are truthful), each bar animates its width in on scroll-into-view (same intersection-observer pattern already used for the feature-card entrance animation), value label at the bar's end.
4. **Feature count badge** — small pill, "47 features shipped" (or whatever the real count is), links to nothing, just a scale signal next to the chart.
5. **Footnote** — one muted line: method + hardware ("Measured with CodeDraft's own BenchKit gate suite on M-series Apple Silicon. Raw data: `benchmarks.json`."), with a link to the raw JSON for anyone who wants to verify it themselves — this is the credibility hook; specs.

No buttons/interactions beyond the existing card-hover micro-lift and the scroll-triggered bar-fill animation — this section is read-only, it doesn't need CTAs of its own (the download button below it is the CTA).

---

## 3. How each block works + API binding

Nothing on this page computes anything live — it is a **static site**, so every number above is a **build-time snapshot**, not a live measurement:

- A single file, **`benchmarks.json`**, sits at the repo root (or `docs/benchmarks.json`) and is the one source of truth for the whole section.
- `index.html` does a `fetch('benchmarks.json')` on load (or, since this is a static single-file site, the JSON can be inlined into a `<script type="application/json" id="perf-data">` block at build time to avoid a CORS/fetch dependency for a `file://` preview) and renders the stat strip + chart from it. No block reads anything else.
- **Where the JSON comes from**: a new `report` mode on the existing `Bench` CLI (`swift run Bench report`) that:
  - Runs the same P1/P2/P9/P10-style measurements `Bench e2e` already produces (open-time + RSS per corpus tier),
  - Shells out to measure the built `.app` bundle size,
  - Reads `CommandRegistry.all().count` (or a static list) for the feature count,
  - Serializes all of it to `benchmarks.json` with a `version` + `date` + `hardware` stamp.
- **Refresh cadence**: manual, tied to releases — regenerate `benchmarks.json` as part of cutting a release (alongside `make notarize`), commit it, done. No server, no cron, no live telemetry from users' machines.

---

## 4. Implementation instructions (no code yet)

### API / data side (CoreNG)

1. **Add a `report` subcommand to `Bench/main.swift`** alongside the existing `gen`/`run`/`e2e` subcommands. It should invoke the same measurement paths `e2e` already uses (open-time + RSS per tier from the generated corpus) and additionally shell out to compute the `.app` bundle size (`du -sh` equivalent) and the registered command count, then write one JSON file.
2. **Define the JSON shape once**, small and flat — per-tier `{name, sizeLabel, openMs, rssMb}` array, plus top-level `coldLaunchMs`, `idleMemoryMb`, `appSizeMb`, `featureCount`, `version`, `measuredAt`, `hardware`. Keep it flat enough that the website's render function is a single small loop, not a parser.
3. **Wire the app-size measurement into `build.sh`** (or have `Bench report` shell out and stat the already-built `CoreNG/CodeDraft.app` produced by `make app`) — don't duplicate the build step, just measure the existing output.
4. **Do not touch BufferKit/EditKit/RenderKit/SearchKit/ProfileKit/HighlightKit or ViewportSurface** — everything above lives entirely in `BenchKit`/`Bench`, which already exists precisely to observe the core without being part of it.

### Website side (repo root)

5. **Add the "Performance" section markup** to `index.html` in the existing section flow (after feature cards, before download CTA), reusing the existing glass-card CSS classes/design tokens rather than inventing new ones.
6. **Add the render function**: read the inlined/fetched JSON, populate the 4 stat cards, and build the bar-chart row (bar width = `openMs` scaled against the slowest tier). Reuse the existing scroll-triggered entrance-animation helper already used for feature cards for the bar-fill-in.
7. **Add the footnote + link to `benchmarks.json`** for transparency.

### Release process

8. **Document the one manual step** (in `CoreNG/DEPLOY.md` or this PRP's own notes): after `make notarize`, run `swift run Bench report > ../benchmarks.json`, review the diff, commit it with the release.

---

## 5. Test scenarios

1. `swift run Bench report` produces valid JSON matching the agreed shape, with all four corpus tiers present and non-zero. ✓
2. Deliberately corrupt/delete `benchmarks.json` → the website section fails gracefully (hides itself or shows a "benchmarks unavailable" placeholder), never a broken layout or console error visible to a user. ✓
3. Open `index.html` locally (`file://`) → the Performance section renders without a network request failing (confirms the inline-JSON approach was used, not a bare `fetch` that CORS-blocks on `file://`). ✓
4. Resize to mobile width → stat strip stacks to a single column, bar chart remains legible (labels don't clip). ✓
5. Scroll the section into view → bars animate in once, do not re-trigger on scroll-up/scroll-down thrash. ✓
6. Re-run `Bench report` after a real BufferKit/RenderKit change → numbers visibly move, proving the pipeline reflects reality rather than being hardcoded. ✓
