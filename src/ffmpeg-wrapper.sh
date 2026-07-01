#!/bin/sh
# ffmpeg-wrapper.sh -- STRM-aware ffmpeg shim for the official jellyfin/jellyfin image
#
# Intro Skipper calls ffmpeg with the RAW path to a .strm file. ffmpeg then reads
# the text file instead of a media container, Chromaprint gets 0 samples, and you
# see "Chromaprint returned 0 points" in the Jellyfin log. This wrapper detects a
# .strm argument, reads the streaming URL out of it, and re-invokes the REAL ffmpeg
# against that URL so Chromaprint sees actual audio.
#
# Everything else (normal playback/transcode, -version, pipe:, real media files) is
# passed through to the real ffmpeg completely unchanged.
#
# POSIX sh only (the base image ships /bin/sh = dash). Idempotent: only rewrites an
# argument that ends in .strm AND exists as a readable file. Anything else is left
# byte-for-byte identical.

REAL="${STRMWRAP_REAL:-/usr/lib/jellyfin-ffmpeg/ffmpeg.real}"
LOG="${STRMWRAP_LOG:-}"
WHITELIST="${STRMWRAP_WHITELIST:-file,crypto,data,http,https,tcp,tls,unix}"

log() {
    [ -n "$LOG" ] || return 0
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null || true
}

# Print the first real (non-comment, non-blank) line of a .strm file.
resolve_strm() {
    sed -e 's/\r$//' "$1" 2>/dev/null \
        | grep -v '^[[:space:]]*#' \
        | grep -v '^[[:space:]]*$' \
        | head -n 1 \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

is_strm_file() {
    case "$1" in
        *.strm) [ -f "$1" ] && [ -r "$1" ] ;;
        *) return 1 ;;
    esac
}

rewrote=0
NEWARGS_N=0

for a in "$@"; do
    if is_strm_file "$a"; then
        url="$(resolve_strm "$a")"
        if [ -n "$url" ]; then
            log "REWRITE strm='$a' -> url='$url'"
            eval "NEWARG_$NEWARGS_N=\$url"
            NEWARGS_N=$((NEWARGS_N+1))
            rewrote=1
            continue
        else
            log "WARN could not resolve URL from '$a', passing through"
        fi
    fi
    eval "NEWARG_$NEWARGS_N=\$a"
    NEWARGS_N=$((NEWARGS_N+1))
done

set --
i=0
while [ "$i" -lt "$NEWARGS_N" ]; do
    eval "val=\$NEWARG_$i"
    # shellcheck disable=SC2154  # val assigned via eval on the preceding line
    set -- "$@" "$val"
    i=$((i+1))
done

if [ "$rewrote" -eq 1 ]; then
    case " $* " in
        *" -protocol_whitelist "*) : ;;
        *) set -- -protocol_whitelist "$WHITELIST" "$@" ;;
    esac
    log "EXEC (rewritten): $REAL $*"
fi

exec "$REAL" "$@"
