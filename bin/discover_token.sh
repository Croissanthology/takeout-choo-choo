#!/bin/bash
# discover_token.sh — read the signed user-token from a Safari-downloaded takeout zip
# usage: discover_token.sh <path_to_zip>
# prints just the token (e.g. "1054738147896"), or exits non-zero with an error

set -u

F="${1:?usage: discover_token.sh <path_to_zip>}"
[ -f "$F" ] || { echo "not a file: $F" >&2; exit 2; }

URL=$(xattr -px com.apple.metadata:kMDItemWhereFroms "$F" 2>/dev/null \
  | xxd -r -p 2>/dev/null \
  | grep -aoE 'https://[^[:cntrl:]]+' | head -1)

if [ -z "$URL" ]; then
  echo "no kMDItemWhereFroms xattr on $F — was it downloaded by Safari?" >&2
  exit 3
fi

TOKEN=$(echo "$URL" | grep -oE 'user=[0-9]+' | head -1 | sed 's/user=//')

if [ -z "$TOKEN" ]; then
  echo "no user= token in URL: $URL" >&2
  exit 4
fi

echo "$TOKEN"
