#!/bin/bash
# extract_cookies.sh — parse a "Copy as cURL" command into a curl -K config file
# usage: extract_cookies.sh <curl_file_or_stdin> > headers.txt

set -u

INPUT="${1:--}"

if [ "$INPUT" = "-" ]; then
  CURL_TEXT=$(cat)
else
  CURL_TEXT=$(cat "$INPUT")
fi

# extract Cookie header
COOKIE=$(printf '%s\n' "$CURL_TEXT" | grep -oE "'Cookie: [^']+'" | head -1 | sed "s/^'Cookie: //; s/'$//")
if [ -z "$COOKIE" ]; then
  echo "no Cookie header found in input" >&2
  exit 1
fi

# extract User-Agent (fall back to a generic Safari UA)
UA=$(printf '%s\n' "$CURL_TEXT" | grep -oE "'User-Agent: [^']+'" | head -1 | sed "s/^'User-Agent: //; s/'$//")
[ -z "$UA" ] && UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.4 Safari/605.1.15'

# extract original URL for Referer
URL=$(printf '%s\n' "$CURL_TEXT" | grep -oE "curl '[^']+'" | head -1 | sed "s/^curl '//; s/'$//")
REFERER="$URL"

cat <<EOF
header = "Cookie: $COOKIE"
header = "User-Agent: $UA"
header = "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
header = "Accept-Language: en-US,en;q=0.9"
header = "Accept-Encoding: gzip, deflate, br, zstd"
header = "Referer: $REFERER"
header = "Sec-Fetch-Dest: document"
header = "Sec-Fetch-Mode: navigate"
header = "Sec-Fetch-Site: same-origin"
EOF
