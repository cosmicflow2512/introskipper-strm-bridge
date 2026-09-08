#!/bin/sh
# health-check.sh <container> -- verify the wrapper is correctly installed & active
# for both ffmpeg and ffprobe, and that the surrounding Jellyfin install matches.
# Usage: scripts/health-check.sh Jellyfin
#
# Environment:
#   JF_URL   base URL used *inside* the container to read the public server info
#            (default http://localhost:8096). Only needed if you moved the HTTP port.
set -e
CONTAINER="${1:-Jellyfin}"
FFDIR='/usr/lib/jellyfin-ffmpeg'
JF_URL="${JF_URL:-http://localhost:8096}"

# Pull a string field out of a flat JSON document without requiring jq in the
# container (the official image ships neither jq nor python).
json_field() {
    printf '%s' "$1" | tr -d '\n' \
        | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}

# First dot-separated component of a version string ("12.0.2.0" -> "12").
major() {
    printf '%s' "${1%%.*}"
}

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

# --- server & plugin ABI -----------------------------------------------------
# Jellyfin 12.0 targets .NET 10 and broke the plugin ABI: a plugin built for
# 10.11 does not load on 12.0. The wrapper itself is unaffected (it is plain
# shell in front of the ffmpeg binaries), but Intro Skipper has to be the build
# for the running server, otherwise nothing analyzes .strm or anything else.
echo "-- server --"
printf "  jellyfin version ... "
INFO=$(docker exec "$CONTAINER" curl -fsS --noproxy 'localhost' \
    "$JF_URL/System/Info/Public" 2>/dev/null || true)
SERVER_VERSION=$(json_field "$INFO" Version)
if [ -n "$SERVER_VERSION" ]; then
    echo "OK -> $SERVER_VERSION"
else
    echo "WARN (could not read $JF_URL/System/Info/Public -- set JF_URL if the port differs)"
fi

echo "-- plugins --"
PLUGIN_METAS=$(docker exec "$CONTAINER" sh -c \
    'ls -1 "${JELLYFIN_DATA_DIR:-/config}"/plugins/*/meta.json 2>/dev/null' || true)
if [ -z "$PLUGIN_METAS" ]; then
    echo "  WARN (no plugin meta.json found -- is /config mounted and are plugins installed?)"
else
    SAW_INTRO_SKIPPER=0
    # Plugin directories are named "<Name>_<Version>" and names contain spaces,
    # so iterate line-wise instead of relying on word splitting.
    echo "$PLUGIN_METAS" | while IFS= read -r meta; do
        [ -n "$meta" ] || continue
        JSON=$(docker exec "$CONTAINER" cat "$meta" 2>/dev/null || true)
        [ -n "$JSON" ] || continue
        P_NAME=$(json_field "$JSON" name)
        P_VERSION=$(json_field "$JSON" version)
        P_ABI=$(json_field "$JSON" targetAbi)
        printf '  %-28s %-12s targetAbi %-12s ' \
            "${P_NAME:-?}" "${P_VERSION:-?}" "${P_ABI:-?}"
        if [ -z "$SERVER_VERSION" ] || [ -z "$P_ABI" ]; then
            echo "(server version unknown -- not compared)"
        elif [ "$(major "$P_ABI")" = "$(major "$SERVER_VERSION")" ]; then
            echo "OK"
        else
            echo "WARN (built for Jellyfin $(major "$P_ABI").x, server is $(major "$SERVER_VERSION").x)"
        fi
    done

    case "$PLUGIN_METAS" in
        *[Ii]ntro*[Ss]kipper*) SAW_INTRO_SKIPPER=1 ;;
        *) : ;;
    esac
    if [ "$SAW_INTRO_SKIPPER" -eq 0 ]; then
        echo "  WARN (no Intro Skipper plugin directory found -- the wrapper only helps once it is installed)"
    fi
fi

echo "== done =="
