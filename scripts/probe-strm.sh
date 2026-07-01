#!/bin/sh
# probe-strm.sh <container> <strm-path-inside-container> -- one-shot proof that a
# .strm resolves and Chromaprint produces output through the wrapper.
# Example: scripts/probe-strm.sh Jellyfin "/data/tv/Show/S01/Show - S01E01.strm"
set -e
CONTAINER="${1:-Jellyfin}"
STRM="$2"
[ -n "$STRM" ] || { echo "usage: $0 <container> <strm-path-inside-container>"; exit 2; }

echo "Probing: $STRM"
docker exec -e STRMWRAP_LOG=/config/strmwrap/probe.log "$CONTAINER" \
    /usr/lib/jellyfin-ffmpeg/ffmpeg -i "$STRM" -t 30 -ac 2 -ar 11025 \
    -f chromaprint -fp_format raw - 2>&1 | tail -8

echo "--- wrapper log (last lines) ---"
docker exec "$CONTAINER" tail -3 /config/strmwrap/probe.log 2>/dev/null || echo "(no log)"
