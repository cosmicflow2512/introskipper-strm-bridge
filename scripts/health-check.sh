#!/bin/sh
# health-check.sh <container> -- verify the wrapper is correctly installed & active.
# Usage: scripts/health-check.sh Jellyfin
set -e
CONTAINER="${1:-Jellyfin}"
FFDIR='/usr/lib/jellyfin-ffmpeg'

echo "== introskipper-strm-bridge health check: $CONTAINER =="

printf "%s" "1) ffmpeg is the wrapper script ... "
if docker exec "$CONTAINER" head -1 "$FFDIR/ffmpeg" 2>/dev/null | grep -q '^#!'; then
    echo "OK"
else
    echo "FAIL (ffmpeg is not the wrapper)"
fi

printf "%s" "2) ffmpeg.real backup present ... "
if docker exec "$CONTAINER" test -x "$FFDIR/ffmpeg.real" 2>/dev/null; then
    echo "OK"
else
    echo "FAIL (no ffmpeg.real)"
fi

printf "%s" "3) real ffmpeg reports a version ... "
V=$(docker exec "$CONTAINER" "$FFDIR/ffmpeg.real" -version 2>/dev/null | head -1 || true)
if [ -n "$V" ]; then
    echo "OK -> $V"
else
    echo "FAIL"
fi

printf "%s" "4) wrapper passes -version through ... "
V2=$(docker exec "$CONTAINER" "$FFDIR/ffmpeg" -version 2>/dev/null | head -1 || true)
if [ -n "$V2" ]; then
    echo "OK -> $V2"
else
    echo "FAIL"
fi

printf "%s" "5) real ffmpeg has network protocols ... "
if docker exec "$CONTAINER" "$FFDIR/ffmpeg.real" -protocols 2>/dev/null | grep -q '^[[:space:]]*https\{0,1\}$'; then
    echo "OK (http/https available)"
else
    echo "WARN (http/https not found -- URL probing may fail)"
fi

echo "== done =="
