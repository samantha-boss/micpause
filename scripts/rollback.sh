#!/bin/bash
# Restores the app saved by the most recent scripts/install.sh run (or a given backup dir).
# Usage: scripts/rollback.sh [backup-dir]
# The restored app goes to /Applications/MicPause.app only (never recreates the duplicate).
set -euo pipefail
BACKUPS="$HOME/Library/Application Support/MicPause/backups"
DEST="/Applications/MicPause.app"

BACKUP="${1:-$(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort | tail -n 1)}"
BACKUP="${BACKUP%/}"
[[ -d "$BACKUP" ]] || { echo "No backup found in $BACKUPS" >&2; exit 1; }
if   [[ -d "$BACKUP/Applications/MicPause.app" ]];     then SRC="$BACKUP/Applications/MicPause.app"
elif [[ -d "$BACKUP/UserApplications/MicPause.app" ]]; then SRC="$BACKUP/UserApplications/MicPause.app"
else echo "Backup $BACKUP contains no MicPause.app" >&2; exit 1; fi
# Backups of 1.0 carry a pasted Finder icon, which makes a strict signature check fail
# (that was already true of the installed 1.0). Warn, don't refuse.
codesign --verify "$SRC" 2>/dev/null || echo "Note: $SRC does not pass codesign --verify (expected for the original 1.0 with a pasted icon)."

if pgrep -x MicPause >/dev/null; then
  pkill -TERM -x MicPause || true
  for _ in $(seq 1 60); do pgrep -x MicPause >/dev/null || break; sleep 0.25; done
  pgrep -x MicPause >/dev/null && { echo "MicPause did not quit; quit it manually and retry." >&2; exit 1; }
fi

rm -rf "$DEST"
ditto "$SRC" "$DEST"
touch "$DEST"
open "$DEST"
echo "Restored $(plutil -extract CFBundleShortVersionString raw "$DEST/Contents/Info.plist") from $BACKUP"
