#!/usr/bin/env bash
#
# ============================================================================
#  NEW APP  —  the CoreNG performance-first core (SwiftPM, no Xcode project)
# ============================================================================
#
# build.sh — build, bundle, sign (and optionally notarize / install / launch)
#            CodeDraft.app from the CoreNG SwiftPM package (Editor/).
#
#   >>> This is the NEW core. The OLD CotEditor-derived app builds with a
#   >>> DIFFERENT script at the repo root:
#   >>>     ../build_app.sh                # legacy Xcode build
#
# Output of THIS script:  ./CoreNG/CodeDraft.app   (new core)
# Output of the old one:  ./CodeDraft.app          (legacy, repo root)
#
# The fast path for daily dev:
#   ./build.sh                 # release build → CodeDraft.app, signed, launched
#   ./build.sh --debug         # debug build (faster compile), launched
#   ./build.sh --run           # skip the .app bundle entirely: `swift run TextCore`
#
# Signing (auto by default — see "Certification" in DEPLOY.md):
#   ./build.sh                 # auto: Developer ID if present in keychain, else ad-hoc
#   ./build.sh --adhoc         # force ad-hoc signing (no account needed)
#   ./build.sh --sign "Developer ID Application: NAME (TEAMID)"   # explicit identity
#
# Distribution:
#   ./build.sh --release --notarize    # Developer-ID sign + notarize + staple
#   ./build.sh --install               # also copy into /Applications and launch there
#   ./build.sh --zip                   # also produce CodeDraft.zip next to the app
#
#   --no-launch    build only, don't open the app
#   -h | --help    show this header
#
# Output: ./CoreNG/CodeDraft.app   (drag to /Applications, or use --install)
#
set -euo pipefail
cd "$(dirname "$0")"                       # → CoreNG/
REPO_ROOT="$(cd .. && pwd)"
PKG_DIR="$PWD/Editor"

echo "============================================================"
echo " NEW app build (CoreNG performance-first core, SwiftPM)"
echo " Legacy app?  ->  ../build_app.sh"
echo "============================================================"

# ----- flags ------------------------------------------------------------------
CONFIG="release"
NO_LAUNCH=false
INSTALL=false
RUN_ONLY=false
NOTARIZE=false
MAKE_ZIP=false
FORCE_ADHOC=false
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"     # env override; "auto" if empty
NOTARY_PROFILE="${NOTARY_PROFILE:-codedraft-notary}"

for arg in "$@"; do
    case "$arg" in
        --release)   CONFIG="release" ;;
        --debug)     CONFIG="debug" ;;
        --run)       RUN_ONLY=true ;;
        --no-launch) NO_LAUNCH=true ;;
        --install)   INSTALL=true ;;
        --notarize)  NOTARIZE=true ;;
        --zip)       MAKE_ZIP=true ;;
        --adhoc)     FORCE_ADHOC=true ;;
        --sign=*)    SIGN_IDENTITY="${arg#--sign=}" ;;
        --sign)      shift; SIGN_IDENTITY="${1:-}" ;;
        -h|--help)   grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown argument: $arg (use --help)"; exit 1 ;;
    esac
done

APP_NAME="CodeDraft"
BUNDLE_ID="com.codedraft.CodeDraft"
EXEC_PRODUCT="TextCore"                     # SwiftPM executable product name
APP="$PWD/${APP_NAME}.app"
MIN_OS="14.0"
# Single source of truth: the VERSION file (bump it with ./bump-version.sh, which also
# updates CHANGELOG.md and tags the release — see "Versioning" in DEPLOY.md).
VERSION="$(cat "$PWD/VERSION" 2>/dev/null || echo 0.1.0)"
BUILD_NUM="$(git -C "$REPO_ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
COMMIT="$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"

c() { printf '\033[%sm%s\033[0m\n' "$1" "$2"; }     # color echo
step() { c "1;36" "==> $1"; }
ok()   { c "1;32" "    $1"; }
warn() { c "1;33" "    $1"; }

# Auto-increment the patch number (X.Y.Z[-suffix] -> X.Y.(Z+1)[-suffix]) on every successful
# compile, so the displayed app version ticks forward each build without any manual step.
# A deliberate release (new major/minor, or a specific patch + changelog entry) still goes
# through ./bump-version.sh, which sets VERSION to whatever it's given — this only ever adds 1.
bump_patch() {
    local v="$1" suffix="" numeric="$1" major minor patch
    if [[ "$v" == *-* ]]; then
        numeric="${v%%-*}"
        suffix="-${v#*-}"
    fi
    IFS='.' read -r major minor patch <<< "$numeric"
    echo "${major:-0}.${minor:-0}.$(( ${patch:-0} + 1 ))${suffix}"
}

# ----- fast path: just run, no bundle -----------------------------------------
if $RUN_ONLY; then
    step "swift run ${EXEC_PRODUCT} (${CONFIG})"
    exec swift run --package-path "$PKG_DIR" -c "$CONFIG" "$EXEC_PRODUCT"
fi

# ----- kill any running instance (avoids "app is in use" on overwrite) ---------
pkill -x "$APP_NAME" 2>/dev/null || true

# ----- 1. compile -------------------------------------------------------------
step "Building ${EXEC_PRODUCT} (${CONFIG})  v${VERSION} (${BUILD_NUM}, ${COMMIT})"
BUILD_LOG="$(mktemp)"
if ! swift build --package-path "$PKG_DIR" -c "$CONFIG" --product "$EXEC_PRODUCT" 2>&1 | tee "$BUILD_LOG"; then
    c "1;31" "BUILD FAILED"; exit 1
fi
# Authoritative error check — a wrapper's exit code can lie; grep the real output.
if grep -q ': error:' "$BUILD_LOG"; then
    c "1;31" "BUILD FAILED — ': error:' found in output"; exit 1
fi
BIN="$(swift build --package-path "$PKG_DIR" -c "$CONFIG" --show-bin-path)/${EXEC_PRODUCT}"
[ -x "$BIN" ] || { c "1;31" "binary not found at $BIN"; exit 1; }
ok "binary: $BIN"

# Compile succeeded — tick the patch version forward and persist it to VERSION so the next
# build starts from it too. Uses the freshly-bumped value for everything below (Info.plist,
# archived build filename).
NEW_VERSION="$(bump_patch "$VERSION")"
echo "$NEW_VERSION" > "$PWD/VERSION"
ok "version: ${VERSION} -> ${NEW_VERSION} (patch auto-incremented)"
VERSION="$NEW_VERSION"

# ----- 2. assemble the .app bundle --------------------------------------------
step "Assembling ${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/${APP_NAME}"

# SwiftPM resource bundles (e.g. Editor_AppShell.bundle, holding the bundled JetBrains Mono
# font) are emitted next to the binary. Their generated Bundle.module accessor expects them at
# Bundle.main.bundleURL (the .app's top level) — but codesign refuses any content that isn't
# under Contents/ ("unsealed contents present in the bundle root"), so we can't place the whole
# .bundle there. Instead copy just the font payload into the standard Contents/Resources
# location; AppDelegate looks it up via Bundle.main first (packaged app), falling back to
# Bundle.module (fast `make run` dev loop, which has no Contents/ structure at all).
BIN_DIR="$(dirname "$BIN")"
if [ -d "$BIN_DIR/Editor_AppShell.bundle/Fonts" ]; then
    mkdir -p "$APP/Contents/Resources/Fonts"
    cp "$BIN_DIR"/Editor_AppShell.bundle/Fonts/* "$APP/Contents/Resources/Fonts/"
    ok "bundled fonts (Contents/Resources/Fonts)"
fi

# Info.plist from template (substitute version/build/min-os).
sed -e "s/@VERSION@/${VERSION}/g" \
    -e "s/@BUILD@/${BUILD_NUM}/g" \
    -e "s/@MIN_OS@/${MIN_OS}/g" \
    "$PWD/Resources/Info.plist.in" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# ----- 3. app icon (best-effort: app-icon.png → CodeDraft.icns) ---------------
# Prefer CoreNG's own icon (Midnight); fall back to the repo-root brand icon.
ICON_SRC="$PWD/Resources/app-icon.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$REPO_ROOT/app-icon.png"
if [ -f "$ICON_SRC" ] && command -v iconutil >/dev/null 2>&1; then
    step "Generating app icon"
    ICONSET="$(mktemp -d)/${APP_NAME}.iconset"; mkdir -p "$ICONSET"
    for s in 16 32 64 128 256 512 1024; do
        sips -z $s $s "$ICON_SRC" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null 2>&1 || true
    done
    # @2x retina variants expected by iconutil
    for s in 16 32 128 256 512; do
        d=$((s*2))
        cp "$ICONSET/icon_${d}x${d}.png" "$ICONSET/icon_${s}x${s}@2x.png" 2>/dev/null || true
    done
    if iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/${APP_NAME}.icns" 2>/dev/null; then
        ok "icon: ${APP_NAME}.icns"
    else
        warn "iconutil failed — shipping without a custom icon"
    fi
    # Also ship the raw PNG so the in-app toolbar logo can load the real brand mark.
    cp "$ICON_SRC" "$APP/Contents/Resources/app-icon.png" && ok "bundled app-icon.png"
else
    warn "no app-icon.png or iconutil — shipping without a custom icon"
fi

# ----- 4. choose a signing identity -------------------------------------------
ENTITLEMENTS="$PWD/Resources/${APP_NAME}.entitlements"
HARDENED=()
if $FORCE_ADHOC; then
    SIGN_IDENTITY="-"
elif [ -z "$SIGN_IDENTITY" ]; then
    # auto: prefer a Developer ID Application identity, else ad-hoc.
    DETECTED="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')"
    if [ -n "$DETECTED" ]; then SIGN_IDENTITY="$DETECTED"; else SIGN_IDENTITY="-"; fi
fi
if [ "$SIGN_IDENTITY" = "-" ]; then
    ok "signing: ad-hoc (local only — not distributable)"
    $NOTARIZE && { c "1;31" "--notarize needs a Developer ID identity, but signing is ad-hoc"; exit 1; }
else
    ok "signing: ${SIGN_IDENTITY}"
    HARDENED=(--options runtime --timestamp)     # required for notarization
fi

# ----- 5. sign (inside-out: binary, then bundle) ------------------------------
step "Code signing"
codesign --force --sign "$SIGN_IDENTITY" "${HARDENED[@]}" \
    --entitlements "$ENTITLEMENTS" "$APP/Contents/MacOS/${APP_NAME}"
codesign --force --sign "$SIGN_IDENTITY" "${HARDENED[@]}" \
    --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=1 "$APP" && ok "signature verified"

# ----- 6. notarize (optional) -------------------------------------------------
if $NOTARIZE; then
    step "Notarizing (profile: ${NOTARY_PROFILE})"
    ZIP="$PWD/${APP_NAME}-notarize.zip"
    ditto -c -k --keepParent "$APP" "$ZIP"
    if xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait; then
        xcrun stapler staple "$APP" && ok "notarized + stapled"
    else
        c "1;31" "notarization failed — set up creds once with:"
        echo "  xcrun notarytool store-credentials \"$NOTARY_PROFILE\" \\"
        echo "    --apple-id <APPLE_ID> --team-id BXH6425K7L --password <APP_SPECIFIC_PASSWORD>"
        rm -f "$ZIP"; exit 1
    fi
    rm -f "$ZIP"
fi

# ----- 7. zip (optional) ------------------------------------------------------
if $MAKE_ZIP; then
    step "Zipping"
    ditto -c -k --keepParent "$APP" "$PWD/${APP_NAME}.zip"
    ok "$PWD/${APP_NAME}.zip"
fi

# ----- 7b. archive a versioned copy to ~/Builds/CodeDraft-builds --------------
# Every build is kept as a timestamped, commit-tagged .app so old versions stay runnable.
ARCHIVE_DIR="$HOME/Builds/CodeDraft-builds"
mkdir -p "$ARCHIVE_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVED="$ARCHIVE_DIR/${APP_NAME}-${VERSION}-${COMMIT}-${STAMP}.app"
step "Archiving build → ${ARCHIVED}"
rm -rf "$ARCHIVED"
cp -R "$APP" "$ARCHIVED"
ok "kept: $ARCHIVED"

# ----- 8. install (optional) --------------------------------------------------
TARGET="$APP"
if $INSTALL; then
    step "Installing to /Applications"
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP" "/Applications/${APP_NAME}.app"
    TARGET="/Applications/${APP_NAME}.app"
    ok "installed: $TARGET"
fi

c "1;32" "==> Done: ${TARGET}"

# ----- 9. launch --------------------------------------------------------------
if ! $NO_LAUNCH; then
    step "Launching"
    open "$TARGET"
fi
