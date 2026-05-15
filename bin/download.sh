#!/bin/bash
# takeout-choo-choo — parallel resumable downloader
# env vars (all overridable):
#   DEST         destination directory (required)
#   WORKSPACE    state dir (defaults to ./workspace)
#   URL_FILE     defaults to $WORKSPACE/urls.txt — format: filename<TAB>size<TAB>url
#   HEADERS_FILE defaults to $WORKSPACE/headers.txt — curl -K format
#   LOG          defaults to $WORKSPACE/download.log
#   PARALLEL     defaults to 5
#   MAX_RETRIES  defaults to 3
#   LIMIT_RATE   empty by default; e.g. "2M" for 2 MB/s per connection

set -u

WORKSPACE="${WORKSPACE:-./workspace}"
DEST="${DEST:?DEST is required (destination directory)}"
URL_FILE="${URL_FILE:-$WORKSPACE/urls.txt}"
HEADERS_FILE="${HEADERS_FILE:-$WORKSPACE/headers.txt}"
LOG="${LOG:-$WORKSPACE/download.log}"
PARALLEL="${PARALLEL:-5}"
MAX_RETRIES="${MAX_RETRIES:-3}"
LIMIT_RATE="${LIMIT_RATE:-}"
MOUNT_WAIT_MAX_SEC="${MOUNT_WAIT_MAX_SEC:-3600}"

mkdir -p "$WORKSPACE"

log() {
  local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
  printf '%s\n' "$msg" >> "$LOG"
  printf '%s\n' "$msg"
}

# detect parent mount point of DEST and wait for it if it disappears
check_mount() {
  local waited=0
  while [ ! -d "$DEST" ] || ! touch "$DEST/.write_test" 2>/dev/null; do
    [ $waited -eq 0 ] && log "DEST GONE — waiting for '$DEST'"
    sleep 5; waited=$((waited+5))
    if [ $waited -ge $MOUNT_WAIT_MAX_SEC ]; then
      log "DEST GONE >${waited}s — giving up"
      return 1
    fi
  done
  rm -f "$DEST/.write_test"
  [ $waited -gt 0 ] && log "DEST BACK after ${waited}s"
  return 0
}

download_one() {
  local fname="$1"
  local expected="$2"
  local url="$3"
  local out="$DEST/$fname"
  local plog="$LOG.$fname"

  if [ -f "$out" ]; then
    local actual
    actual=$(stat -f %z "$out" 2>/dev/null || echo 0)
    if [ "$actual" = "$expected" ]; then
      log "$fname: ALREADY COMPLETE ($actual)"
      return 0
    elif [ "$actual" -gt "$expected" ]; then
      log "$fname: existing too big ($actual > $expected), deleting"
      rm -f "$out"
    fi
  fi

  for attempt in $(seq 1 "$MAX_RETRIES"); do
    check_mount || { log "$fname: mount gone, abort"; return 1; }

    local cur
    cur=$(stat -f %z "$out" 2>/dev/null || echo 0)
    log "$fname: attempt $attempt — $cur / $expected"

    local LR_ARGS=()
    [ -n "$LIMIT_RATE" ] && LR_ARGS=(--limit-rate "$LIMIT_RATE")

    curl -L -C - --fail \
      --speed-time 180 --speed-limit 1024 \
      "${LR_ARGS[@]}" \
      -K "$HEADERS_FILE" \
      -o "$out" \
      "$url" >> "$plog" 2>&1
    local rc=$?

    check_mount || { log "$fname: mount gone after curl"; return 1; }

    actual=$(stat -f %z "$out" 2>/dev/null || echo 0)
    if [ "$actual" = "$expected" ]; then
      log "$fname: OK ($actual) [attempt $attempt, rc=$rc]"
      return 0
    else
      log "$fname: short ($actual / $expected, rc=$rc) — retry"
      sleep $((attempt*10))
    fi
  done

  log "$fname: FAILED after $MAX_RETRIES attempts"
  return 1
}

export -f log check_mount download_one
export DEST HEADERS_FILE LOG MAX_RETRIES LIMIT_RATE MOUNT_WAIT_MAX_SEC

[ -f "$URL_FILE" ]     || { echo "missing URL_FILE: $URL_FILE" >&2; exit 2; }
[ -f "$HEADERS_FILE" ] || { echo "missing HEADERS_FILE: $HEADERS_FILE" >&2; exit 2; }
mkdir -p "$DEST" 2>/dev/null || true

log "==== START parallel=$PARALLEL retries=$MAX_RETRIES limit=${LIMIT_RATE:-none} ===="
log "$(grep -cEv '^\s*(#|$)' "$URL_FILE") files queued"

grep -Ev '^\s*(#|$)' "$URL_FILE" \
  | tr '\n' '\0' \
  | xargs -0 -n1 -P "$PARALLEL" bash -c '
      line="$1"
      IFS=$'"'"'\t'"'"' read -r fname size url <<< "$line"
      if [ -z "$fname" ] || [ -z "$size" ] || [ -z "$url" ]; then
        log "bad line: $line"; exit 0
      fi
      download_one "$fname" "$size" "$url"
    ' _

log "==== DONE ===="
log "summary:"
grep -Ev '^\s*(#|$)' "$URL_FILE" | while IFS=$'\t' read -r fname size url; do
  on_disk=$(stat -f %z "$DEST/$fname" 2>/dev/null || echo MISSING)
  if [ "$on_disk" = "$size" ]; then
    log "  OK     $fname"
  else
    log "  BAD    $fname  on_disk=$on_disk expected=$size"
  fi
done
