# P28 — Per-Window Timing Metrics

**Status:** Planned  
**Difficulty:** 2 / 5  
**Files touched:** ~5 (no core modules)

---

## 1. What the user sees today (the bug)

Every open window shows the same `launch 312 ms` badge in the bottom status strip.
That number is `AppDelegate.launchMillis` — a single wall-clock measurement from
process start. Opening a second file shows the same stamp as the first window.

## 2. Target experience

The status strip right edge shows **one metric at a time** — always the most-recent
operation for that specific window:

```
Ln 4, Col 12  ·  UTF-8  ·  LF  ·  Swift         ⚡ Opened 340 ms
                                                  ⏱ Saved 8 ms        ← fades in after save
                                                  ⚡ Reformatted 1.2 s ← replaces Saved
```

- Fades out automatically after **4 s** (spring fade 0.3 s)
- Tapping the metric opens a **Timing log popover**: last 20 ops, most recent first
- Metrics < 5 ms are suppressed (keyboard noise)
- `reduce-motion` users get instant show/hide instead of fade

---

## 3. Metrics to track

| Label | Trigger point | Duration measured |
|-------|--------------|-------------------|
| `Opened` | `make()` → after `buildUI` | file read + first render |
| `Saved` | `⌘S` start → write-to-disk complete | only the write |
| `Extracted` | extraction start → `ExtractionHUD.hide()` | total extraction + focus-file pick |
| `Reformatted` | reformat command start → buffer replace | process execution + apply |
| `Replaced N` | replace-all start → done | find + replace loop |

---

## 4. Architecture

### 4a. New seam — `WindowSurfaces.reportTiming`

**File:** `CoreNG/Editor/Sources/HostKit/Surfaces.swift`

Add to `WindowSurfaces` (inside the `#if canImport(AppKit)` block):

```swift
// Timing seam: AppShell fills in during buildUI; features call to surface
// a per-window operation metric in the status strip.
public var reportTiming: ((String, TimeInterval) -> Void)?
```

Features call it as:
```swift
ctx.surfaces.reportTiming?("Extracted", elapsed)
```

### 4b. Per-window open clock

**File:** `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`

In `make(url:displayName:coordinator:)`, capture `CFAbsoluteTimeGetCurrent()` before the
`loadContent` task:

```swift
let openStart = CFAbsoluteTimeGetCurrent()
Task { @MainActor in await wc.loadContent(url: url, openStart: openStart) }
```

In `buildUI(surface:openResult:language:)`, after `strip` is created and wired, report:

```swift
let elapsed = CFAbsoluteTimeGetCurrent() - openStart
if elapsed >= 0.005 {   // suppress < 5 ms
    strip.reportTiming(label: "Opened", ms: elapsed * 1000)
}
```

Remove the existing `if let ms = AppDelegate.launchMillis { strip.setLaunch(ms: ms) }` line.
The per-window open time replaces it entirely.

### 4c. `TimingLog` model

**File:** `CoreNG/Editor/Sources/AppShell/TimingLog.swift` *(new)*

```swift
struct TimingEntry {
    let label: String
    let ms: Double          // wall-clock milliseconds
    let date: Date
}

@MainActor
final class TimingLog {
    private(set) var entries: [TimingEntry] = []
    private let capacity = 20

    func record(label: String, ms: Double) {
        entries.insert(TimingEntry(label: label, ms: ms, date: Date()), at: 0)
        if entries.count > capacity { entries.removeLast() }
    }
}
```

### 4d. Upgrade `StatusStripView`

**File:** `CoreNG/Editor/Sources/AppShell/StatusStripView.swift`

**Changes:**

1. Replace `private let launchLabel = makeLabel()` with:
   ```swift
   private let timingLabel = makeLabel()
   private var timingLog = TimingLog()
   private var fadeTask: Task<Void, Never>?
   private var clickMonitor: Any?
   ```

2. In `setup()`: wire `timingLabel` with the bolt icon as before. Add a click area
   (an invisible `NSButton` over the bolt+label, `bezelStyle = .inline, isBordered = false`)
   that calls `showTimingPopover()`.

3. Replace `setLaunch(ms:)` with:
   ```swift
   func reportTiming(label: String, ms: Double) {
       guard ms >= 5 else { return }   // suppress noise
       timingLog.record(label: label, ms: ms)
       let text = formatted(label: label, ms: ms)
       timingLabel.stringValue = text
       timingLabel.toolTip = "Tap to view timing log"

       // Animate in
       let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
       if reduceMotion {
           timingLabel.alphaValue = 1
       } else {
           timingLabel.alphaValue = 0
           NSAnimationContext.runAnimationGroup { ctx in
               ctx.duration = 0.2
               ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
               timingLabel.animator().alphaValue = 1
           }
       }

       // Auto-fade after 4 s
       fadeTask?.cancel()
       fadeTask = Task { @MainActor [weak self] in
           try? await Task.sleep(nanoseconds: 4_000_000_000)
           guard !Task.isCancelled else { return }
           self?.fadeOutTimingLabel()
       }
   }

   private func fadeOutTimingLabel() {
       let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
       if reduceMotion { timingLabel.alphaValue = 0; return }
       NSAnimationContext.runAnimationGroup { ctx in
           ctx.duration = 0.3
           ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
           timingLabel.animator().alphaValue = 0
       }
   }

   private func formatted(label: String, ms: Double) -> String {
       ms >= 1000
           ? String(format: "%@ %.1f s", label, ms / 1000)
           : String(format: "%@ %.0f ms", label, ms)
   }
   ```

4. Add `showTimingPopover()`:
   ```swift
   private func showTimingPopover() {
       let popover = NSPopover()
       popover.contentViewController = NSHostingController(
           rootView: TimingLogView(entries: timingLog.entries)
       )
       popover.behavior = .transient
       popover.contentSize = NSSize(width: 260, height: min(20 + timingLog.entries.count * 28, 380))
       popover.show(relativeTo: timingLabel.bounds, of: timingLabel, preferredEdge: .maxY)
   }
   ```

### 4e. `TimingLogView` (SwiftUI)

**File:** `CoreNG/Editor/Sources/AppShell/TimingLogView.swift` *(new)*

```swift
import SwiftUI

struct TimingLogView: View {
    let entries: [TimingEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Timing Log")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            Divider()

            if entries.isEmpty {
                Text("No operations recorded yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                            HStack {
                                Text(entry.label)
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(formatted(entry.ms))
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(entry.date, style: .time)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 60, alignment: .trailing)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            Divider().padding(.leading, 12)
                        }
                    }
                }
            }
        }
        .frame(width: 300)
    }

    private func formatted(_ ms: Double) -> String {
        ms >= 1000
            ? String(format: "%.1f s", ms / 1000)
            : String(format: "%.0f ms", ms)
    }
}
```

### 4f. Wire `reportTiming` in `buildUI`

**File:** `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`

In `buildUI`, after `strip` is created, fill the seam:

```swift
// Timing seam — features call ctx.surfaces.reportTiming?("Label", elapsed)
// which forwards to the per-window status strip.
ctx.surfaces.reportTiming = { [weak strip] label, elapsed in
    strip?.reportTiming(label: label, ms: elapsed * 1000)
}
```

### 4g. Wire save timing

**File:** `CoreNG/Editor/Sources/AppShell/EditorWindowController.swift`

In the save action (wherever `⌘S` is handled / `FileService.save()` is called):

```swift
let t0 = CFAbsoluteTimeGetCurrent()
try await fileService.save(buffer, to: url)
let elapsed = CFAbsoluteTimeGetCurrent() - t0
ctx.surfaces.reportTiming?("Saved", elapsed)
```

### 4h. Wire extraction timing

**File:** `CoreNG/Editor/Sources/Features/Extraction/ExtractionFeature.swift`

Wrap each extraction path:

```swift
let t0 = CFAbsoluteTimeGetCurrent()
// ... existing extraction call ...
ExtractionHUD.shared.hide()
let elapsed = CFAbsoluteTimeGetCurrent() - t0
ctx.surfaces.reportTiming?("Extracted", elapsed)
```

---

## 5. Implementation steps (in order)

```
Step 1  Add reportTiming seam to WindowSurfaces (HostKit/Surfaces.swift)
Step 2  Create TimingLog.swift (new file, AppShell target)
Step 3  Create TimingLogView.swift (new file, AppShell target)
Step 4  Rewrite timing section of StatusStripView (replace setLaunch → reportTiming)
Step 5  Thread openStart through loadContent → buildUI; wire ctx.surfaces.reportTiming
Step 6  Wire save timing in EditorWindowController save path
Step 7  Wire extraction timing in ExtractionFeature
Step 8  Build + verify: open a file → "Opened N ms" appears, fades; save → "Saved N ms"
Step 9  Test timing popover: tap metric → popover lists last 20 ops
Step 10 Test multi-window: two windows show independent timings
```

---

## 6. Test scenarios

1. **Open** — open a 10 MB file → status strip shows `Opened 1.4 s`, fades after 4 s
2. **Open (fast)** — open a 1 KB file → `Opened 18 ms`, fades after 4 s
3. **Save** — ⌘S → `Saved 6 ms` replaces the open metric
4. **Extraction** — drop a `.zip` → `Extracted 320 ms` after HUD dismisses
5. **Auto-fade** — metric disappears on its own after 4 s; no leftover label
6. **Multi-window** — window A: `Opened 40 ms`; window B (different file): `Opened 120 ms`; independent
7. **Timing popover** — tap the metric → popover shows Opened + Saved entries in order
8. **Suppress noise** — operation < 5 ms → no metric shown
9. **Reduce motion** — `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` → no animations, instant show/hide
10. **Launch time removed** — no window ever shows the old `launch NNN ms` app-level badge
