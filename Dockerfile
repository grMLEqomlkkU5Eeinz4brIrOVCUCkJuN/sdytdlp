# yt-dlp playlist downloader with optional scheduling
FROM python:3.12-slim

# ffmpeg : required by yt-dlp to merge video/audio streams and embed subs.
# jq     : used by the entrypoint to parse the JSON config.
# tini   : minimal init so SIGTERM reaches the script for clean shutdown.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg jq tini ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Install yt-dlp (latest release from PyPI).
RUN pip install --no-cache-dir --upgrade yt-dlp

COPY download.sh /usr/local/bin/download.sh
RUN chmod +x /usr/local/bin/download.sh

# Config is mounted at /config, output is written to /downloads.
VOLUME ["/config", "/downloads"]

ENV CONFIG_FILE=/config/playlists.json \
    OUTPUT_DIR=/downloads \
    CONCURRENCY=4 \
    USE_ARCHIVE=true

# tini reaps the long-lived scheduler loop and forwards signals.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/download.sh"]
