#!/bin/bash
# start.sh — interactive entry point for users without Claude Code
# Asks for the bits it needs and orchestrates the rest.

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

cat <<'EOF'
✿ takeout-choo-choo ✿

This will walk you through downloading your Google Takeout archive
in parallel, with a choo-choo train dashboard.

You'll need:
  1. A ready Google Takeout export (check takeout.google.com)
  2. Safari on macOS, signed into the right Google account
  3. A destination folder/drive with enough free space

EOF

read -r -p "Continue? [Y/n] " yn
[ "${yn:-y}" = "n" ] && exit 0

# 1. destination
read -r -p "Destination directory for the zip files (absolute path): " DEST
[ -z "$DEST" ] && { echo "no destination given, aborting"; exit 1; }
mkdir -p "$DEST" || { echo "could not create $DEST"; exit 1; }
touch "$DEST/.write_test" 2>/dev/null && rm "$DEST/.write_test" || {
  echo "destination is not writable"; exit 1; }
echo "  ✓ destination writable: $DEST"
df -h "$DEST" | tail -1
echo

# 2. workspace
WORKSPACE="${WORKSPACE:-$REPO_DIR/workspace}"
mkdir -p "$WORKSPACE"
echo "  workspace: $WORKSPACE"
echo

# 3. manage page URL
echo "Open https://takeout.google.com/ in Safari (signed into the right account)."
echo "Click 'Manage exports' → click your ready archive."
echo "Copy the URL of that page from the address bar."
echo
read -r -p "Paste the Manage page URL: " MANAGE_URL
[ -z "$MANAGE_URL" ] && { echo "no URL given"; exit 1; }

# 4. cookies via Copy as cURL
echo
echo "Now with that Manage page loaded in Safari:"
echo "  Develop menu → Show Web Inspector → Network tab → ⌘R to refresh"
echo "  Right-click any request → Copy as cURL"
echo
echo "Paste the cURL command below, then a blank line + Ctrl-D:"
CURL_FILE="$WORKSPACE/curl_input.txt"
cat > "$CURL_FILE"
[ -s "$CURL_FILE" ] || { echo "empty cURL input"; exit 1; }

bash "$SCRIPT_DIR/extract_cookies.sh" "$CURL_FILE" > "$WORKSPACE/headers.txt"
echo "  ✓ wrote $WORKSPACE/headers.txt"

# 5. scrape the manage page
echo
echo "Scraping the Manage page..."
HEADERS_FILE="$WORKSPACE/headers.txt" bash "$SCRIPT_DIR/scrape.sh" "$MANAGE_URL" "$WORKSPACE" > "$WORKSPACE/scrape.out"
cat "$WORKSPACE/scrape.out"
. "$WORKSPACE/scrape.out"

# 6. token discovery
echo
echo "Now we need Google's per-archive signed token. The fastest way:"
echo "  → click ONE of the 'Télécharger' / 'Download' buttons in Safari on the Manage page"
echo "  → pick the SMALLEST part (usually <1 MB) so it downloads in a flash"
echo "  → it'll save somewhere (~/Downloads/ or the destination drive)"
echo
read -r -p "Press Enter once you've clicked it... "

# search for the downloaded file
TS=$(echo "$ARCHIVE_UUID" | head -c 8)
FOUND=$(find ~/Downloads "$DEST" -name 'takeout-*.zip' -mmin -3 2>/dev/null | head -1)
if [ -z "$FOUND" ]; then
  echo "no recent takeout-*.zip found in ~/Downloads or $DEST. Try again:"
  read -r -p "Enter the full path to the Safari-downloaded file: " FOUND
  [ ! -f "$FOUND" ] && { echo "not a file: $FOUND"; exit 1; }
fi
echo "  found: $FOUND"

TOKEN=$(bash "$SCRIPT_DIR/discover_token.sh" "$FOUND") || {
  echo "token discovery failed — Safari may not have written xattr metadata"; exit 1; }
echo "  ✓ token: $TOKEN"

# move the file into DEST if it's not already there
if [ "$(dirname "$FOUND")" != "$DEST" ]; then
  mv "$FOUND" "$DEST/"
  echo "  moved $(basename "$FOUND") → $DEST/"
fi

# 7. build urls.txt
bash "$SCRIPT_DIR/build_urls.sh" "$WORKSPACE" "$ARCHIVE_UUID" "$TOKEN" "$AUTHUSER"

# 8. launch downloader + dashboard
echo
read -r -p "Ready to start downloading? [Y/n] " yn
[ "${yn:-y}" = "n" ] && exit 0

cd "$WORKSPACE"
WORKSPACE="$WORKSPACE" DEST="$DEST" \
  nohup bash "$SCRIPT_DIR/download.sh" > "$WORKSPACE/nohup.out" 2>&1 &
echo $! > "$WORKSPACE/run.pid"
echo "  downloader started, pid $(cat "$WORKSPACE/run.pid")"

sleep 3
bash "$SCRIPT_DIR/open_dashboard.sh" "$WORKSPACE" "$DEST"

echo
echo "✿ choo choo ✿"
echo "  workspace: $WORKSPACE"
echo "  log:       $WORKSPACE/download.log"
echo "  stop:      pkill -9 -f 'download.sh' && pkill -9 -f 'curl.*takeout-download'"
echo
echo "Dashboard is open in a new Terminal window. ⌃C exits it (downloads keep running)."
