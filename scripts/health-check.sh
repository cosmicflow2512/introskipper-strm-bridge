#!/bin/sh
# health-check.sh <container> -- verify the wrapper is correctly installed & active
# for both ffmpeg and ffprobe. Usage: scripts/health-check.sh Jellyfin
set -e
CONTAINER="${1:-Jellyfin}"
FFDIR='/usr/lib/jellyfin-ffmpeg'

echo "== introskipper-strm-bridge health check: $CONTAINER =="

for bin in ffmpeg ffprobe; do
    echo "-- $bin --"
    printf "  is the wrapper script ... "
    if docker exec "$CONTAINER" head -1 "$FFDIR/$bin" 2>/dev/null | grep -q '^#!'; then
        echo "OK"
    else
        echo "FAIL ($bin is not the wrapper)"
    fi

    printf "  %s.real backup present ... " "$bin"
    if docker exec "$CONTAINER" test -x "$FFDIR/$bin.real" 2>/dev/null; then
        echo "OK"
    else
        echo "FAIL (no $bin.real)"
    fi

    printf "  wrapper passes -version through ... "
    V=$(docker exec "$CONTAINER" "$FFDIR/$bin" -version 2>/dev/null | head -1 || true)
    if [ -n "$V" ]; then
        echo "OK -> $V"
    else
        echo "FAIL"
    fi
done

echo "-- network --"
printf "  real ffmpeg has http/https ... "
if docker exec "$CONTAINER" "$FFDIR/ffmpeg.real" -protocols 2>/dev/null | grep -q '^[[:space:]]*https\{0,1\}$'; then
    echo "OK"
else
    echo "WARN (http/https not found -- URL probing may fail)"
fi

echo "== done =="
