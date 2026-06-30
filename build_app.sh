#!/usr/bin/env bash
#
# ============================================================================
#  LEGACY APP  —  the original CotEditor-derived core (Xcode project)
# ============================================================================
#
# Builds the CURRENT shipping CodeDraft.app from the Xcode project
# (CodeDraft.xcodeproj), ad-hoc signs it, and launches it.
#
#   >>> This is the OLD core (TextKit / NSDocument, forked from CotEditor).
#   >>> The NEW performance-first core (CoreNG) builds with a DIFFERENT script:
#   >>>     cd CoreNG && make app          # or: ./CoreNG/build.sh
#
# Output of THIS script:  ./CodeDraft.app          (legacy build, repo root)
# Output of the new one:  ./CoreNG/CodeDraft.app   (new core)
#
# Usage:
#   ./build_app.sh                  # Release build, auto-launch
#   ./build_app.sh --debug          # Debug build, auto-launch
#   ./build_app.sh --no-launch      # Release build, do NOT auto-launch
#   ./build_app.sh --install        # build, copy into /Applications, launch from there
#   ./build_app.sh --debug --no-launch
#
set -euo pipefail

cd "$(dirname "$0")"

echo "============================================================"
echo " LEGACY app build (old CotEditor-derived core, Xcode)"
echo " New core?  ->  cd CoreNG && make app"
echo "============================================================"

# ----- flags ------------------------------------------------------------------
CONFIG="Release"
NO_LAUNCH=false
INSTALL=false

for arg in "$@"; do
    case "$arg" in
        --debug)     CONFIG="Debug" ;;
        --no-launch) NO_LAUNCH=true ;;
        --install)   INSTALL=true ;;
        -h|--help)
            grep '^#' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Unknown argument: $arg (use --help)"; exit 1 ;;
    esac
done

# ----- config -----------------------------------------------------------------
# NOTE: "CotEditor" is the Xcode TARGET/SCHEME name — an intentional cosmetic
# leftover from the upstream fork, NOT dead code. The product it builds is fully
# CodeDraft (PRODUCT_NAME=CodeDraft, bundle id com.codedraft.CodeDraft, module
# CodeDraft). Renaming the scheme = ~60 project.pbxproj refs + scheme/test-target
# churn for zero functional gain, so it deliberately stays. (See CLAUDE.md.)
SCHEME="CotEditor"
PROJECT="CodeDraft.xcodeproj"
APP_NAME="CodeDraft"
APP_BUNDLE="${APP_NAME}.app"
ENTITLEMENTS="CodeDraft/CodeDraft-AdHoc.entitlements"
BUILD_DIR="$(pwd)/build"
COMMIT_HASH=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")

# Kill any running instance before building
echo "==> ensuring no old ${APP_NAME} is running..."
pkill -9 "${APP_NAME}" 2>/dev/null || true

# Kill any stale build processes that would otherwise lock the build database.
# Overlapping xcodebuild runs collide on build.db and force full clean rebuilds —
# this guard keeps incremental builds fast by ensuring only one build at a time.
if pgrep -x xcodebuild >/dev/null 2>&1; then
    echo "==> killing stale xcodebuild/XCBBuildService to avoid build.db lock"
    pkill -9 -x xcodebuild 2>/dev/null || true
    pkill -9 -f XCBBuildService 2>/dev/null || true
    sleep 1
fi

# ----- 0. app icon ------------------------------------------------------------
# The app icon is now a fixed transparent "glow halo" PNG set in
# Assets.xcassets/AppIcon.appiconset (rendered as-is by macOS — no superellipse
# mask, no random gradient). The old Icon Composer flow (Logo.svg regen +
# icon_random_gradient.py per-build re-roll) is intentionally disabled; the
# legacy AppIcon.icon is archived under icon-backup/.

# ----- 1. build via xcodebuild ------------------------------------------------
echo "==> xcodebuild -scheme ${SCHEME} -configuration ${CONFIG} (commit: ${COMMIT_HASH})"

xcodebuild \
    -project "${PROJECT}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIG}" \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "${BUILD_DIR}" \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    build \
    2> >(grep -v -E "DVTCoreSimulator|CoreSimulator|iOSSimulator|SimServiceContext|DVTErrorPresenter|Domain:|Failure Reason:|Recovery Suggestion:|^--$" >&2) \
    | grep -E "^(Build|error:|warning:|CompileSwift|Ld |note:)" || true

PRODUCTS_DIR="${BUILD_DIR}/Build/Products/${CONFIG}"
BUILT_APP="${PRODUCTS_DIR}/${APP_BUNDLE}"

if [[ ! -d "${BUILT_APP}" ]]; then
    echo "ERROR: expected app bundle at ${BUILT_APP}"
    echo "Did the build fail? Re-run without grep to see full output."
    exit 1
fi

# ----- 2. copy bundle to project root -----------------------------------------
echo "==> copying ${APP_BUNDLE} to project root"
rm -rf "${APP_BUNDLE}"
cp -R "${BUILT_APP}" "${APP_BUNDLE}"

# ----- 2b. sync website hero icon (app-icon.png) from the freshly built icon --
# Keeps the homepage's icon in step with the build's gradient (brand-gradient.css
# is written by icon_random_gradient.py above; this exports the matching raster).
BUILT_ICNS="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
if [[ -f "${BUILT_ICNS}" ]]; then
    TMP_ICONSET="$(mktemp -d)/icon.iconset"
    if iconutil -c iconset "${BUILT_ICNS}" -o "${TMP_ICONSET}" 2>/dev/null; then
        BIGGEST="$(ls -S "${TMP_ICONSET}"/*.png 2>/dev/null | head -1)"
        [[ -n "${BIGGEST}" ]] && cp "${BIGGEST}" "app-icon.png" && echo "==> synced app-icon.png from built icon"
    fi
fi

# ----- 3. ad-hoc sign with entitlements ---------------------------------------
echo "==> ad-hoc codesign"
if [[ -f "${ENTITLEMENTS}" ]]; then
    codesign --force --deep --sign - \
        --entitlements "${ENTITLEMENTS}" \
        "${APP_BUNDLE}" >/dev/null 2>&1 || {
        echo "WARNING: codesign with entitlements failed; retrying without."
        codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
    }
else
    codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
fi

# ----- 4. hide .app extension in Finder ---------------------------------------
echo "==> hiding .app extension in Finder"
osascript -e "tell application \"Finder\" to set extension hidden of (POSIX file \"${PWD}/${APP_BUNDLE}\" as alias) to true" \
    >/dev/null 2>&1 || true

# ----- 5. keep this version of the app in Documents/CodeDraft-builds/ ---------
# Retain every build as a runnable .app copy (uncompressed cp -R, ~1-2s — no
# DMG/zip compression). Each version is timestamped + tagged with its commit.
BUILDS_DIR="${HOME}/Builds/CodeDraft-builds"
mkdir -p "${BUILDS_DIR}"
BUILD_STAMP="$(date +%Y%m%d-%H%M%S)"
VERSIONED_APP="${BUILDS_DIR}/${APP_NAME}-${COMMIT_HASH}-${BUILD_STAMP}.app"
echo "==> keeping this version: ${VERSIONED_APP##*/}"
cp -R "${APP_BUNDLE}" "${VERSIONED_APP}"

# ----- 6. install into /Applications (if --install) ---------------------------
LAUNCH_PATH="${APP_BUNDLE}"
if [[ "${INSTALL}" == "true" ]]; then
    DEST="/Applications/${APP_BUNDLE}"
    echo "==> installing to ${DEST}"
    rm -rf "${DEST}" 2>/dev/null || true
    if ditto "${APP_BUNDLE}" "${DEST}" 2>/dev/null; then
        # strip quarantine so it opens without a Gatekeeper prompt
        xattr -dr com.apple.quarantine "${DEST}" 2>/dev/null || true
        LAUNCH_PATH="${DEST}"
        echo "    installed to /Applications"
    else
        echo "    ERROR: cannot write to /Applications — run manually:"
        echo "           sudo ditto \"${PWD}/${APP_BUNDLE}\" \"${DEST}\""
    fi
fi

# ----- 7. launch (unless --no-launch) -----------------------------------------
if [[ "${NO_LAUNCH}" != "true" ]]; then
    echo "==> launching ${LAUNCH_PATH}"
    sleep 0.3
    open "${LAUNCH_PATH}"
fi

# ----- 7b. (opt-in) regenerate desktop wallpaper from the icon's colors --------
# OFF by default. Set CODEDRAFT_WALLPAPER=1 to regenerate wallpapers/ from the
# icon's current (build-randomized) gradient and set it as the desktop, so a
# screenshot shares the icon's color. Normal builds are unaffected.
#   override resolution with CODEDRAFT_WALLPAPER_RES=5120x2880
if [[ "${CODEDRAFT_WALLPAPER:-0}" == "1" ]]; then
    if command -v python3 >/dev/null 2>&1; then
        echo "==> regenerating wallpaper from icon colors"
        if python3 "${PWD}/tools/wallpaper_sibling.py" "${CODEDRAFT_WALLPAPER_RES:-2560x1440}"; then
            WP="${PWD}/wallpapers/sibling_random.png"
            osascript -e "tell application \"System Events\" to set picture of every desktop to \"${WP}\"" 2>/dev/null \
                && echo "    desktop set to ${WP}"
        fi
    else
        echo "    (CODEDRAFT_WALLPAPER set but python3 not found — skipped)"
    fi
fi

# ----- 8. report --------------------------------------------------------------
SIZE=$(du -sh "${APP_BUNDLE}" | awk '{print $1}')
echo
echo "==> built ${APP_BUNDLE} (${CONFIG}, ${SIZE}, commit: ${COMMIT_HASH})"
echo
echo "Install:    ./build_app.sh --install    (or: ditto ${APP_BUNDLE} /Applications/)"
echo "Clean:      rm -rf build/ ${APP_BUNDLE}"
echo
