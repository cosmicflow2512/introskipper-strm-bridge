#!/bin/sh
# ffmpeg-wrapper.sh -- STRM-aware ffmpeg/ffprobe shim for the official jellyfin image
#
# Both Intro Skipper (audio fingerprinting via ffmpeg) and Jellyfin's media probing
# (duration/codec via ffprobe) receive the path to a .strm file. The tool then reads
# the text file instead of a media container:
#   * ffmpeg  -> Chromaprint gets 0 samples -> "Chromaprint returned 0 points"
#   * ffprobe -> "Invalid data found" -> no RunTimeTicks -> Intro Skipper later
#                computes a zero-length window (-to 0) and still gets 0 points
#
# This wrapper detects a .strm argument, reads the streaming URL out of it, and
# re-invokes the REAL binary against that URL so it sees actual media. The same
# script works for both ffmpeg and ffprobe: the real binary is derived from the
# name the wrapper was invoked as ($0), so ffmpeg -> ffmpeg.real, ffprobe ->
# ffprobe.real (override with STRMWRAP_REAL if needed).
#
# Jellyfin may pass the path with a "file:" protocol prefix
# (e.g. "file:/data/tv/Show/ep.strm"); the wrapper strips that prefix before
# checking/reading the file, and substitutes the resolved URL either way.
#
# Everything else (normal playback/transcode, -version, pipe:, real media files) is
# passed through to the real binary completely unchanged.
#
# POSIX sh only (the base image ships /bin/sh = dash). Idempotent: only rewrites an
# argument that resolves to a readable .strm file.

# Derive the real binary from how we were invoked, unless explicitly overridden.
# e.g. invoked as /usr/lib/jellyfin-ffmpeg/ffprobe -> /usr/lib/jellyfin-ffmpeg/ffprobe.real
# ($0 always carries the resolved path here: for a shebang script the kernel hands
# the interpreter the full path it resolved, even when invoked via PATH.)
if [ -n "${STRMWRAP_REAL:-}" ]; then
    REAL="$STRMWRAP_REAL"
else
    REAL="${0}.real"
fi

LOG="${STRMWRAP_LOG:-}"
WHITELIST="${STRMWRAP_WHITELIST:-file,crypto,data,http,https,tcp,tls,unix}"

log() {
    [ -n "$LOG" ] || return 0
    printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(basename "$0")" "$*" >> "$LOG" 2>/dev/null || true
}

# Strip a leading "file:" protocol prefix, if present. ffmpeg/ffprobe accept both
# "file:/path" and "/path"; for our filesystem checks we need the bare path.
strip_file_scheme() {
    case "$1" in
        file:*) printf '%s' "${1#file:}" ;;
        *)      printf '%s' "$1" ;;
    esac
}

# Print the first real (non-comment, non-blank) line of a .strm file.
resolve_strm() {
    sed -e 's/\r$//' "$1" 2>/dev/null \
        | grep -v '^[[:space:]]*#' \
        | grep -v '^[[:space:]]*$' \
        | head -n 1 \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# Returns the bare path if $1 is (optionally file:-prefixed) a readable .strm file,
# otherwise returns nothing (empty).
strm_path() {
    _p="$(strip_file_scheme "$1")"
    case "$_p" in
        *.strm) [ -f "$_p" ] && [ -r "$_p" ] && printf '%s' "$_p" ;;
        *) : ;;
    esac
}

rewrote=0
NEWARGS_N=0

for a in "$@"; do
    p="$(strm_path "$a")"
    if [ -n "$p" ]; then
        url="$(resolve_strm "$p")"
        if [ -n "$url" ]; then
            log "REWRITE arg='$a' -> url='$url'"
            eval "NEWARG_$NEWARGS_N=\$url"
            NEWARGS_N=$((NEWARGS_N+1))
            rewrote=1
            continue
        else
            log "WARN could not resolve URL from '$a' (path='$p'), passing through"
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
