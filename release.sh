#!/usr/bin/env bash
#
# Release CodeDraft.app — produce a notarized, stapled, drag-to-install DMG.
#
# Pipeline:  build → Developer ID sign (hardened runtime) → notarize → staple
#            → build installer DMG (app + /Applications alias) → sign → notarize → staple
#
# The result opens on any Mac with NO Gatekeeper warning (ticket stapled into
# both the app and the DMG, so it verifies even offline).
#
# Usage:
#   ./release.sh                 # full release: build, sign, notarize, DMG
#   ./release.sh --no-build      # skip the build step, use the existing CodeDraft.app
#   ./release.sh --skip-notarize # sign + DMG only (fast local check; NOT distributable)
#   ./release.sh --dry-run       # print every command without running it
#   ./release.sh --open          # reveal the finished DMG in Finder when done
#
# Output:
#   ~/Builds/CodeDraft-builds/CodeDraft-v<version>-<YYYYMMDD-HHMMSS>-<hash>.dmg
#
# Prerequisites (one-time):
#   • Developer ID Application identity in the login keychain
#       security find-identity -v -p codesigning      # must list "Developer ID Application"
#   • A notarytool keychain profile named below ($NOTARY_PROFILE)
#       xcrun notarytool store-credentials "notarytool-profile" \
#         --apple-id <id> --team-id BXH6425K7L --password <app-specific-pw>
#
set -euo pipefail
cd "$(dirname "$0")"

# ── colors ───────────────────────────────────────────────────────────────────
RED='\033[1;31m'; GREEN='\033[1;32m'; YELLOW='\033[1;33m'
CYAN='\033[1;36m'; DIM='\033[2m'; BOLD='\033[1m'; RESET='\033[0m'
step()    { echo -e "\n${CYAN}==>${RESET} ${BOLD}$1${RESET}"; }
info()    { echo -e "    ${DIM}$1${RESET}"; }
ok()      { echo -e "    ${GREEN}$1${RESET}"; }
warn()    { echo -e "    ${YELLOW}WARNING: $1${RESET}"; }
fail()    { echo -e "\n${RED}ERROR: $1${RESET}\n"; exit 1; }

# ── flags ────────────────────────────────────────────────────────────────────
DO_BUILD=true
DO_NOTARIZE=true
DRY_RUN=false
DO_OPEN=false
for arg in "$@"; do
  case "$arg" in
    --no-build)      DO_BUILD=false ;;
    --skip-notarize) DO_NOTARIZE=false ;;
    --dry-run)       DRY_RUN=true ;;
    --open)          DO_OPEN=true ;;
    -h|--help)       grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "Unknown argument: $arg (use --help)" ;;
  esac
done

run() { if $DRY_RUN; then echo -e "    ${DIM}\$ $*${RESET}"; else "$@"; fi; }

# ── config ───────────────────────────────────────────────────────────────────
APP_NAME="CodeDraft"
APP_BUNDLE="${APP_NAME}.app"
ENTITLEMENTS="CodeDraft/CodeDraft-AdHoc.entitlements"
SIGNING_ID="Developer ID Application: Tanguy SALMON (BXH6425K7L)"
NOTARY_PROFILE="notarytool-profile"
OUT_DIR="${HOME}/Builds/CodeDraft-builds"

# ── preflight ────────────────────────────────────────────────────────────────
step "Preflight"
security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application" \
  || fail "No 'Developer ID Application' identity in keychain.\n       security find-identity -v -p codesigning"
ok "Developer ID identity present"

if $DO_NOTARIZE; then
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || fail "Notary profile '$NOTARY_PROFILE' missing/invalid.\n       xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --team-id BXH6425K7L --apple-id <id> --password <app-pw>"
  ok "Notary profile '$NOTARY_PROFILE' OK"
else
  warn "--skip-notarize: result will NOT pass Gatekeeper on other Macs"
fi

[ -f "$ENTITLEMENTS" ] || fail "Entitlements not found: $ENTITLEMENTS"

# ── 1. build ─────────────────────────────────────────────────────────────────
if $DO_BUILD; then
  step "Build (release, no launch)"
  run ./build_app.sh --no-launch || fail "build_app.sh failed"
else
  info "--no-build: using existing $APP_BUNDLE"
fi
[ -d "$APP_BUNDLE" ] || fail "$APP_BUNDLE not found (run without --no-build)"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "0.0.0")
HASH=$(git rev-parse --short HEAD 2>/dev/null || echo "nogit")
TS=$(date '+%Y%m%d-%H%M%S')
mkdir -p "$OUT_DIR"
DMG_PATH="${OUT_DIR}/${APP_NAME}-v${VERSION}-${TS}-${HASH}.dmg"
info "Version ${VERSION} (commit ${HASH})"

# ── 2. Developer ID sign with hardened runtime ───────────────────────────────
# Notarization REQUIRES the hardened runtime (--options runtime). build_app.sh
# only ad-hoc signs, so we re-sign here with the real identity + entitlements
# (sandbox off / library-validation off so the AI Chat panel can spawn `claude`).
step "Code sign with Developer ID (hardened runtime)"
pkill -9 "$APP_NAME" 2>/dev/null || true; sleep 0.3
if ! $DRY_RUN; then
  # Reject debug/preview artifacts outright: a Release build must not contain
  # *.debug.dylib or __preview.dylib (those are unsigned Xcode debug-dylib /
  # SwiftUI-preview stubs and Apple's notary rejects them). If present, this
  # is a Debug bundle — rebuild Release.
  if find "$APP_BUNDLE/Contents/MacOS" \( -name '*.debug.dylib' -o -name '__preview.dylib' \) 2>/dev/null | grep -q .; then
    fail "$APP_BUNDLE contains debug/preview dylibs — not notarizable.\n       Rebuild Release: ./release.sh   (without --no-build)"
  fi
  # Sign nested Mach-O (dylibs, frameworks, helper executables) bottom-up
  # first, each with the hardened runtime + secure timestamp, THEN the outer
  # app. Notarization requires every embedded binary to carry a Developer ID
  # signature with a timestamp — a single top-level sign would miss them.
  while IFS= read -r nested; do
    info "signing nested: ${nested#$APP_BUNDLE/}"
    codesign --force --timestamp --options runtime --sign "$SIGNING_ID" "$nested" \
      || fail "Failed to sign nested binary: $nested"
  done < <(find "$APP_BUNDLE/Contents" \( -name '*.dylib' -o -name '*.framework' \) 2>/dev/null)
fi
run codesign --force --timestamp --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$SIGNING_ID" \
    "$APP_BUNDLE"
if ! $DRY_RUN; then
  codesign --verify --deep --strict --verbose=1 "$APP_BUNDLE" || fail "Signature verification failed"
fi
ok "Signed & verified"

# ── 3. notarize the app ──────────────────────────────────────────────────────
if $DO_NOTARIZE; then
  step "Notarize app"
  ZIP="/tmp/${APP_NAME}-notarize-$$.zip"
  info "Zipping for submission…"
  run ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP"
  info "Submitting to Apple (waits for the verdict; usually 1–5 min)…"
  if ! $DRY_RUN; then
    OUT=$(xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" \
            --output-format json --wait --timeout 30m 2>&1) || true
    STATUS=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin).get('status','unknown'))" 2>/dev/null || echo unknown)
    SUBID=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin).get('id','???'))" 2>/dev/null || echo ???)
    info "Submission ID: $SUBID — status: $STATUS"
    if [ "$STATUS" != "Accepted" ]; then
      echo "$OUT" | sed 's/^/        /'
      xcrun notarytool log "$SUBID" --keychain-profile "$NOTARY_PROFILE" 2>&1 | sed 's/^/        /' || true
      rm -f "$ZIP"; fail "App notarization failed (status: $STATUS)"
    fi
    rm -f "$ZIP"
  fi
  ok "App notarization Accepted"

  step "Staple app"
  run xcrun stapler staple "$APP_BUNDLE"
  ok "App stapled"
fi

# ── 4. build the installer DMG ───────────────────────────────────────────────
# Mount under /tmp (not /Volumes) to avoid the macOS 15+ Full-Disk-Access
# requirement on the calling terminal. The DMG carries the app + an alias to
# /Applications so the user drag-drops to install.
step "Build installer DMG"
info "→ $DMG_PATH"
if ! $DRY_RUN; then
  RAW="/tmp/${APP_NAME}-build-$$.dmg"
  MNT="/tmp/${APP_NAME}-mnt-$$"
  KB=$(/usr/bin/du -sk "$APP_BUNDLE" | awk '{print $1}')
  SIZE_MB=$(( (KB / 1024) * 2 + 50 ))   # 2× app + 50 MB headroom for the FS
  rm -f "$RAW"; hdiutil detach "$MNT" -force >/dev/null 2>&1 || true; rm -rf "$MNT"; mkdir -p "$MNT"

  hdiutil create -size "${SIZE_MB}m" -fs HFS+ -volname "$APP_NAME" -ov "$RAW" >/dev/null
  hdiutil attach -mountpoint "$MNT" -nobrowse "$RAW" >/dev/null
  ditto "$APP_BUNDLE" "$MNT/$APP_BUNDLE"
  ln -s /Applications "$MNT/Applications"     # drag-to-install target
  # Give the disk image the app's icon: a volume shows a custom icon only when
  # it has a /.VolumeIcon.icns at its root AND the volume's custom-icon flag
  # (SetFile -a C) is set. Without this Finder shows the generic DMG icon.
  ICNS="$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  if [ -f "$ICNS" ]; then
    cp "$ICNS" "$MNT/.VolumeIcon.icns"
    SetFile -a C "$MNT" 2>/dev/null || warn "SetFile unavailable — DMG keeps the generic icon"
  else
    warn "AppIcon.icns not found in bundle — DMG keeps the generic icon"
  fi
  hdiutil detach "$MNT" -force >/dev/null
  rm -f "$DMG_PATH"
  hdiutil convert "$RAW" -format UDZO -ov -o "$DMG_PATH" >/dev/null
  rm -f "$RAW"; rmdir "$MNT" 2>/dev/null || true
fi
ok "DMG created"

# ── 5. sign the DMG ──────────────────────────────────────────────────────────
step "Sign DMG"
run codesign --force --timestamp --sign "$SIGNING_ID" "$DMG_PATH"
ok "DMG signed"

# ── 6. notarize + staple the DMG ─────────────────────────────────────────────
# Stapling the DMG itself means it verifies even before the inner app is
# copied out — the cleanest Gatekeeper experience for a downloaded disk image.
if $DO_NOTARIZE; then
  step "Notarize DMG"
  if ! $DRY_RUN; then
    OUT=$(xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" \
            --output-format json --wait --timeout 30m 2>&1) || true
    STATUS=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin).get('status','unknown'))" 2>/dev/null || echo unknown)
    SUBID=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin).get('id','???'))" 2>/dev/null || echo ???)
    info "Submission ID: $SUBID — status: $STATUS"
    if [ "$STATUS" != "Accepted" ]; then
      echo "$OUT" | sed 's/^/        /'
      xcrun notarytool log "$SUBID" --keychain-profile "$NOTARY_PROFILE" 2>&1 | sed 's/^/        /' || true
      fail "DMG notarization failed (status: $STATUS)"
    fi
  fi
  ok "DMG notarization Accepted"

  step "Staple DMG"
  run xcrun stapler staple "$DMG_PATH"
  if ! $DRY_RUN; then
    xcrun stapler validate "$DMG_PATH" >/dev/null 2>&1 && ok "Staple validated" || warn "stapler validate reported an issue"
  fi
fi

# ── 7. give the .dmg FILE the app icon (Finder document icon) ────────────────
# The .VolumeIcon.icns above only icons the *mounted* disk. To icon the .dmg
# file itself (what you see in Finder before mounting) we attach a custom icon
# via NSWorkspace setIcon:forFile: — it writes a resource fork + custom-icon
# flag. This MUST run last: a resource fork present at codesign time makes
# codesign reject the DMG ("resource fork … not allowed"). Purely cosmetic, so
# it lives after notarize/staple and never affects Gatekeeper.
step "Set DMG file icon"
ICNS_SRC="$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if ! $DRY_RUN && [ -f "$ICNS_SRC" ]; then
  osascript - "$ICNS_SRC" "$DMG_PATH" <<'OSA' >/dev/null 2>&1 && ok "Icon set on DMG file" || warn "could not set DMG file icon"
use framework "Foundation"
use framework "AppKit"
on run argv
  set ws to current application's NSWorkspace's sharedWorkspace()
  set img to current application's NSImage's alloc()'s initWithContentsOfFile:(item 1 of argv)
  ws's setIcon:img forFile:(item 2 of argv) options:0
end run
OSA
  touch "$DMG_PATH"   # nudge Finder to redraw the thumbnail
else
  info "(dry-run or icns missing — DMG file icon skipped)"
fi

# ── done ─────────────────────────────────────────────────────────────────────
echo
if $DO_NOTARIZE; then
  echo -e "${GREEN}${BOLD}✓ Notarized installer ready${RESET}"
else
  echo -e "${YELLOW}${BOLD}✓ Signed installer (NOT notarized — local use only)${RESET}"
fi
SIZE=$(/usr/bin/du -h "$DMG_PATH" 2>/dev/null | cut -f1 || echo "?")
echo -e "  ${DIM}DMG:${RESET}     $DMG_PATH ${DIM}(${SIZE})${RESET}"
echo -e "  ${DIM}Version:${RESET} v${VERSION} (${HASH})"
echo -e "  ${DIM}Verify:${RESET}  spctl -a -t open --context context:primary-signature \"$DMG_PATH\""
echo

$DO_OPEN && open -R "$DMG_PATH" 2>/dev/null || true
