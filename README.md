# SDYtdlp

A small Docker image that reads playlist/channel URLs from a JSON file and downloads each as MP4 using [yt-dlp](https://github.com/yt-dlp/yt-dlp). It can run once, or run on a schedule to **automatically pick up new videos**, with configurable rate limiting and retry/backoff. (I use this in parallel with jellyfin to update playlists or music releases on jellyfin)

## Configure the playlists

Edit `playlists.json`. List as many targets as you want:

```json
{
  "downloads": [
    { "name": "SawFinMath", "url": "https://www.youtube.com/@SawFinMath/playlists" },
    { "name": "ExampleSinglePlaylist", "url": "https://www.youtube.com/playlist?list=PL..." },
    { "name": "ExampleAudioOnly", "url": "https://www.youtube.com/playlist?list=PL...", "format": "ba*[ext=m4a]/bestaudio" }
  ]
}
```
> I am a donor on the [patreon](https://www.patreon.com/sawfin). Please check her work out, she does amazing stuff.

- `name` *(required)*: top-level folder this target's videos land in.
- `url` *(required)*: any URL yt-dlp accepts (single video, playlist, or a channel `/playlists` page).
- `format` *(optional)*: per-target `yt-dlp -f` override (e.g. audio-only). Falls back to the global `FORMAT`.

Files are written as: `downloads/<name>/<playlist>/<index> - <title>.mp4`

## Run

With Docker Compose (recommended for scheduling + auto-restart):

```bash
docker compose up --build -d      # runs in the background on the INTERVAL set in compose
docker compose logs -f            # follow progress
docker compose down               # stop
```

Or plain Docker, one-shot:

```bash
docker build -t sdytdlp .
docker run --rm \
  -v "$PWD/playlists.json:/config/playlists.json:ro" \
  -v "$PWD/downloads:/downloads" \
  sdytdlp
```

Add `-e INTERVAL=6h` to that `docker run` to make it loop instead of exiting.

## Automatic updates (scheduling)

Set `INTERVAL` to turn the container into a self-scheduling updater: it downloads everything, sleeps, then runs again, forever, until stopped. With `USE_ARCHIVE=true` (the default) each target keeps a `.download-archive.txt` of video IDs it has already fetched, so each pass only downloads **new** videos.

`INTERVAL` accepts a bare number of seconds or a suffixed value: `30s`, `15m`, `6h`, `1d`. Leave it empty/unset to run once and exit. Shutdown is graceful, `docker stop` / `Ctrl-C` interrupts the sleep immediately.

## Environment variables

| Variable              | Default                  | Purpose                                                            |
| --------------------- | ------------------------ | ----------------------------------------------------------------- |
| `INTERVAL`            | *(unset = run once)*     | Re-run period for auto-updates: `6h`, `30m`, `3600`, …            |
| `CONFIG_FILE`         | `/config/playlists.json` | Path to the JSON config inside the container                      |
| `OUTPUT_DIR`          | `/downloads`             | Where files are written                                           |
| `CONCURRENCY`         | `4`                      | Concurrent fragments per video (`-N`)                             |
| `FORMAT`              | `bv*[ext=mp4]+ba*[ext=m4a]/bestvideo+bestaudio/best` | Global `yt-dlp -f` format selector     |
| `SUB_LANGS`           | `en,en-US`               | Subtitle languages to embed                                       |
| `USE_ARCHIVE`         | `true`                   | Track downloaded IDs so reruns only fetch new videos              |
| **Rate limiting**     |                          |                                                                   |
| `LIMIT_RATE`          | *(unset)*                | Cap speed, e.g. `4.2M` → `--limit-rate`                           |
| `THROTTLED_RATE`      | *(unset)*                | Re-extract if speed drops below, e.g. `100K` → `--throttled-rate` |
| **Retries / backoff** |                          |                                                                   |
| `RETRIES`             | `10`                     | `--retries` (number or `infinite`)                                |
| `FRAGMENT_RETRIES`    | `10`                     | `--fragment-retries`                                              |
| `EXTRACTOR_RETRIES`   | `3`                      | `--extractor-retries`                                             |
| `FILE_ACCESS_RETRIES` | `3`                      | `--file-access-retries`                                           |
| `RETRY_SLEEP`         | *(unset)*                | Backoff: `linear=START:END:STEP` or `exp=START:END:BASE`, optional `TYPE:` prefix (`http`/`fragment`/`file_access`/`extractor`) |
| **Politeness sleeps** |                          |                                                                   |
| `SLEEP_INTERVAL`      | *(unset)*                | Min seconds before each video download                            |
| `MAX_SLEEP_INTERVAL`  | *(unset)*                | Randomised upper bound, paired with `SLEEP_INTERVAL`              |
| `SLEEP_REQUESTS`      | *(unset)*                | Seconds between extraction requests                               |
| `SLEEP_SUBTITLES`     | *(unset)*                | Seconds before each subtitle download                             |
| `EXTRA_ARGS`          | *(unset)*                | Any extra raw yt-dlp flags appended to every call                 |

### Example: gentle, rate-limited nightly updater

```yaml
environment:
  INTERVAL: 1d
  LIMIT_RATE: "2M"
  RETRY_SLEEP: "exp=1:120"     # exponential backoff, 1s → cap 120s
  SLEEP_INTERVAL: "5"
  MAX_SLEEP_INTERVAL: "30"     # wait 5–30s between videos to look less bot-like
  SLEEP_REQUESTS: "1"
```

Unset rate/backoff variables are simply not passed, so yt-dlp uses its own defaults.
