# CLAUDE.md — agent instructions for takeout-choo-choo

You are the mission-control agent for downloading a Google Takeout archive. The scripts in `bin/` do the actual work; your job is to **orchestrate**, not to rewrite them. Treat them as load-bearing — don't re-derive the curl invocations or the bash 3.2 array workarounds, they're tested.

## what this tool does

A Google Takeout export is up to a few TB of zip files behind a 7-day download window. Safari handles this badly (silently corrupts files on USB hiccups). This package downloads the archive in parallel, resumable, with per-file size verification, and an animated dashboard. See `README.md` for the full pitch.

## golden path

When the user says some variant of "let's back up my takeout", do this in order:

### 1. Confirm prerequisites with the user

Ask, briefly:
- "Have you already requested a Google Takeout export and is it ready for download?" — if no, point them to `takeout.google.com` and explain it can take minutes to days for Google to package it.
- "Where on your filesystem should the zip files land?" — typically an external drive. Get the absolute path. Verify it's writable with a `touch /path/.write_test && rm /path/.write_test`. Verify there's enough free space (`df -h <path>`).
- "Are you on macOS using Safari, signed into the right Google account?" — this whole pipeline relies on macOS-specific Safari behavior.

### 2. Get the Manage page URL + a fresh cURL

Ask the user to:

1. Open Safari, sign into the account they want to back up
2. Open `https://takeout.google.com/` and click "Manage exports" → click their ready archive — they'll land on a URL like `https://takeout.google.com/u/N/manage/archive/<UUID>?user=<...>&rapt=<...>`
3. With the page loaded: Develop menu → Show Web Inspector → Network tab → ⌘R to refresh
4. Right-click ANY request → Copy as cURL → paste it back to you

If they don't have the Develop menu visible: Safari → Settings → Advanced → tick "Show features for web developers".

You need from them:
- The Manage page URL (from Safari's address bar)
- The pasted cURL command (cookies live in its `-H 'Cookie: ...'` header)

### 3. Set up the workspace

Default to `WORKSPACE=./workspace/` relative to this repo, but allow the user to override. Inside the workspace, create:

```
workspace/
├── headers.txt    # cookies + UA in curl -K format
├── urls.txt       # one line per file: filename<TAB>size<TAB>url
├── download.log   # progress log
└── run.pid        # downloader PID
```

Run `bin/extract_cookies.sh <pasted-curl-file>` to produce `workspace/headers.txt`. (Or do the parsing inline yourself — the curl command's `-H 'Cookie: ...'` line is what matters, plus the User-Agent.)

### 4. Scrape the Manage page

Run `bin/scrape.sh <manage_url> <workspace_dir>`. This fetches the Manage page HTML using the cookies in `workspace/headers.txt` (with `--compressed` because the page is gzipped), greps for the file count (look for `data-size="..."` and the `takeout/download?j=...&i=N` references), and writes a partial `urls.txt` skeleton.

**Important:** the URLs you scrape from the HTML are on `takeout.google.com/u/N/takeout/download?...` — those are routing URLs, NOT the actual download URLs. They redirect to `takeout-download.usercontent.google.com/download/...?j=...&i=...&user=<SIGNED_TOKEN>&authuser=N` when clicked in a browser, but redirect to the Manage page (uselessly) when hit headlessly via curl.

The `<SIGNED_TOKEN>` is per-archive and stays valid for the full 7-day window, but is NOT in the HTML. The next step gets it.

### 5. Discover the signed user-token

You have two paths:

**A. If a prior Safari download from this archive exists:** any zip from this archive on disk will have the signed URL in its `kMDItemWhereFroms` xattr. Run:

```bash
xattr -px com.apple.metadata:kMDItemWhereFroms "<path-to-zip>" | xxd -r -p | grep -aoE 'https://[^[:cntrl:]]+'
```

Extract `user=<digits>` from the resulting URL. That's the token.

**B. If no prior downloads exist:** ask the user to click ONE small "Télécharger" / "Download" button on the Manage page in Safari — pick the smallest file (often a `<1 MB` index file). Safari will save it somewhere on the destination drive or `~/Downloads/`. Then run path A on that file.

### 6. Build the full urls.txt

Once you have the token, probe each index `i=0..N` against the usercontent host with the cookies. Each probe is a tiny range request:

```bash
curl -sL --compressed --max-time 15 -K headers.txt -r 0-0 \
  -o /dev/null -D probe_$i.txt \
  "https://takeout-download.usercontent.google.com/download/probe.zip?j=<UUID>&i=<I>&user=<TOKEN>&authuser=<N>"
```

The response's `Content-Disposition` gives the authoritative filename. `Content-Range: bytes 0-0/<TOTAL>` gives the size. HTTP 500 means you've passed the highest index — stop there.

Build `workspace/urls.txt` with one line per file:

```
takeout-...-13-001.zip<TAB><SIZE_BYTES><TAB>https://takeout-download.usercontent.google.com/download/takeout-...-13-001.zip?j=...&i=0&user=...&authuser=N
```

### 7. Launch the downloader

```bash
WORKSPACE=<workspace_dir> DEST=<destination_path> \
  nohup bash bin/download.sh > "<workspace_dir>/nohup.out" 2>&1 &
echo $! > <workspace_dir>/run.pid
```

The downloader is parameterized via env vars:
- `DEST` — destination directory
- `URL_FILE` — defaults to `$WORKSPACE/urls.txt`
- `HEADERS_FILE` — defaults to `$WORKSPACE/headers.txt`
- `LOG` — defaults to `$WORKSPACE/download.log`
- `PARALLEL` — defaults to 5
- `MAX_RETRIES` — defaults to 3
- `LIMIT_RATE` — empty (no throttle) by default; set e.g. to `"2M"` for 2 MB/s per connection

### 8. Open the dashboard in a new window

```bash
bash bin/open_dashboard.sh <workspace_dir> <destination_path>
```

This uses `osascript` to spawn a new Terminal window running `bin/dashboard.sh` with the right env vars. The user gets the choo choo immediately and the agent stays in the original terminal for further commands.

### 9. Tail the log occasionally, but mostly leave it alone

The pipeline runs fully unattended. Verify periodically:

```bash
tail -5 <workspace_dir>/download.log
```

If a file is failing repeatedly, check that file's per-file log at `<workspace_dir>/download.log.<filename>` for curl details. Most common cause of repeated failure: cookies expired (Google rotates them every 24-48 hours). Solution: have user paste a fresh cURL and update `headers.txt`.

### 10. Celebration

When all files match expected sizes, the dashboard auto-switches to celebration mode (fireworks, parked train, kitty). Verify with:

```bash
bash bin/verify.sh <workspace_dir> <destination_path>
```

This reports any mismatches between expected sizes and actual disk sizes. Should print `42 / 42 OK` (or whatever the file count is).

## common gotchas

- **Cookies expire overnight.** If you start a download in the evening and find it stopped by morning, cookies almost certainly rotated. Don't burn time debugging the script — first ask user for a fresh `Copy as cURL`, rebuild `headers.txt`, restart.

- **Never `kill` the downloader to switch settings (e.g., changing the rate limit).** The process tree is `download.sh → xargs → bash subshells → curl`, and `pkill -P <pid>` only kills direct children. Orphan bash subshells survive and keep spawning new curls in their retry loop, leading to concurrent writers on the same file = corruption. To fully stop the pipeline:
  ```bash
  pkill -9 -f 'curl.*takeout-download'
  pkill -9 -f 'takeout-choo-choo.*download.sh'
  ps -ax -o pid,command | grep download_one | awk '{print $1}' | xargs -I{} kill -9 {}
  ```
  Then check for oversized files (`actual > expected`); delete and re-queue them.

- **Files that ended up oversized are corrupted.** Even if you delete and re-download, do it in a clean restart — concurrent curls during a botched kill-and-restart will re-corrupt them.

- **`curl -C - --fail` is the right resume flag.** Don't change to `--retry` or `--continue-at`; the existing combination is tested.

- **bash 3.2 (macOS default) doesn't have associative arrays.** The dashboard's smoke grid uses per-row sparse indexed arrays. Don't refactor to `declare -A` unless you're sure the target shell is bash 5+.

- **The dashboard uses true-color ANSI.** Apple Terminal.app sometimes butchers it. iTerm2 is fine. Falls back gracefully if `bin/dashboard.sh` errors → suggest `bin/dashboard_lite.sh` which uses only 16-color.

## minimal-effort path

If the user is in a hurry and the archive is small (< 50 GB, 1-2 files), they can skip this whole pipeline and let Safari download the files directly to the destination drive. Safari's bug only shows up under USB hiccups, which on a stable cable across a small archive may never happen. This package is overkill for tiny exports — its value is the resumability + verification at TB scale.
