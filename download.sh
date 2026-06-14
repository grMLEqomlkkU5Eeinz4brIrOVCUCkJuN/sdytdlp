#!/usr/bin/env bash
#
# Reads playlist/channel URLs from a JSON config and downloads each as MP4 via yt-dlp.
# Can run once, or loop on an interval to automatically pick up new videos.
#
# Config format (default: /config/playlists.json):
#   {
#     "downloads": [
#       { "name": "SawFinMath", "url": "https://www.youtube.com/@SawFinMath/playlists" },
#       { "name": "SomeChannel", "url": "https://...", "format": "optional yt-dlp -f override" }
#     ]
#   }
#
# Behaviour is tuned entirely via environment variables (see README.md).
#
set -uo pipefail

# ----- paths -------------------------------------------------------------------
CONFIG="${CONFIG_FILE:-/config/playlists.json}"
OUTPUT_DIR="${OUTPUT_DIR:-/downloads}"

# ----- scheduling --------------------------------------------------------------
# Empty/unset  -> run once and exit.
# Otherwise    -> run, then sleep INTERVAL, repeat. Accepts a bare number of
#                 seconds or a suffixed value understood by GNU sleep: 30s 5m 6h 1d.
INTERVAL="${INTERVAL:-}"

# ----- download tuning ---------------------------------------------------------
FORMAT="${FORMAT:-bv*[ext=mp4]+ba*[ext=m4a]/bestvideo+bestaudio/best}"
SUB_LANGS="${SUB_LANGS:-en,en-US}"
CONCURRENCY="${CONCURRENCY:-4}"
USE_ARCHIVE="${USE_ARCHIVE:-true}"   # track downloaded video IDs so reruns skip them

# ----- rate limiting & backoff (all optional; only applied when set) -----------
LIMIT_RATE="${LIMIT_RATE:-}"                 # e.g. 4.2M  -> --limit-rate
THROTTLED_RATE="${THROTTLED_RATE:-}"         # e.g. 100K  -> --throttled-rate
RETRIES="${RETRIES:-10}"                     # -R / --retries (number or 'infinite')
FRAGMENT_RETRIES="${FRAGMENT_RETRIES:-10}"   # --fragment-retries
EXTRACTOR_RETRIES="${EXTRACTOR_RETRIES:-3}"  # --extractor-retries
FILE_ACCESS_RETRIES="${FILE_ACCESS_RETRIES:-3}"  # --file-access-retries
RETRY_SLEEP="${RETRY_SLEEP:-}"               # [TYPE:]EXPR e.g. linear=1::2 or exp=1:120
SLEEP_INTERVAL="${SLEEP_INTERVAL:-}"         # min seconds to sleep before each download
MAX_SLEEP_INTERVAL="${MAX_SLEEP_INTERVAL:-}" # max, paired with SLEEP_INTERVAL
SLEEP_REQUESTS="${SLEEP_REQUESTS:-}"         # seconds between extraction requests
SLEEP_SUBTITLES="${SLEEP_SUBTITLES:-}"       # seconds before each subtitle download

# Pass-through escape hatch: extra raw args, space-separated.
EXTRA_ARGS="${EXTRA_ARGS:-}"

# ------------------------------------------------------------------------------
# Build the array of tuning flags shared by every download.
build_common_args() {
  COMMON_ARGS=(
    --merge-output-format mp4
    --write-info-json
    --embed-subs
    --sub-langs "$SUB_LANGS"
    --ignore-errors
    --no-overwrites
    -N "$CONCURRENCY"
    --retries "$RETRIES"
    --fragment-retries "$FRAGMENT_RETRIES"
    --extractor-retries "$EXTRACTOR_RETRIES"
    --file-access-retries "$FILE_ACCESS_RETRIES"
  )

  [[ -n "$LIMIT_RATE" ]]         && COMMON_ARGS+=(--limit-rate "$LIMIT_RATE")
  [[ -n "$THROTTLED_RATE" ]]     && COMMON_ARGS+=(--throttled-rate "$THROTTLED_RATE")
  [[ -n "$RETRY_SLEEP" ]]        && COMMON_ARGS+=(--retry-sleep "$RETRY_SLEEP")
  [[ -n "$SLEEP_INTERVAL" ]]     && COMMON_ARGS+=(--sleep-interval "$SLEEP_INTERVAL")
  [[ -n "$MAX_SLEEP_INTERVAL" ]] && COMMON_ARGS+=(--max-sleep-interval "$MAX_SLEEP_INTERVAL")
  [[ -n "$SLEEP_REQUESTS" ]]     && COMMON_ARGS+=(--sleep-requests "$SLEEP_REQUESTS")
  [[ -n "$SLEEP_SUBTITLES" ]]    && COMMON_ARGS+=(--sleep-subtitles "$SLEEP_SUBTITLES")

  # shellcheck disable=SC2206  # intentional word-splitting for pass-through args
  [[ -n "$EXTRA_ARGS" ]]        && COMMON_ARGS+=($EXTRA_ARGS)
}

# Download a single target. Args: name, url, format-override (may be empty).
download_target() {
  local name="$1" url="$2" fmt="$3"
  [[ -z "$fmt" ]] && fmt="$FORMAT"

  local -a args=("${COMMON_ARGS[@]}")
  args+=(-f "$fmt")
  args+=(-o "${OUTPUT_DIR}/${name}/%(playlist)s/%(playlist_index)s - %(title)s.%(ext)s")

  if [[ "$USE_ARCHIVE" == "true" ]]; then
    local archive="${OUTPUT_DIR}/${name}/.download-archive.txt"
    mkdir -p "${OUTPUT_DIR}/${name}"
    args+=(--download-archive "$archive")
  fi

  echo ""
  echo "=========================================================="
  echo ">> Target : $name"
  echo ">> URL    : $url"
  echo ">> Format : $fmt"
  echo "=========================================================="

  yt-dlp "${args[@]}" "$url"
}

run_once() {
  if [[ ! -f "$CONFIG" ]]; then
    echo "ERROR: config file not found: $CONFIG" >&2
    return 1
  fi

  local count
  count=$(jq '.downloads | length' "$CONFIG") || {
    echo "ERROR: could not parse $CONFIG (invalid JSON?)" >&2
    return 1
  }
  if [[ "$count" -eq 0 ]]; then
    echo "No downloads listed in $CONFIG — nothing to do."
    return 0
  fi

  echo "[$(date -u '+%Y-%m-%d %H:%M:%S UTC')] Starting pass over $count target(s)."

  # jq emits one "name<TAB>url<TAB>format" line per entry (format may be blank).
  while IFS=$'\t' read -r name url fmt; do
    download_target "$name" "$url" "$fmt"
  done < <(jq -r '.downloads[] | [.name, .url, (.format // "")] | @tsv' "$CONFIG")

  echo ""
  echo "[$(date -u '+%Y-%m-%d %H:%M:%S UTC')] Pass complete."
}

# Graceful shutdown so `docker stop` doesn't wait the full grace period.
RUNNING=true
trap 'echo "Received stop signal — exiting after current operation."; RUNNING=false' SIGTERM SIGINT

main() {
  build_common_args

  if [[ -z "$INTERVAL" ]]; then
    run_once
    exit $?
  fi

  echo "Scheduler enabled: re-running every '${INTERVAL}' until stopped."
  while $RUNNING; do
    run_once || echo "Pass exited non-zero; will retry next interval."
    $RUNNING || break
    echo "[$(date -u '+%Y-%m-%d %H:%M:%S UTC')] Sleeping ${INTERVAL} until next pass..."
    # Backgrounded sleep + wait so signals interrupt the nap immediately.
    sleep "$INTERVAL" &
    wait $! 2>/dev/null
  done
  echo "Scheduler stopped."
}

main
