#!/usr/bin/env bash
#
# bump-version.sh — the ONE command that moves the CoreNG app version forward.
#
# CodeDraft (CoreNG)'s version lives in exactly one place: ./VERSION. Everything else derives
# from it at build time (Info.plist's CFBundleShortVersionString → the About panel, archived
# build filenames in build.sh). This script updates VERSION, prepends the entry to
# CHANGELOG.md, commits both, and tags the release — so a single invocation is reflected
# everywhere the version is displayed.
#
# Usage:
#   ./bump-version.sh 2.4.0-alpha "short summary of what changed"
#
set -euo pipefail
cd "$(dirname "$0")"

NEW_VERSION="${1:?usage: ./bump-version.sh <version, e.g. 2.4.0-alpha> "<summary>"}"
SUMMARY="${2:?usage: ./bump-version.sh <version> <summary>}"

OLD_VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
if [ "$NEW_VERSION" = "$OLD_VERSION" ]; then
    echo "VERSION is already $NEW_VERSION — nothing to bump." >&2
    exit 1
fi

echo "$NEW_VERSION" > VERSION

# Insert the new entry right before the first "## " entry, preserving the file's header block.
FIRST_ENTRY_LINE="$(grep -n '^## ' CHANGELOG.md | head -1 | cut -d: -f1)"
FIRST_ENTRY_LINE="${FIRST_ENTRY_LINE:-1}"
{
    head -n "$((FIRST_ENTRY_LINE - 1))" CHANGELOG.md
    echo "## $NEW_VERSION — $SUMMARY"
    echo ""
    tail -n "+${FIRST_ENTRY_LINE}" CHANGELOG.md
} > CHANGELOG.md.tmp
mv CHANGELOG.md.tmp CHANGELOG.md

git add VERSION CHANGELOG.md
git commit -m "chore(coreng): bump version to $NEW_VERSION

$SUMMARY"
git tag -a "v$NEW_VERSION" -m "v$NEW_VERSION — $SUMMARY"

echo "Bumped $OLD_VERSION -> $NEW_VERSION, tagged v$NEW_VERSION (local, not pushed)."
echo "Next build (make app / make install) embeds $NEW_VERSION automatically."
