#!/bin/bash
# scrape.sh — fetch the Takeout Manage page and pull out the archive's structure
# usage: scrape.sh <manage_url> <workspace_dir>
# output: $workspace_dir/manage_page.html + prints archive UUID, authuser, and indices

set -u

MANAGE_URL="${1:?usage: scrape.sh <manage_url> <workspace_dir>}"
WORKSPACE="${2:?usage: scrape.sh <manage_url> <workspace_dir>}"
HEADERS_FILE="${HEADERS_FILE:-$WORKSPACE/headers.txt}"

[ -f "$HEADERS_FILE" ] || { echo "missing headers: $HEADERS_FILE" >&2; exit 2; }
mkdir -p "$WORKSPACE"

HTML="$WORKSPACE/manage_page.html"
echo "fetching: $MANAGE_URL" >&2
curl -sL --compressed --max-time 60 -K "$HEADERS_FILE" "$MANAGE_URL" > "$HTML"

SIZE=$(wc -c < "$HTML")
if [ "$SIZE" -lt 10000 ]; then
  echo "manage page is suspiciously small ($SIZE bytes) — likely a login redirect (cookies bad?)" >&2
  exit 3
fi

# extract archive UUID and authuser from the URL
ARCHIVE_UUID=$(echo "$MANAGE_URL" | grep -oE 'archive/[a-f0-9-]+' | sed 's|archive/||')
AUTHUSER=$(echo "$MANAGE_URL" | grep -oE '/u/[0-9]+' | head -1 | sed 's|/u/||')
[ -z "$AUTHUSER" ] && AUTHUSER=0

# discover all indices
INDICES=$(grep -oE "takeout/download\?j=${ARCHIVE_UUID}[^\"]*" "$HTML" \
  | grep -oE 'i=[0-9]+' | sort -u | sed 's/i=//' | sort -n)
INDEX_COUNT=$(echo "$INDICES" | wc -l | tr -d ' ')

cat <<EOF
ARCHIVE_UUID=$ARCHIVE_UUID
AUTHUSER=$AUTHUSER
INDEX_COUNT=$INDEX_COUNT
INDICES="$(echo $INDICES | tr '\n' ' ')"
HTML_PATH=$HTML
EOF

# write a partial urls.txt skeleton that the orchestrator can fill once the user-token is known
echo "# scrape.sh skeleton — needs user-token discovery to be runnable" > "$WORKSPACE/urls.txt.skeleton"
for i in $INDICES; do
  echo "i=$i" >> "$WORKSPACE/urls.txt.skeleton"
done
