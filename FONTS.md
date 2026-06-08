# Installing fonts

CodeDraft's font picker lists a fixed set of monospace fonts. A font that isn't installed is shown as "— not installed". On macOS the simplest way to install them is [Homebrew](https://brew.sh).

## Install all of them

```
brew install --cask \
  font-jetbrains-mono \
  font-fira-code \
  font-source-code-pro \
  font-hack \
  font-cascadia-code \
  font-cascadia-mono \
  font-monaspace \
  font-commit-mono \
  font-geist-mono \
  font-departure-mono
```

## Install one

```
brew install --cask font-jetbrains-mono
```

## Cask names

| Font | Cask |
|---|---|
| JetBrains Mono | `font-jetbrains-mono` |
| Fira Code | `font-fira-code` |
| Source Code Pro | `font-source-code-pro` |
| Hack | `font-hack` |
| Cascadia Code | `font-cascadia-code` |
| Cascadia Mono | `font-cascadia-mono` |
| Monaspace (Neon, Argon, Krypton, Radon, Xenon) | `font-monaspace` |
| Commit Mono | `font-commit-mono` |
| Geist Mono | `font-geist-mono` |
| Departure Mono | `font-departure-mono` |

`font-monaspace` installs all five Monaspace families in one cask.

After installing, pick the font in Settings → Appearance → Font. No restart needed.

## Without Homebrew

Installing a font on macOS just means copying its `.ttf`/`.otf` files into `~/Library/Fonts`. No admin rights, no registration. Homebrew only automates the download.

The repo includes a script that downloads each font and copies it there:

```
sh install-fonts.sh
```

To do one font by hand — download the release zip, unzip it, copy the font files:

```
curl -fL https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip -o /tmp/font.zip
unzip -o /tmp/font.zip -d /tmp/font
find /tmp/font -name '*.ttf' -exec cp {} ~/Library/Fonts/ \;
```

The download URLs for every font are in `install-fonts.sh`. (This is also exactly what a one-click "Install font" button would run.)

## Notes

- If `brew` reports `unknown or unsupported macOS version`, update Homebrew first with `brew update`.
- Font Book also installs a font: download the file and double-click it.
