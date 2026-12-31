#!/bin/bash
# Install or update notes-sync for the current user. Safe to run repeatedly.
# --no-load: do everything except start the launchd agent.
set -eu
umask 077
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SYNC_DIR="${NOTES_SYNC_DIR:-$HOME/NotesSync}"
# Outside the synced folder, so that no other device can change the program.
APP="$HOME/.local/share/notes-sync"

if [ "$(uname)" != Darwin ]; then echo "notes-sync needs macOS" >&2; exit 1; fi

mkdir -p "$SYNC_DIR/notes" "$SYNC_DIR/inbox/.done" "$SYNC_DIR/.state" "$APP/bin" "$APP/lib" "$APP/launchd"
if [ ! -e "$SYNC_DIR/.stignore" ]; then
  printf '%s\n' '// Local state of notes-sync' '/.state' '(?d).DS_Store' > "$SYNC_DIR/.stignore"
fi

# Copy, then rename, so that an agent that is running never sees half a file.
put() { cp "$SRC/$1" "$APP/$1.new"; chmod "$2" "$APP/$1.new"; mv -f "$APP/$1.new" "$APP/$1"; }
put lib/core.js 600
put lib/gateway.js 600
put lib/main.js 600
put launchd/com.kairose.notes-sync.plist.template 600
put bin/notes-sync 700

export NOTES_SYNC_DIR="$SYNC_DIR"
"$APP/bin/notes-sync" install "$@"
echo "Program: $APP/bin/notes-sync"
echo "Synced folder: $SYNC_DIR"
echo "iCloud Drive folder: set NOTES_SYNC_ICLOUD_DIR to change it, or to off to disable it (see README.md)"
echo "If macOS asks for permission to control Notes, choose Allow."
