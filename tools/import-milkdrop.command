#!/bin/bash
# Double-clickable macOS wrapper for MacAMP's MilkDrop preset importer.
# - With arguments: forwards them to import_milkdrop.py.
# - Without arguments: opens a native macOS folder picker and converts that folder.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY_SCRIPT="$SCRIPT_DIR/import_milkdrop.py"

if [ ! -f "$PY_SCRIPT" ]; then
  echo "Cannot find import_milkdrop.py next to this script ($SCRIPT_DIR)."
  exit 1
fi

if [ "$#" -gt 0 ]; then
  /usr/bin/env python3 "$PY_SCRIPT" "$@"
  STATUS=$?
else
  echo "Choose the folder containing your MilkDrop (.milk) presets..."
  PICKED="$(/usr/bin/osascript -e 'POSIX path of (choose folder with prompt "Select your MilkDrop presets folder (.milk files)")' 2>/dev/null || true)"
  if [ -z "$PICKED" ]; then
    echo "Cancelled — no folder selected."
    STATUS=1
  else
    /usr/bin/env python3 "$PY_SCRIPT" "$PICKED"
    STATUS=$?
  fi
fi

echo ""
echo "You can close this window, or press Return to close it now."
# Only block when double-clicked in Terminal (interactive tty).
if [ -t 0 ]; then
  read -r _ || true
fi
exit "$STATUS"
