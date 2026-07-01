#!/bin/sh
# install-wrapper.sh -- container entrypoint shim for the official jellyfin/jellyfin image
#
# Runs as root BEFORE Jellyfin starts. Installs the STRM-aware ffmpeg wrapper by:
#   1. backing up the real binary to ffmpeg.real (once)
#   2. copying our wrapper into place as ffmpeg
# Then execs the original Jellyfin entrypoint so the container behaves exactly as
# before, just with a STRM-aware ffmpeg.
#
# This script and the wrapper live under /config (persistent appdata), so image
# updates do not remove them. On a Jellyfin update the image ships a fresh real
# ffmpeg at /usr/lib/jellyfin-ffmpeg/ffmpeg; we detect that (a real ELF, not our
# shim) and re-wrap it, refreshing ffmpeg.real to the new version.

FFDIR="${STRMWRAP_FFDIR:-/usr/lib/jellyfin-ffmpeg}"
FF="$FFDIR/ffmpeg"
FF_REAL="$FFDIR/ffmpeg.real"
SRC="${STRMWRAP_SRC:-/config/strmwrap/ffmpeg-wrapper.sh}"
JELLYFIN_BIN="${STRMWRAP_JELLYFIN_BIN:-/jellyfin/jellyfin}"

if [ ! -f "$SRC" ]; then
    echo "[strmwrap] wrapper source missing at $SRC, skipping install"
elif head -c 2 "$FF" 2>/dev/null | grep -q '#!'; then
    # ffmpeg is already a script (our wrapper from a previous start)
    if [ -x "$FF_REAL" ]; then
        cp "$SRC" "$FF" && chmod 755 "$FF"
        echo "[strmwrap] wrapper refreshed (ffmpeg.real present)"
    else
        echo "[strmwrap] WARNING: ffmpeg is a script but ffmpeg.real is missing -- not touching"
    fi
else
    # ffmpeg is a real binary -> back it up and install the wrapper
    if cp -a "$FF" "$FF_REAL"; then
        cp "$SRC" "$FF" && chmod 755 "$FF"
        echo "[strmwrap] installed wrapper; real binary -> ffmpeg.real"
    else
        echo "[strmwrap] ERROR: could not back up real ffmpeg -- leaving original in place"
    fi
fi

exec "$JELLYFIN_BIN" "$@"
