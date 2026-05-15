#!/bin/bash
# open_dashboard.sh — launch the dashboard in a new Terminal window
# usage: open_dashboard.sh <workspace_dir> <dest_dir>

set -u

WORKSPACE="${1:?usage: open_dashboard.sh <workspace_dir> <dest_dir>}"
DEST="${2:?usage: open_dashboard.sh <workspace_dir> <dest_dir>}"

# resolve absolute paths
WORKSPACE_ABS=$(cd "$WORKSPACE" 2>/dev/null && pwd)
[ -z "$WORKSPACE_ABS" ] && WORKSPACE_ABS="$WORKSPACE"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DASHBOARD="$SCRIPT_DIR/dashboard.sh"

if [ ! -f "$DASHBOARD" ]; then
  echo "dashboard.sh not found at $DASHBOARD" >&2
  exit 2
fi

CMD="WORKSPACE='$WORKSPACE_ABS' DEST='$DEST' bash '$DASHBOARD'"

# AppleScript that opens a new Terminal window and runs CMD
osascript <<EOF
tell application "Terminal"
  activate
  do script "$CMD"
end tell
EOF

echo "dashboard launched in new Terminal window"
