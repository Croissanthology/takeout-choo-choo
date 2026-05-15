#!/bin/bash
# takeout-choo-choo — animated train dashboard with celebration mode
# env vars:
#   WORKSPACE    state dir (for urls.txt, download.log, run.pid)
#   DEST         where zips live (for stat-ing files)
#   URL_FILE     defaults to $WORKSPACE/urls.txt
#   PID_FILE     defaults to $WORKSPACE/run.pid
#   FPS          frames per second (default 10)
#   TOOT_EVERY_GB toot frequency in GB (default 1)
#   SPEED_WINDOW rolling window in seconds for speed/eta (default 90)
#   FORCE_CELEBRATE  if set, skip download check and jump to celebration

WORKSPACE="${WORKSPACE:-./workspace}"
DEST="${DEST:?DEST required}"
URL_FILE="${URL_FILE:-$WORKSPACE/urls.txt}"
PID_FILE="${PID_FILE:-$WORKSPACE/run.pid}"
FPS="${FPS:-10}"
TOOT_EVERY_GB="${TOOT_EVERY_GB:-1}"
SPEED_WINDOW="${SPEED_WINDOW:-90}"

# === palette ===
PINK="255;130;195"; ROSE="255;170;210"; HOT="255;100;175"
LAV="200;180;240"; LAV_DEEP="160;140;220"; LAV_DIM="95;75;135"
CREAM="255;240;250"; SHADOW="120;100;160"
WOOD="170;120;160"; STEAM="240;220;250"; COAL="80;60;110"

fg() { printf '\x1b[38;2;%sm' "$1"; }
rst() { printf '\x1b[0m'; }
bold() { printf '\x1b[1m'; }

bar() {
  local pct=$1 width=${2:-40}
  [ "$pct" -gt 100 ] && pct=100; [ "$pct" -lt 0 ] && pct=0
  local filled=$(( width * pct / 100 ))
  local i r g b t
  for ((i=0; i<width; i++)); do
    if [ $i -lt $filled ]; then
      if [ $width -le 1 ]; then t=100; else t=$(( 100 * i / (width-1) )); fi
      r=$(( 255 - (255-200) * t / 100 ))
      g=$(( 130 + (180-130) * t / 100 ))
      b=$(( 195 + (240-195) * t / 100 ))
      printf '\x1b[38;2;%d;%d;%dm▰' $r $g $b
    else
      fg "$LAV_DIM"; printf '▱'
    fi
  done
  rst
}

human() {
  awk -v b="$1" 'BEGIN {
    if (b<1024*1024) printf "%dKB", b/1024
    else if (b<1024*1024*1024) printf "%.0fMB", b/1024/1024
    else if (b<1024*1024*1024*1024) printf "%.2fGB", b/1024/1024/1024
    else printf "%.2fTB", b/1024/1024/1024/1024
  }'
}

hms() {
  local s=$1
  if [ "$s" -lt 60 ]; then printf "%ds" "$s"
  elif [ "$s" -lt 3600 ]; then printf "%dm" $((s/60))
  else printf "%dh%dm" $((s/3600)) $(((s%3600)/60))
  fi
}

# === train ascii ===
TRAIN_W=17
CHIMNEY_REL=12
TRAIN=(
"          _____  "
"         |     | "
"      ___|_____|_"
"     [    _o_   ]"
"     [   |   |  ]"
"     [___|___|__]"
"      (O)   (O)  "
)
TRAIN_H=${#TRAIN[@]}

# === celebration assets ===
HAPPY_TRAIN=(
"          _____  "
"         |     | "
"      ___|_____|_"
"     [    _o_   ]"
"     [   |^_^|  ]"
"     [___|___|__]"
"      (O)   (O)  "
)
KITTY=(
"  /\\_/\\   "
" ( ◕‿◕ )"
"  > ♥ <  "
)
FW_PALETTE=("$PINK" "$ROSE" "$HOT" "$LAV" "$LAV_DEEP" "$CREAM" "240;200;120" "180;240;220")
fw_col=(); fw_age=(); fw_peak=(); fw_color_idx=(); fw_shape=()
celebrate_active="false"

# === state ===
declare -a smoke_col=()
declare -a smoke_age=()
train_x=-$TRAIN_W
frame=0
last_gb_toot=0
toot_until=-100
speed_mbs="—"
eta_str="—"
sample_times=()
sample_bytes=()
total_actual=0
total_expected=1
complete=0
queued=42
in_flight=()

read_files() {
  total_actual=0
  total_expected=0
  complete=0
  queued=0
  in_flight=()
  while IFS=$'\t' read -r fname size url; do
    [[ "$fname" =~ ^[[:space:]]*(#|$) ]] && continue
    [ -z "$fname" ] && continue
    queued=$((queued+1))
    total_expected=$((total_expected+size))
    if [ -f "$DEST/$fname" ]; then
      local actual
      actual=$(stat -f %z "$DEST/$fname" 2>/dev/null || echo 0)
      total_actual=$((total_actual+actual))
      if [ "$actual" -ge "$size" ]; then
        complete=$((complete+1))
      else
        local pct=$(( 100 * actual / size ))
        in_flight+=("$pct"$'\t'"$actual"$'\t'"$size"$'\t'"$fname")
      fi
    fi
  done < "$URL_FILE"

  local current_gb=$(( total_actual / 1024 / 1024 / 1024 ))
  local boundary=$(( current_gb / TOOT_EVERY_GB ))
  if [ $boundary -gt $last_gb_toot ]; then
    toot_until=$(( frame + FPS + FPS/2 ))
    last_gb_toot=$boundary
  fi

  local now=$(date +%s)
  sample_times+=("$now")
  sample_bytes+=("$total_actual")
  while [ ${#sample_times[@]} -gt 1 ] && [ $((now - sample_times[0])) -gt $SPEED_WINDOW ]; do
    sample_times=("${sample_times[@]:1}")
    sample_bytes=("${sample_bytes[@]:1}")
  done
  if [ ${#sample_times[@]} -ge 2 ]; then
    local first_t=${sample_times[0]}
    local first_b=${sample_bytes[0]}
    local dt=$((now - first_t))
    local db=$((total_actual - first_b))
    if [ $dt -ge 5 ] && [ $db -gt 0 ]; then
      speed_mbs=$(awk -v db=$db -v dt=$dt 'BEGIN{printf "%.1f", db/dt/1024/1024}')
      local bps=$((db / dt))
      if [ $bps -gt 0 ]; then
        local remaining=$((total_expected - total_actual))
        eta_str=$(hms $((remaining / bps)))
      fi
    fi
  fi
}

# === celebration mode ===
celebration_mode() {
  local cols=$1
  local FW_ROWS=10

  if [ $((frame % 4)) -eq 0 ]; then
    local c=$(( 4 + RANDOM % (cols - 8) ))
    local peak=$(( 5 + RANDOM % 5 ))
    local cidx=$(( RANDOM % ${#FW_PALETTE[@]} ))
    local shape=$(( RANDOM % 2 ))
    fw_col+=("$c"); fw_age+=(0); fw_peak+=("$peak")
    fw_color_idx+=("$cidx"); fw_shape+=("$shape")
  fi

  local nc=() na=() np=() nci=() ns=()
  local i
  for i in "${!fw_age[@]}"; do
    local a=$(( fw_age[i] + 1 ))
    local peak=${fw_peak[i]}
    if [ $a -lt $((peak + 7)) ]; then
      nc+=("${fw_col[i]}"); na+=("$a"); np+=("$peak")
      nci+=("${fw_color_idx[i]}"); ns+=("${fw_shape[i]}")
    fi
  done
  fw_col=("${nc[@]}"); fw_age=("${na[@]}"); fw_peak=("${np[@]}")
  fw_color_idx=("${nci[@]}"); fw_shape=("${ns[@]}")

  unset grid_glyph grid_color
  grid_glyph=(); grid_color=()

  local dxs=(0 1 1 1 0 -1 -1 -1)
  local dys=(-1 -1 0 1 1 1 0 -1)

  for i in "${!fw_age[@]}"; do
    local a=${fw_age[i]} cc=${fw_col[i]} peak=${fw_peak[i]}
    local cidx=${fw_color_idx[i]} shape=${fw_shape[i]}
    local color=${FW_PALETTE[$cidx]}

    if [ $a -lt $peak ]; then
      local r=$((FW_ROWS - 1 - a))
      [ $r -lt 0 ] && continue
      [ $cc -ge $cols ] && continue
      [ $cc -lt 0 ] && continue
      local idx=$((r * cols + cc))
      grid_glyph[$idx]="|"
      grid_color[$idx]="$color"
      if [ $a -ge 1 ]; then
        local r2=$((r + 1))
        if [ $r2 -lt $FW_ROWS ]; then
          local idx2=$((r2 * cols + cc))
          [ -z "${grid_glyph[$idx2]:-}" ] && { grid_glyph[$idx2]="·"; grid_color[$idx2]="$LAV_DIM"; }
        fi
      fi
    elif [ $a -eq $peak ]; then
      local r=$((FW_ROWS - 1 - peak))
      [ $r -lt 0 ] && r=0
      [ $cc -ge $cols ] && continue
      [ $cc -lt 0 ] && continue
      local idx=$((r * cols + cc))
      grid_glyph[$idx]="✸"
      grid_color[$idx]="$color"
    else
      local radius=$((a - peak))
      local cy=$((FW_ROWS - 1 - peak))
      [ $cy -lt 0 ] && cy=0
      local glyph="✦"
      [ $radius -eq 1 ] && glyph="✦"
      [ $radius -eq 2 ] && glyph="✧"
      [ $radius -eq 3 ] && glyph="∗"
      [ $radius -eq 4 ] && glyph="·"
      [ $radius -ge 5 ] && continue
      local k
      for k in 0 1 2 3 4 5 6 7; do
        local px=$(( cc + ${dxs[k]} * radius ))
        local py=$(( cy + ${dys[k]} * radius ))
        [ $px -lt 0 ] && continue
        [ $px -ge $cols ] && continue
        [ $py -lt 0 ] && continue
        [ $py -ge $FW_ROWS ] && continue
        local idx=$((py * cols + px))
        if [ $shape -eq 1 ] && [ ${dys[k]} -lt 0 ]; then continue; fi
        grid_glyph[$idx]="$glyph"
        grid_color[$idx]="$color"
      done
    fi
  done

  printf '\x1b[H'
  echo
  fg "$HOT"; bold
  printf "   ✿ "; fg "$LAV"; printf "⋆ "; fg "$CREAM"; printf "ALL BACKED UP "; fg "$LAV"; printf "⋆ "; fg "$HOT"; printf "✿"
  rst
  fg "$SHADOW"; printf "          %s   " "$(date '+%H:%M:%S')"
  fg "$HOT"; printf "♥ %d/%d ♥" "$complete" "$queued"
  rst; printf '\x1b[K\n'
  echo

  local r c idx
  for ((r=0; r<FW_ROWS; r++)); do
    for ((c=0; c<cols; c++)); do
      idx=$((r * cols + c))
      if [ -n "${grid_glyph[$idx]:-}" ]; then
        fg "${grid_color[$idx]}"; printf "%s" "${grid_glyph[$idx]}"
      else
        printf " "
      fi
    done
    rst; printf '\x1b[K\n'
  done

  local train_x=$(( cols / 3 - 8 ))
  [ $train_x -lt 2 ] && train_x=2
  local gap=6
  local kitty_x=$(( train_x + TRAIN_W + gap ))
  local kitty_w=11
  if [ $((kitty_x + kitty_w)) -ge $cols ]; then
    train_x=$(( cols - TRAIN_W - kitty_w - gap - 2 ))
    [ $train_x -lt 2 ] && train_x=2
    kitty_x=$(( train_x + TRAIN_W + gap ))
  fi

  local rr
  for ((rr=0; rr<TRAIN_H; rr++)); do
    printf "%*s" $train_x ""
    case $rr in
      0|1) fg "$ROSE" ;;
      2)   fg "$PINK" ;;
      3|4|5) fg "$LAV" ;;
      6)   fg "$LAV_DIM" ;;
    esac
    printf "%s" "${HAPPY_TRAIN[rr]}"
    rst

    local krow=$((rr - 2))
    if [ $krow -ge 0 ] && [ $krow -lt 3 ]; then
      local pad=$(( kitty_x - train_x - TRAIN_W ))
      [ $pad -lt 1 ] && pad=1
      printf "%*s" $pad ""
      fg "$HOT"
      printf "%s" "${KITTY[krow]}"
      rst
    fi
    printf '\x1b[K\n'
  done

  fg "$WOOD"
  for ((c=0; c<cols; c++)); do printf "═"; done
  rst; printf '\x1b[K\n'
  echo

  local CELEB_MSGS=(
    "✿ mwaaaa all your data is home ✿"
    "♥ safely tucked in ♥"
    "✦ takeout complete · sleep tight ✦"
    "❀ every byte made it home ❀"
    "⋆ done done done done done ⋆"
    "♡ the train has reached the station ♡"
    "✿ your library is whole again ✿"
    "⋆˚｡⋆ thank you for the patience ⋆˚｡⋆"
  )
  local mi=$(( frame / 12 % ${#CELEB_MSGS[@]} ))
  local m="${CELEB_MSGS[$mi]}"
  local mlen=${#m}
  local mp=$(( (cols - mlen) / 2 ))
  [ $mp -lt 0 ] && mp=0
  fg "$HOT"; bold
  printf "%*s%s" $mp "" "$m"
  rst; printf '\x1b[K\n'
  echo
  fg "$SHADOW"
  printf "   ⌃C to exit  ·  files at %s" "$DEST"
  rst; printf '\x1b[K\n'
  printf '\x1b[J'
}

# === init ===
trap 'printf "\x1b[?25h\x1b[?1049l\x1b[0m"; stty echo 2>/dev/null; exit 0' INT TERM EXIT
printf '\x1b[?1049h\x1b[?25l\x1b[2J\x1b[H'
stty -echo 2>/dev/null || true

read_files
last_gb_toot=$(( total_actual / 1024 / 1024 / 1024 / TOOT_EVERY_GB ))

SLEEP=$(awk -v fps=$FPS 'BEGIN{printf "%.3f", 1/fps}')

while true; do
  cols=$(tput cols 2>/dev/null || echo 100)
  rows=$(tput lines 2>/dev/null || echo 40)
  [ $cols -lt 60 ] && cols=60

  if [ "$celebrate_active" = "true" ] || [ -n "${FORCE_CELEBRATE:-}" ]; then
    celebration_mode "$cols"
    frame=$((frame + 1))
    sleep $SLEEP
    continue
  fi

  if [ $((frame % FPS)) -eq 0 ]; then
    read_files
    if [ "$complete" -ge "$queued" ] && [ ${#in_flight[@]} -eq 0 ] && [ "$queued" -gt 0 ]; then
      celebrate_active="true"
      frame=$((frame + 1))
      sleep $SLEEP
      continue
    fi
  fi

  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    dl_state="$(fg $LAV)✦ running$(rst)"
  else
    dl_state="$(fg $SHADOW)· stopped$(rst)"
  fi

  overall_pct=0
  [ $total_expected -gt 0 ] && overall_pct=$(( 100 * total_actual / total_expected ))

  train_x=$(( train_x + 1 ))
  if [ $train_x -gt $cols ]; then
    train_x=-$TRAIN_W
    smoke_col=(); smoke_age=()
  fi

  chimney_x=$((train_x + CHIMNEY_REL))
  if [ $chimney_x -ge 0 ] && [ $chimney_x -lt $cols ] && [ $train_x -gt $((-TRAIN_W + 2)) ]; then
    smoke_col+=($chimney_x)
    smoke_age+=(0)
  fi

  new_col=(); new_age=()
  for i in "${!smoke_age[@]}"; do
    a=$(( smoke_age[i] + 1 ))
    if [ $a -lt 22 ]; then
      new_col+=("${smoke_col[i]}")
      new_age+=($a)
    fi
  done
  smoke_col=("${new_col[@]}")
  smoke_age=("${new_age[@]}")

  unset r0 r1 r2
  r0=(); r1=(); r2=()
  for i in "${!smoke_age[@]}"; do
    a=${smoke_age[i]}; c=${smoke_col[i]}
    [ $c -ge $cols ] && continue
    [ $c -lt 0 ] && continue
    if   [ $a -lt 5 ];  then r=2
    elif [ $a -lt 11 ]; then r=1
    else                     r=0
    fi
    drift=$(( a / 4 ))
    c=$(( c - drift ))
    [ $c -lt 0 ] && continue
    if   [ $a -lt 2 ];  then g="●"; cc="$HOT"
    elif [ $a -lt 4 ];  then g="◍"; cc="$ROSE"
    elif [ $a -lt 7 ];  then g="◌"; cc="$ROSE"
    elif [ $a -lt 11 ]; then g="○"; cc="$LAV"
    elif [ $a -lt 16 ]; then g="∘"; cc="$LAV_DEEP"
    else                     g="·"; cc="$LAV_DIM"
    fi
    case $r in
      0) r0[$c]="$cc"$'\t'"$g" ;;
      1) r1[$c]="$cc"$'\t'"$g" ;;
      2) r2[$c]="$cc"$'\t'"$g" ;;
    esac
  done

  printf '\x1b[H'

  echo
  fg $HOT; bold; printf "   ✿ "; fg $LAV; printf "⋆ "; fg $CREAM; printf "takeout download "; fg $LAV; printf "⋆ "; fg $HOT; printf "✿"; rst
  fg $SHADOW; printf "          %s  ·  %s" "$(date '+%H:%M:%S')" "$dl_state"
  printf '\x1b[K\n'
  echo

  printf "   "; bar "$overall_pct" 50
  fg $PINK; bold; printf "  %3d%%" "$overall_pct"; rst
  printf '\x1b[K\n'
  fg $ROSE; printf "   %s" "$(human $total_actual)"
  fg $SHADOW; printf " of "; fg $ROSE; printf "%s" "$(human $total_expected)"
  fg $SHADOW; printf "   ·   "; fg $LAV; printf "%s MB/s" "$speed_mbs"
  fg $SHADOW; printf "   ·   eta "; fg $LAV; printf "%s" "$eta_str"
  fg $SHADOW; printf "   ·   "; fg $HOT; printf "%d" "$complete"; fg $CREAM; printf "/%d done" "$queued"
  rst; printf '\x1b[K\n'
  echo

  fg $LAV; printf "   currently downloading "; fg $LAV_DIM
  for _ in $(seq 1 30); do printf "─"; done
  rst; printf '\x1b[K\n'

  nfly=0
  if [ ${#in_flight[@]} -gt 0 ]; then
    sorted=$(printf '%s\n' "${in_flight[@]}" | sort -t$'\t' -k1 -nr | head -5)
    while IFS=$'\t' read -r pct actual size fname; do
      [ -z "$fname" ] && continue
      short=$(echo "$fname" | sed -E 's/takeout-[0-9TZ]+-?//; s/\.zip$//')
      printf "     "
      bar "$pct" 20
      fg $ROSE; printf "  %3d%%  " "$pct"
      fg $LAV; printf "%s" "$(human $actual)"
      fg $SHADOW; printf " / "
      fg $LAV_DEEP; printf "%s" "$(human $size)"
      fg $SHADOW; printf "   "
      fg $CREAM; printf "%s" "$short"
      rst; printf '\x1b[K\n'
      nfly=$((nfly+1))
    done <<< "$sorted"
  fi
  while [ $nfly -lt 5 ]; do
    printf '\x1b[K\n'
    nfly=$((nfly+1))
  done
  echo

  if [ $frame -le $toot_until ]; then
    pos=$((train_x + CHIMNEY_REL - 7))
    [ $pos -lt 4 ] && pos=4
    [ $pos -gt $((cols - 18)) ] && pos=$((cols - 18))
    fg $HOT; bold
    printf "%*s" $pos ""
    printf "🚂  TOOT TOOT  🚂"
    rst; printf '\x1b[K\n'
  else
    printf '\x1b[K\n'
  fi
  echo

  for r in 0 1 2; do
    line=""
    for ((c=0; c<cols; c++)); do
      case $r in
        0) v="${r0[$c]:-}" ;;
        1) v="${r1[$c]:-}" ;;
        2) v="${r2[$c]:-}" ;;
      esac
      if [ -n "$v" ]; then
        IFS=$'\t' read -r color glyph <<< "$v"
        line+=$'\x1b[38;2;'"$color"'m'"$glyph"
      else
        line+=" "
      fi
    done
    printf "%s" "$line"
    rst; printf '\x1b[K\n'
  done

  fg $LAV
  for ((r=0; r<TRAIN_H; r++)); do
    row="${TRAIN[$r]}"
    case $r in
      0|1) row_color="$ROSE" ;;
      2)   row_color="$PINK" ;;
      3|4|5) row_color="$LAV" ;;
      6)   row_color="$LAV_DIM" ;;
      *)   row_color="$LAV" ;;
    esac
    if [ $train_x -lt 0 ]; then
      offset=$(( -train_x ))
      [ $offset -lt $TRAIN_W ] && visible="${row:$offset}" || visible=""
      fg "$row_color"; printf "%s" "$visible"
    elif [ $train_x -ge $cols ]; then
      visible=""
    elif [ $train_x -gt $((cols - TRAIN_W)) ]; then
      width=$(( cols - train_x ))
      printf "%*s" $train_x ""
      fg "$row_color"; printf "%s" "${row:0:$width}"
    else
      printf "%*s" $train_x ""
      fg "$row_color"; printf "%s" "$row"
    fi
    rst; printf '\x1b[K\n'
  done

  fg $WOOD
  for ((c=0; c<cols; c++)); do printf "═"; done
  rst; printf '\x1b[K\n'
  echo

  fg $SHADOW
  printf "   ⌃C exits dashboard  ·  downloads keep running  ·  toot every %dGB  ·  %d fps" "$TOOT_EVERY_GB" "$FPS"
  rst; printf '\x1b[K\n'
  printf '\x1b[J'

  frame=$((frame + 1))
  sleep $SLEEP
done
