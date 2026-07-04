#!/bin/bash
# Deep-clean dangling dev-tool processes left over from build/test/debug sessions.
#
# Default is DRY RUN: lists what it would kill, kills nothing. Pass --force to
# actually terminate. This is intentionally broader than just this repo's build
# tools — it also catches stray `log stream`/`log show` debug sessions and idle
# shells left behind by editor/agent tooling, wherever they came from.
#
# Usage:
#   Scripts/deep-clean-processes.sh              # dry run, prints candidates
#   Scripts/deep-clean-processes.sh --force       # actually kill them
#   Scripts/deep-clean-processes.sh --force -y    # kill without the confirmation prompt
#
# What it targets (by process name/command pattern):
#   - xcodebuild, xctest, swift-build/swiftc/swift-frontend, swift-package
#   - `make install`/`make app`/build_app.sh invocations
#   - `git clone --mirror` under DerivedData/SourcePackages (SwiftPM dependency
#     resolution left running after its parent build died)
#   - `log stream` / `log show` (diagnostic sessions people forget to Ctrl-C)
#
# What it deliberately leaves alone (never matched, no flag can include them):
#   - sourcekit-lsp, SourceKitService, com.apple.* system services
#   - Finder, Dock, WindowServer, loginwindow, or any app not matching the
#     dev-tool patterns above
#   - any currently-running .app bundle (CodeDraft.app, Xcode.app itself, etc.)
#     — this script only ever targets the underlying CLI build/test/debug
#     tools, never an app you're actively using
#
# Safety notes:
#   - Sends SIGTERM first, waits briefly, then SIGKILL only for stragglers.
#   - A process's own age is shown so you can eyeball "started 30s ago,
#     probably still legitimate work" vs. "been running for 2 days".
#   - This does NOT touch git worktrees, branches, or any files — process
#     cleanup only.

set -euo pipefail

FORCE=0
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help)
      grep '^#' "$0" | sed 's/^#//'
      exit 0
      ;;
  esac
done

PATTERNS=(
  "xcodebuild"
  "xctest"
  "swift-build"
  "swiftc"
  "swift-frontend"
  "swift-package"
  "make install"
  "make app"
  "build_app.sh"
  "git clone .*--mirror.*SourcePackages"
  "log stream"
  "log show"
)

# Build one big alternation for a single ps|grep pass.
joined=$(IFS='|'; echo "${PATTERNS[*]}")

echo "==> Scanning for dangling build/test/debug processes…"
echo

matches=$(ps -eo pid,etime,pcpu,command | tail -n +2 | /usr/bin/grep -E "$joined" | /usr/bin/grep -v /usr/bin/grep || true)

if [[ -z "$matches" ]]; then
  echo "Nothing found — no dangling build/compile/debug processes."
  exit 0
fi

echo "Candidates (PID  ELAPSED  %CPU  COMMAND):"
echo "$matches" | while IFS= read -r line; do
  printf '  %s\n' "$line" | cut -c1-160
done
echo

count=$(echo "$matches" | wc -l | tr -d ' ')

if [[ "$FORCE" -ne 1 ]]; then
  echo "Dry run only — $count process(es) matched, none killed."
  echo "Re-run with --force to terminate them."
  exit 0
fi

if [[ "$ASSUME_YES" -ne 1 ]]; then
  read -r -p "About to terminate $count process(es) above. Continue? [y/N] " reply
  case "$reply" in
    [yY]*) ;;
    *) echo "Aborted — nothing killed."; exit 1 ;;
  esac
fi

pids=$(echo "$matches" | awk '{print $1}')

echo "==> Sending SIGTERM…"
for pid in $pids; do
  kill "$pid" 2>/dev/null || true
done

sleep 2

echo "==> Checking for stragglers, SIGKILL if still alive…"
for pid in $pids; do
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null || true
    echo "  force-killed $pid"
  fi
done

echo
echo "Done."
