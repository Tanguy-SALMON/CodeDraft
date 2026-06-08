# Asset Audit — CodeDraft

CotEditor's **source code is Apache-2.0** (free to reuse, modify, and sell), but its
**image resources are [CC BY-NC-ND 4.0](https://creativecommons.org/licenses/by-nc-nd/4.0/)** —
they **cannot be modified or used commercially**. Before any commercial / App Store release,
every inherited image below must be **replaced with your own art** or **dropped**.

Legend: ✅ already yours · ⚠️ inherited CotEditor art — replace · 🟢 not artwork (safe to keep)

## App icon
- ✅ `Resources/AppIcon.icon` (`Mushroom.png`, `Outline.svg`) — your own.

## Assets.xcassets
- 🟢 **6 `*.colorset`** — colors are not copyrightable; safe to keep.
- ⬜ **`StatusBarIcon.imageset`** — *verify it's your own art* (you added it; it should be).
- ⚠️ **`split.add.imageset`** — CotEditor art → replace.
- ⚠️ **18 `*.symbolset`** (custom symbols) — CotEditor art → redraw, or switch the code to an
  Apple **SF Symbol** via `Image(systemName:)` and delete the `.symbolset`:

| Custom symbol | Suggested SF Symbol (verify) |
|---|---|
| `text.wrap` | `arrow.turn.down.left` |
| `text.wrap.slash` | redraw / hide |
| `text.indentguides` | redraw |
| `text.pageguide` | redraw |
| `text.vertical` | `character.vertical` (redraw) |
| `text.square.fill` | `character.textbox` |
| `text.commentout` | `text.bubble` |
| `list.bullet.square.fill` | `list.bullet.rectangle` |
| `arrow.alias.fill` | `arrow.up.right` |
| `tab.forward` | `arrow.right.to.line` |
| `tab.forward.split` | `rectangle.split.2x1` |
| `paragraphsign.slash` | `paragraphsign` |
| `folder.badge.magnifyingglass` | `folder.badge.questionmark` |
| `cube.square.fill` | `cube` |
| `f.cursive.square.fill` | `f.cursive` |
| `espresso` | `cup.and.saucer` |
| `bag.coffee` | `cup.and.saucer` |
| `emoji` | `face.smiling` |

> SF Symbol names above are starting points — confirm each renders before deleting the original.

## Help book
- ⚠️ `Resources/*.help/` — ~48 CotEditor screenshots/artwork → **replace, or remove the bundled
  help entirely** (the simplest option for a fork).

## Not artwork (safe)
- 🟢 Themes (`*.cottheme`) — JSON data, your own.
- 🟢 Syntax definitions (`*.cotsyntax`) — data under Apache-2.0, not images.

## Checklist
- [ ] Confirm `StatusBarIcon` is original
- [ ] Redraw the 18 custom symbols, or swap to SF Symbols + delete `.symbolset`
- [ ] Replace `split.add`
- [ ] Replace or drop the help-book images
- [ ] Re-audit `Assets.xcassets` once symbols are handled
