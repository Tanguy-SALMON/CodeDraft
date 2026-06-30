# PRP-15 — Docked Side Panels (replace floating overlays with `NSSplitViewController`)

| Field | Value |
|---|---|
| **ID** | PRP-15 |
| **Title** | Make Navigator + Inspector native docked sidebars (split-view panes the editor sits between), not floating glass cards layered over the editor |
| **Module(s)** | `AppShell/` — `EditorWindowController` (layout host), reusing `SidePanelViewController` (unchanged) and the existing toolbar toggles. Center pane hosts the `EditingSurface` from PRP-12. |
| **Depends on** | Pairs with PRP-12 (`EditingSurface` is the center pane). The good reference already exists in history: commit `65bc641`. |
| **Status** | TODO |

> Obeys `PRPs-UX/UX-00`: §1 **Deference** ("the document is the hero; chrome recedes"), §1 **mantra**
> ("if a native control/material does it, use that — invent nothing"), §3 (sidebars use **`.sidebar`
> material inside a split view**; floating material is for the *Floating Panel / palette*, **not**
> structural chrome).

---

## 2. Objective

The Navigator and Inspector are currently **floating, inset, rounded, shadowed glass cards positioned
`.above` the editor** — the editor fills the whole window *behind* them, so the document is hidden and
only peeks out at the window edges. They read as detached widgets and nothing is flush. This is a
**structural** error: sidebars must be **layout siblings** the content lays out *beside*, not overlays
the content lays out *behind*.

Replace the overlay layout with a **three-pane `NSSplitViewController`**: **Navigator │ Editor │
Inspector**. Each side pane is a native, collapsible **sidebar split-view item** (`.sidebar` material,
full height, flush to the window edge, system divider, no margin / no rounded outer corners / no drop
shadow). The editor pane reflows to the space between them. Keep the existing toolbar toggles, but
drive them through `splitViewItem.isCollapsed` (system slide animation).

The panel **content** views are already correct and are reused as-is.

---

## 3. Contract coverage

- **`../PRP.md` §6 "System-native everything … standard system behaviors."** Sidebars become the
  standard `NSSplitViewController` sidebar pattern (collapse, divider, restoration, full-height
  vibrancy) instead of a bespoke overlay.
- **UX-00 Deference / document-is-the-hero.** With the panels docked, the editor occupies the real
  remaining space and is never covered. Chrome recedes; content dominates.
- No engine/perf impact — this is cold-path window chrome (doctrine §3 cold path: keep it simple,
  native).

---

## 4. Background the executor needs

### 4.1 What already exists (reuse, don't rebuild)
- `SidePanelViewController` — **already correct**: an `NSViewController` whose view is an
  `NSVisualEffectView` with `material = .sidebar`, plus `setNavigatorItem(symbol:text:)` and
  `setInspectorRows(_:)`. **Do not restyle it.** It just needs to be hosted as a split-view item.
- Toolbar items `toggleLeft` / `toggleRight` (`sidebar.leading` / `sidebar.trailing`) and the
  `toggleLeftPanel(_:)` / `toggleRightPanel(_:)` actions — keep them; re-point their bodies.
- `refreshInspector()` (updates Lines/Words/Characters/Encoding/Language) — unchanged.
- The center content is the **`EditingSurface.view`** from PRP-12 (rich or viewport). If PRP-12 isn't
  in yet, host the current `codeEditor`/`renderView` directly and adapt when PRP-12 lands.

### 4.2 What to remove
Everything that makes them float (in `EditorWindowController`):
- the `backdrop`/`root` overlay scaffold and the `positioned: .above` card containers,
- `panelMargin`, `offLeft`/`offRight`, `panelWidth` edge-pin constraints + the leading/trailing
  `animator().constant` slide,
- the per-card `cornerRadius` / `NSShadow` / `shadowOpacity` / `shadowRadius`,
- the "floating frosted capsule" status island (re-dock the status strip as a normal bottom bar; see
  Step 4).

### 4.3 The native pattern (how Finder/Xcode/Mail do it)
`NSSplitViewController` with three `NSSplitViewItem`s:
- left = `NSSplitViewItem(sidebarWithViewController:)` → automatic `.sidebar` vibrancy + collapse
  behavior + a system divider;
- center = a normal `NSSplitViewItem(viewController:)` holding the editor; `holdingPriority` low so it
  takes the slack;
- right = an **inspector** item: `NSSplitViewItem(sidebarWithViewController:)` (or
  `inspectorWithViewController:` on macOS where available) for the trailing sidebar.
Collapse via `splitViewItem.animator().isCollapsed = …`. Widths via `minimumThickness` /
`maximumThickness`; let the system persist via autosave name.

---

## 5. Files

Modify:
```
Editor/Sources/AppShell/EditorWindowController.swift   // replace overlay scaffold with NSSplitViewController; re-point toggles
```
(Reuse unchanged: `SidePanelViewController.swift`, the toolbar item builders, `refreshInspector()`.)
Optionally add:
```
Editor/Sources/AppShell/EditorSplitController.swift     // small NSSplitViewController subclass if it keeps the window controller clean
Editor/Tests/AppShellTests/SplitLayoutTests.swift
```

---

## 6. Steps

### Step 1 — Build the three-pane split controller
**Goal:** Navigator │ Editor │ Inspector as real panes.

**Do:**
1. Create an `NSSplitViewController`. Add:
   - `NSSplitViewItem(sidebarWithViewController: leftPanel)` — `canCollapse = true`, sensible
     `minimumThickness`/`maximumThickness`, `collapseBehavior = .preferResizingSplitViewWithFixedSiblings`.
   - center `NSSplitViewItem(viewController: editorVC)` where `editorVC.view` = `EditingSurface.view`
     (PRP-12) or the current editor view; low `holdingPriority` so it absorbs resize.
   - right `NSSplitViewItem(sidebarWithViewController: rightPanel)` (trailing inspector), collapsible.
2. Set the split view's `autosaveName` so widths/collapse persist.
3. Make this split controller the window's `contentViewController`. **Delete** the `backdrop`/overlay
   `root` scaffold and all edge-pin/animator/shadow/cornerRadius code.

**Acceptance:** the window shows a flush left sidebar, the editor between, and a flush right inspector;
no margins, no rounded outer corners, no shadow; the document fills the center and is never covered.

---

### Step 2 — Re-point the toggles to `isCollapsed`
**Goal:** the existing toolbar buttons collapse/expand panes natively.

**Do:** `toggleLeftPanel` → `leftItem.animator().isCollapsed.toggle()`; `toggleRightPanel` →
`rightItem.animator().isCollapsed.toggle()` (then `refreshInspector()` when expanding). Remove the old
constant-slide animation. Keep the `sidebar.leading`/`sidebar.trailing` symbols and selectors.

**Acceptance:** both buttons collapse/expand with the standard sidebar slide; collapsed-by-default
preserved; toolbar button selected-state reflects collapse state.

---

### Step 3 — Keep panel content as-is
**Goal:** no restyle of the panel interiors.

**Do:** host the existing `leftPanel`/`rightPanel` `SidePanelViewController`s unchanged;
`setNavigatorItem(…)` and `refreshInspector()` continue to populate them. The `.sidebar` material now
comes naturally from the sidebar split-view item (the panel's own `NSVisualEffectView` can stay or be
simplified — do **not** add card chrome).

**Acceptance:** Navigator shows the document row; Inspector shows live Lines/Words/Characters/Encoding/
Language and updates on edit (the existing binding still fires).

---

### Step 4 — Re-dock the status strip
**Goal:** the bottom status is a normal docked bar, not a floating capsule.

**Do:** place the `StatusStripView` as a flush bottom bar of the editor pane (full width of the center
content, hairline `separatorColor` on top, `.headerView`/window-background material) — not a centered
floating capsule over the editor. Ln/Col, encoding, EOL, language, tier chip, launch time stay.

**Acceptance:** the status strip sits flush along the bottom of the editor area, full width, no float.

---

## 7. Tests

- **SplitLayoutTests** — the content view controller is an `NSSplitViewController` with 3 items; the
  two side items are collapsible sidebars; the center item has the lowest holding priority; toggling
  an item flips `isCollapsed`. (No geometry pixel asserts — structure only.)
- Manual visual check is the real gate (Step 9).

---

## 8. Definition of done

- [ ] Window content is a 3-pane `NSSplitViewController` (Navigator │ Editor │ Inspector).
- [ ] Side panes are flush, full-height, `.sidebar` material, system divider — **no margin, no rounded
      outer corners, no shadow, not `.above` the editor**.
- [ ] Editor pane reflows between the panes and is never covered; the document is the hero.
- [ ] Toolbar toggles drive `isCollapsed` with the system slide; collapsed by default; state reflected.
- [ ] Status strip re-docked as a flush bottom bar.
- [ ] Panel content (`SidePanelViewController`, `refreshInspector`) reused unchanged; only the host
      layout changed. Floating/“liquid-glass” material remains **only** on the palette/HUD/banner.

---

## 9. Manual verification

```bash
cd Editor && swift build && swift test --filter AppShell
```
Open a file: the left Navigator and right Inspector are flush native sidebars; collapse each with the
toolbar buttons (standard slide); the editor occupies the full space between them with text fully
visible (no panel covering it); the bottom status strip is a flush bar. Compare against the prior
floating-card screenshot — panels should now read as part of the window, not dropped on top of it.
Reference structure: commit `65bc641`.
