#!/bin/bash
# verify.sh — confirm every file in urls.txt exists at DEST at the exact expected size
# usage: verify.sh <workspace_dir> <dest_dir>

set -u

WORKSPACE="${1:?usage: verify.sh <workspace_dir> <dest_dir>}"
DEST="${2:?usage: verify.sh <workspace_dir> <dest_dir>}"
URLS="$WORKSPACE/urls.txt"

[ -f "$URLS" ] || { echo "missing urls.txt: $URLS" >&2; exit 2; }

ok=0; bad=0; tot_e=0; tot_a=0
while IFS=$'\t' read -r fname size url; do
  [[ "$fname" =~ ^[[:space:]]*(#|$) ]] && continue
  [ -z "$fname" ] && continue
  tot_e=$((tot_e + size))
  if [ -f "$DEST/$fname" ]; then
    a=$(stat -f %z "$DEST/$fname" 2>/dev/null || echo 0)
    tot_a=$((tot_a + a))
    if [ "$a" = "$size" ]; then
      ok=$((ok + 1))
    else
      bad=$((bad + 1))
      echo "  BAD  $fname  actual=$a expected=$size  diff=$((a - size))"
    fi
  else
    bad=$((bad + 1))
    echo "  MISSING  $fname  expected=$size"
  fi
done < "$URLS"

total=$((ok + bad))
awk -v o=$ok -v t=$total -v a=$tot_a -v e=$tot_e 'BEGIN{
  printf "%d / %d OK\n", o, t
  printf "%.2f GB of %.2f GB (%.2f%%)\n", a/1024/1024/1024, e/1024/1024/1024, 100*a/e
}'

[ $bad -eq 0 ] && exit 0 || exit 1
