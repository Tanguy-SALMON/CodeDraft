#!/bin/sh
#
# Install CodeDraft's curated monospace fonts without Homebrew.
#
# A "font install" on macOS is just copying .ttf/.otf files into
# ~/Library/Fonts. This script downloads each font's release zip, unzips it,
# and copies the font files there. No admin rights, no registration needed.
#
# Usage:  sh install-fonts.sh
#

DEST="$HOME/Library/Fonts"
mkdir -p "$DEST"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for url in \
  "https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip" \
  "https://github.com/tonsky/FiraCode/releases/download/6.2/Fira_Code_v6.2.zip" \
  "https://github.com/adobe-fonts/source-code-pro/releases/download/2.042R-u/1.062R-i/1.026R-vf/TTF-source-code-pro-2.042R-u_1.062R-i.zip" \
  "https://github.com/source-foundry/Hack/releases/download/v3.003/Hack-v3.003-ttf.zip" \
  "https://github.com/microsoft/cascadia-code/releases/download/v2407.24/CascadiaCode-2407.24.zip" \
  "https://github.com/githubnext/monaspace/releases/download/v1.400/monaspace-static-v1.400.zip" \
  "https://github.com/eigilnikolajsen/commit-mono/releases/download/v1.143/CommitMono-1.143.zip" \
  "https://github.com/vercel/geist-font/releases/download/v1.7.2/geist-font-v1.7.2.zip" \
  "https://github.com/rektdeckard/departure-mono/releases/download/v1.500/DepartureMono-1.500.zip"
do
  name=$(basename "$url")
  printf '==> %s\n' "$name"
  if curl -fL --progress-bar "$url" -o "$tmp/dl.zip"; then
    unzip -oq "$tmp/dl.zip" -d "$tmp/x" || printf '    unzip failed, skipping\n'
  else
    printf '    download failed, skipping\n'
  fi
done

# Copy every font file found into ~/Library/Fonts.
find "$tmp/x" -type f \( -iname '*.ttf' -o -iname '*.otf' \) -exec cp {} "$DEST/" \;
count=$(find "$DEST" -type f \( -iname '*.ttf' -o -iname '*.otf' \) | wc -l | tr -d ' ')

printf 'Done. ~/Library/Fonts now holds %s font files.\n' "$count"
printf 'Pick a font in CodeDraft: Settings > Appearance > Font.\n'
