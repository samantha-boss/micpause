#!/bin/bash
# Builds, validates and installs MicPause to /Applications. Safe to re-run for updates.
#
#   1. builds in a staging directory (nothing is touched if the build or validation fails)
#   2. backs up every existing MicPause.app to ~/Library/Application Support/MicPause/backups
#   3. quits the running app gracefully (SIGTERM -> the app releases a pause it owns)
#   4. replaces /Applications/MicPause.app and removes the duplicate in ~/Applications
#   5. launches it and verifies: one install, one process, no legacy LaunchAgent
#
# Usage: scripts/install.sh [--no-launch]
# Roll back with scripts/rollback.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="/Applications/MicPause.app"
DUPLICATE="$HOME/Applications/MicPause.app"
BACKUPS="$HOME/Library/Application Support/MicPause/backups"
LAUNCH=1
[[ "${1:-}" == "--no-launch" ]] && LAUNCH=0

# 1. Build and validate in staging.
STAGED="$("$ROOT/scripts/build.sh" | tail -n 1)"
[[ -d "$STAGED" ]] || { echo "Build failed; nothing was changed." >&2; exit 1; }

# 2. Back up whatever is installed, outside Applications.
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$BACKUPS/$STAMP"
if [[ -e "$DEST" || -e "$DUPLICATE" ]]; then
  mkdir -p "$BACKUP"
  [[ -e "$DEST" ]] && ditto "$DEST" "$BACKUP/Applications/MicPause.app"
  [[ -e "$DUPLICATE" ]] && ditto "$DUPLICATE" "$BACKUP/UserApplications/MicPause.app"
  echo "Backed up to: $BACKUP"
fi

# 3. Quit gracefully. Never SIGKILL: if it will not quit, stop and tell the user.
if pgrep -x MicPause >/dev/null; then
  echo "Quitting running MicPause…"
  pkill -TERM -x MicPause || true
  for _ in $(seq 1 60); do
    pgrep -x MicPause >/dev/null || break
    sleep 0.25
  done
  if pgrep -x MicPause >/dev/null; then
    echo "MicPause did not quit within 15 s. Quit it from its menu, then run this again." >&2
    exit 1
  fi
fi

# 4. Replace. The staged build already passed validation.
rm -rf "$DEST"
ditto "$STAGED" "$DEST"
codesign --verify --strict "$DEST"
if [[ -e "$DUPLICATE" ]]; then
  rm -rf "$DUPLICATE"
  echo "Removed duplicate install: $DUPLICATE (backed up)"
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
touch "$DEST"

# 5. Launch and verify.
if [[ $LAUNCH -eq 1 ]]; then
  open "$DEST"
  sleep 2
fi
echo "--- Verification"
echo "Installed: $DEST ($(plutil -extract CFBundleShortVersionString raw "$DEST/Contents/Info.plist"))"
copies=0; for p in /Applications "$HOME/Applications"; do [[ -e "$p/MicPause.app" ]] && copies=$((copies+1)); done
echo "Installed copies: $copies (expect 1)"
echo "Running processes: $(pgrep -x MicPause | wc -l | tr -d ' ') (expect $LAUNCH)"
legacy=0
[[ -e "$HOME/.local/micpause" ]] && legacy=1
[[ -e "$HOME/Library/LaunchAgents/local.micpause.plist" ]] && legacy=1
launchctl print "gui/$(id -u)/local.micpause" >/dev/null 2>&1 && legacy=1
echo "Legacy background service present: $([[ $legacy -eq 1 ]] && echo YES || echo no)"
echo "Rollback: scripts/rollback.sh   (backup: $BACKUP)"
