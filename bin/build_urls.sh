#!/bin/bash
# build_urls.sh — probe each index against the signed download host and write urls.txt
# usage: build_urls.sh <workspace_dir> <archive_uuid> <token> <authuser>

set -u

WORKSPACE="${1:?}"
UUID="${2:?}"
TOKEN="${3:?}"
AUTHUSER="${4:?}"
HEADERS_FILE="${HEADERS_FILE:-$WORKSPACE/headers.txt}"
URLS="$WORKSPACE/urls.txt"

mkdir -p "$WORKSPACE/probes"

# probe up to index 50 — server returns 500 past the last valid index
{
echo "# urls.txt — one line per file: filename<TAB>size_bytes<TAB>url"
for I in $(seq 0 50); do
  HDR="$WORKSPACE/probes/h$I.txt"
  URL="https://takeout-download.usercontent.google.com/download/probe.zip?j=${UUID}&i=${I}&user=${TOKEN}&authuser=${AUTHUSER}"
  curl -sL --compressed --max-time 15 -K "$HEADERS_FILE" -r 0-0 -o /dev/null -D "$HDR" "$URL" 2>&1
  HTTP=$(head -1 "$HDR" | awk '{print $2}')
  if [ "$HTTP" = "500" ] || [ "$HTTP" = "404" ]; then
    break
  fi
  FN=$(grep -i '^content-disposition' "$HDR" | sed -E 's/.*filename="([^"]+)".*/\1/' | tr -d '\r')
  SZ=$(grep -i '^content-range' "$HDR" | awk -F'/' '{print $2}' | tr -d '\r')
  [ -z "$FN" ] && continue
  [ -z "$SZ" ] && continue
  REAL_URL="https://takeout-download.usercontent.google.com/download/${FN}?j=${UUID}&i=${I}&user=${TOKEN}&authuser=${AUTHUSER}"
  printf "%s\t%s\t%s\n" "$FN" "$SZ" "$REAL_URL"
done
} > "$URLS"

COUNT=$(grep -cEv '^\s*(#|$)' "$URLS")
TOTAL=$(awk -F'\t' '!/^#/ {s+=$2} END {printf "%.2f", s/1024/1024/1024}' "$URLS")
echo "built $URLS with $COUNT files, total ${TOTAL} GiB"
