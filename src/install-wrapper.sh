#!/bin/sh
# install-wrapper.sh -- container entrypoint shim for the official jellyfin/jellyfin image
#
# Runs as root BEFORE Jellyfin starts. Installs the STRM-aware wrapper for BOTH
# ffmpeg and ffprobe by, for each binary:
#   1. backing up the real binary to <name>.real (once)
#   2. copying our wrapper into place as <name>
# Then execs the original Jellyfin entrypoint so the container behaves exactly as
# before, just with STRM-aware ffmpeg and ffprobe.
#
# Why both:
#   * ffmpeg  -> Intro Skipper audio fingerprinting on .strm libraries
#   * ffprobe -> Jellyfin media probing (duration/codec). Without this, .strm
#                episodes have no RunTimeTicks, so Intro Skipper computes a
#                zero-length analysis window and still returns 0 points.
#
# The wrapper and this script live under /config (persistent appdata), so image
# updates do not remove them. On a Jellyfin update the image ships fresh binaries;
# we detect that (a real ELF, not our shim) and re-wrap, refreshing <name>.real.
#
# The single wrapper script derives which real binary to call from its own name
# ($0), so the very same file works installed as both ffmpeg and ffprobe.

FFDIR="${STRMWRAP_FFDIR:-/usr/lib/jellyfin-ffmpeg}"
SRC="${STRMWRAP_SRC:-/config/strmwrap/ffmpeg-wrapper.sh}"
JELLYFIN_BIN="${STRMWRAP_JELLYFIN_BIN:-/jellyfin/jellyfin}"

# Space-separated list of binaries to wrap (override with STRMWRAP_TARGETS).
TARGETS="${STRMWRAP_TARGETS:-ffmpeg ffprobe}"

install_one() {
    _name="$1"
    _bin="$FFDIR/$_name"
    _real="$FFDIR/$_name.real"

    if [ ! -e "$_bin" ]; then
        echo "[strmwrap] $_name not found at $_bin, skipping"
        return
    fi

    if head -c 2 "$_bin" 2>/dev/null | grep -q '#!'; then
        # already a script (our wrapper from a previous start)
        if [ -x "$_real" ]; then
            cp "$SRC" "$_bin" && chmod 755 "$_bin"
            echo "[strmwrap] $_name wrapper refreshed (real present)"
        else
            echo "[strmwrap] WARNING: $_name is a script but $_name.real missing -- not touching"
        fi
    else
        # real binary -> back it up and install the wrapper
        if cp -a "$_bin" "$_real"; then
            cp "$SRC" "$_bin" && chmod 755 "$_bin"
            echo "[strmwrap] installed $_name wrapper; real binary -> $_name.real"
        else
            echo "[strmwrap] ERROR: could not back up real $_name -- leaving original in place"
        fi
    fi
}

if [ ! -f "$SRC" ]; then
    echo "[strmwrap] wrapper source missing at $SRC, skipping install"
else
    for t in $TARGETS; do
        install_one "$t"
    done
fi

exec "$JELLYFIN_BIN" "$@"
