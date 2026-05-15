# takeout-choo-choo

A reliable, resumable, and cute way to download your Google Takeout export onto your own disk before it expires.

You request an export from `takeout.google.com`. Google packages your photos / drive / mail / everything into a pile of 50-GB-ish zip files, gives you 7 days to download them, and washes its hands of the matter. Safari can do this. Safari can also save partial files as "complete" when your USB cable wiggles for a second, silently corrupting the result. Multiply by 40 files and 1.83 TB and a 7-day window and you have a Situation.

This repo is what came out of solving that Situation. It contains:

- a **parallel resumable downloader** that pulls 5 files at once, retries on failure, verifies each file's size against Google's expected byte count, pauses when your external drive disappears and resumes when it comes back, and works unattended overnight
- a **terminal dashboard** with an animated steam locomotive that chuffs across your screen, smoke billowing from its chimney into fine lavender mist, that toots "🚂 TOOT TOOT 🚂" every time another GB lands on disk, and that **auto-transitions to a celebration screen** (parked happy train, grinning kitty, looping fireworks, rotating "mwaaaa all your data is home" messages) the moment all your files arrive
- a `CLAUDE.md` so that you can drop the whole thing into Claude Code and have a friendly agent walk you through every step

It's a **macOS** thing (the dashboard uses truecolor ANSI + Safari's xattr metadata trick). bash 3.2 compatible, no dependencies beyond what ships with macOS + `curl`.

---

## quick start (with Claude Code)

**git-comfortable path:**
```bash
git clone https://github.com/Croissanthology/takeout-choo-choo
cd takeout-choo-choo
claude
```

**zip-comfortable path:**
1. on the GitHub page, click the green **Code** button → **Download ZIP**
2. double-click the downloaded zip — macOS unpacks it to a `takeout-choo-choo-main/` folder
3. open Terminal, drag that folder onto the terminal window (it auto-pastes the path)
4. prefix with `cd ` and hit Enter
5. run `claude`

Then tell Claude: **"let's back up my google takeout"** — it'll read `CLAUDE.md` and walk you through:

1. requesting an export at `takeout.google.com` (if you haven't yet)
2. once your archive is ready: opening the Manage page in Safari and pasting two things — the page URL and a single `Copy as cURL` from the network panel
3. handing the heavy lifting to the scripts in `bin/`

The dashboard auto-launches in a new Terminal window once downloads start. Watch the train. Walk away. Come back to fireworks.

## quick start (without Claude Code)

```bash
./bin/start.sh
```

Same flow but you're driving the prompts manually. Steps below in [how it works](#how-it-works).

---

## what you need

- a Mac with **Safari** (we read cookies from a Safari `Copy as cURL`)
- a destination drive with enough free space (`du -h` your export size first)
- a stable wired or Wi-Fi connection. Google rate-limits per account at around **23 MB/s aggregate** — 5 parallel downloads is the sweet spot
- ~30 minutes of attention up front, then it runs unattended for hours

## how it works

1. **You request an export at `takeout.google.com`.** Choose what to include, format ZIP, chunk size 50 GB, delivery via download link. Wait for the email (minutes to days depending on size).

2. **You open the Manage page** for your archive in Safari while logged in. The URL looks like `https://takeout.google.com/u/0/manage/archive/<UUID>?user=<...>&rapt=<...>`.

3. **You paste two things to the orchestrator:**
   - that URL (so we know which archive)
   - a `Copy as cURL` of any request from Safari's Network tab (so we get fresh session cookies)

4. **`bin/scrape.sh` fetches the Manage page HTML** with those cookies and pulls out the download URI for every part of your archive.

5. **`bin/discover_token.sh` figures out the signed user-token.** Google's UI mints a per-download token on click — the static page doesn't contain it. The trick: have you click ONE small Download button in Safari (a few hundred KB), then read the `kMDItemWhereFroms` xattr off the resulting file to extract the token that Safari used. Once we have it, we can construct URLs for all the remaining parts.

6. **`bin/download.sh` starts.** Five `curl -L -C - --fail` workers in parallel, each writing directly to the destination drive, each verified against the expected byte count after completion. Retries up to 3× on network failure. If the drive disappears mid-download (cable wiggle), every worker pauses for up to an hour, resumes cleanly when the drive comes back.

7. **`bin/dashboard.sh` opens in a new Terminal window** via `osascript`. Watch the train chug across, toot at each GB milestone, smoke trailing into mist. Live progress bars for the 5 in-flight files. Rolling-window speed average. ETA that doesn't lie.

8. **Celebration mode triggers automatically** when all files match expected sizes on disk. Fireworks (real ones, built from `|` rockets, `✦` bursts, `·` mist). Happy parked train. Grinning kitty `(◕‿◕)`. Eight rotating end-of-run messages.

## structure

```
takeout-choo-choo/
├── README.md
├── CLAUDE.md              # workflow for Claude Code
├── LICENSE
├── .gitignore             # excludes workspace/
└── bin/
    ├── start.sh           # interactive entry (non-Claude path)
    ├── scrape.sh          # fetch Manage page → urls.txt skeleton
    ├── discover_token.sh  # read xattr from a Safari download
    ├── extract_cookies.sh # parse a Copy-as-cURL → headers.txt
    ├── download.sh        # the parallel resumable downloader
    ├── dashboard.sh       # the choo choo train + celebration
    └── open_dashboard.sh  # opens dashboard in a new Terminal window
```

## state and logs

Everything per-run lands in `$WORKSPACE/` (defaults to `./workspace/`). Each account/archive gets its own subdirectory there with `headers.txt`, `urls.txt`, `download.log`, `run.pid`. Safe to delete after completion.

## knobs

- `DEST=/Volumes/MyDrive/path` — where the zips land
- `WORKSPACE=./my-workspace` — where state lives
- `PARALLEL=5` — concurrent downloads (5 is the practical max given Google's per-account rate cap)
- `LIMIT_RATE=2M` — per-connection cap (e.g. `2M` → 10 MB/s aggregate at PARALLEL=5; useful when sharing the link)
- `MAX_RETRIES=3` — how many times to retry a failing file
- `FPS=10` — dashboard refresh rate (drop to 5 if your terminal can't keep up)
- `TOOT_EVERY_GB=1` — frequency of the toot banner

## limitations

- macOS only (uses `xattr`, Safari's metadata format, `osascript` for new windows)
- one account at a time (run again with a different workspace for the next account)
- requires you to be the human in front of Safari for the cookie / token-discovery steps; it's not fully unattended-from-cold

## thanks

The story this came from: a 1.83 TB backup, Safari corrupting files on a cable wiggle, a tight 7-day window, and Claude Code as patient mission control. Tested across 4 Google accounts ranging from 700 MB to 1.83 TB. Every byte arrived.

## license

MIT. Have at it. ✿
