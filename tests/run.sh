#!/bin/sh
# Self-contained test suite for ffmpeg-wrapper.sh.
# Stubs the "real" ffmpeg with a script that echoes its args, so we assert routing,
# URL parsing and option injection without any real ffmpeg and without root.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
WRAPPER="$ROOT/src/ffmpeg-wrapper.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Stub real ffmpeg: prints each arg on its own line, prefixed.
cat > "$WORK/ffmpeg.real" << 'STUB'
#!/bin/sh
for a in "$@"; do printf 'ARG:%s\n' "$a"; done
STUB
chmod +x "$WORK/ffmpeg.real"

export STRMWRAP_REAL="$WORK/ffmpeg.real"
unset STRMWRAP_LOG

PASS=0
FAIL=0
check() {
    _name="$1"; _expected="$2"; _actual="$3"
    if [ "$_expected" = "$_actual" ]; then
        printf 'PASS  %s\n' "$_name"; PASS=$((PASS+1))
    else
        printf 'FAIL  %s\n' "$_name"
        printf '  expected: %s\n' "$_expected"
        printf '  actual:   %s\n' "$_actual"
        FAIL=$((FAIL+1))
    fi
}

# --- fixtures ---
mkdir -p "$WORK/tv/Show S01"
printf 'http://host:3000/view/abc?downloadKey=xyz&extension=mkv\n' \
    > "$WORK/tv/Show S01/ep01.strm"
printf '# comment line\n\nhttp://host:3000/view/def?key=1\n' \
    > "$WORK/tv/commented.strm"
: > "$WORK/tv/empty.strm"

# 1) .strm as -i input is rewritten to URL + whitelist injected
out=$(sh "$WRAPPER" -i "$WORK/tv/Show S01/ep01.strm" -f chromaprint -)
exp="ARG:-protocol_whitelist
ARG:file,crypto,data,http,https,tcp,tls,unix
ARG:-i
ARG:http://host:3000/view/abc?downloadKey=xyz&extension=mkv
ARG:-f
ARG:chromaprint
ARG:-"
check "strm rewritten + whitelist injected" "$exp" "$out"

# 2) real URL passthrough: no rewrite, no whitelist
out=$(sh "$WRAPPER" -i "http://host/real?k=1" -c:v copy out.ts)
exp="ARG:-i
ARG:http://host/real?k=1
ARG:-c:v
ARG:copy
ARG:out.ts"
check "url passthrough unchanged" "$exp" "$out"

# 3) local file passthrough
out=$(sh "$WRAPPER" -i "/data/movies/Real.mkv" -f null -)
exp="ARG:-i
ARG:/data/movies/Real.mkv
ARG:-f
ARG:null
ARG:-"
check "local file passthrough" "$exp" "$out"

# 4) -version passthrough
out=$(sh "$WRAPPER" -version)
exp="ARG:-version"
check "version passthrough" "$exp" "$out"

# 5) non-existent .strm passthrough (no crash, no rewrite)
out=$(sh "$WRAPPER" -i "$WORK/tv/missing.strm" -f null -)
exp="ARG:-i
ARG:$WORK/tv/missing.strm
ARG:-f
ARG:null
ARG:-"
check "missing strm passthrough" "$exp" "$out"

# 6) empty .strm passthrough (fallback)
out=$(sh "$WRAPPER" -i "$WORK/tv/empty.strm" -f null -)
exp="ARG:-i
ARG:$WORK/tv/empty.strm
ARG:-f
ARG:null
ARG:-"
check "empty strm passthrough" "$exp" "$out"

# 7) comments/blank lines skipped, first URL used
out=$(sh "$WRAPPER" -i "$WORK/tv/commented.strm" -f null -)
exp="ARG:-protocol_whitelist
ARG:file,crypto,data,http,https,tcp,tls,unix
ARG:-i
ARG:http://host:3000/view/def?key=1
ARG:-f
ARG:null
ARG:-"
check "commented strm resolves first url" "$exp" "$out"

# 8) whitelist not double-injected if already present
out=$(sh "$WRAPPER" -protocol_whitelist file,http -i "$WORK/tv/Show S01/ep01.strm" -f null -)
exp="ARG:-protocol_whitelist
ARG:file,http
ARG:-i
ARG:http://host:3000/view/abc?downloadKey=xyz&extension=mkv
ARG:-f
ARG:null
ARG:-"
check "existing whitelist not duplicated" "$exp" "$out"

# 9) file:-prefixed .strm is rewritten (Jellyfin/Intro Skipper style)
out=$(sh "$WRAPPER" -i "file:$WORK/tv/Show S01/ep01.strm" -f chromaprint -)
exp="ARG:-protocol_whitelist
ARG:file,crypto,data,http,https,tcp,tls,unix
ARG:-i
ARG:http://host:3000/view/abc?downloadKey=xyz&extension=mkv
ARG:-f
ARG:chromaprint
ARG:-"
check "file: prefixed strm rewritten" "$exp" "$out"

# 10) file:-prefixed real media file passes through unchanged
out=$(sh "$WRAPPER" -i "file:/data/movies/Real.mkv" -f null -)
exp="ARG:-i
ARG:file:/data/movies/Real.mkv
ARG:-f
ARG:null
ARG:-"
check "file: prefixed real file passthrough" "$exp" "$out"

# 11) file:-prefixed non-existent .strm passes through unchanged
out=$(sh "$WRAPPER" -i "file:$WORK/tv/missing.strm" -f null -)
exp="ARG:-i
ARG:file:$WORK/tv/missing.strm
ARG:-f
ARG:null
ARG:-"
check "file: prefixed missing strm passthrough" "$exp" "$out"

# 12) ffprobe-style: .strm as LAST positional arg (no -i) is rewritten
out=$(sh "$WRAPPER" -v error -show_entries format=duration "$WORK/tv/Show S01/ep01.strm")
exp="ARG:-protocol_whitelist
ARG:file,crypto,data,http,https,tcp,tls,unix
ARG:-v
ARG:error
ARG:-show_entries
ARG:format=duration
ARG:http://host:3000/view/abc?downloadKey=xyz&extension=mkv"
check "ffprobe-style trailing strm rewritten" "$exp" "$out"

# 13) REAL derived from \$0 when STRMWRAP_REAL is unset
# Create name-specific stubs and invoke the wrapper under each name.
cp "$WRAPPER" "$WORK/ffmpeg"
cp "$WRAPPER" "$WORK/ffprobe"
cat > "$WORK/ffmpeg.real" << 'STUB2'
#!/bin/sh
echo "REALBIN:ffmpeg"
for a in "$@"; do printf 'ARG:%s\n' "$a"; done
STUB2
cat > "$WORK/ffprobe.real" << 'STUB3'
#!/bin/sh
echo "REALBIN:ffprobe"
for a in "$@"; do printf 'ARG:%s\n' "$a"; done
STUB3
chmod +x "$WORK/ffmpeg.real" "$WORK/ffprobe.real" "$WORK/ffmpeg" "$WORK/ffprobe"

# invoke as ffprobe (unset STRMWRAP_REAL so $0-derivation kicks in)
out=$(env -u STRMWRAP_REAL "$WORK/ffprobe" -show_entries format=duration "$WORK/tv/Show S01/ep01.strm" | head -1)
check "ffprobe derives ffprobe.real from \$0" "REALBIN:ffprobe" "$out"

# invoke as ffmpeg
out=$(env -u STRMWRAP_REAL "$WORK/ffmpeg" -i "$WORK/tv/Show S01/ep01.strm" -f null - | head -1)
check "ffmpeg derives ffmpeg.real from \$0" "REALBIN:ffmpeg" "$out"

# 15) PATH-based invocation: even when called by bare name from an unrelated cwd,
# $0 carries the kernel-resolved path, so the wrapper finds its own sibling .real
# (a decoy ffmpeg.real earlier in PATH must NOT win).
mkdir -p "$WORK/decoy"
cat > "$WORK/decoy/ffmpeg.real" << 'STUB4'
#!/bin/sh
echo "REALBIN:decoy"
STUB4
chmod +x "$WORK/decoy/ffmpeg.real"
out=$(cd / && env -u STRMWRAP_REAL PATH="$WORK/decoy:$WORK:$PATH" ffmpeg -version | head -1)
check "bare-name PATH invocation picks own sibling, not decoy" "REALBIN:ffmpeg" "$out"

# --- health-check.sh: server version & plugin ABI reporting ------------------
# Jellyfin 12.0 broke the plugin ABI, so the health check reports the server
# version and every plugin's targetAbi. Stub `docker` so this runs without a
# container: `docker exec <c> curl ...` returns a canned /System/Info/Public
# document, `docker exec <c> sh -c ...` runs against a fixture plugin tree and
# `docker exec <c> cat ...` reads from it. Everything else fails like a missing
# binary, so the ffmpeg/ffprobe sections simply report FAIL here.
HC="$ROOT/scripts/health-check.sh"
mkdir -p "$WORK/hcbin" \
    "$WORK/config/plugins/Intro Skipper_12.0.2.0" \
    "$WORK/config/plugins/Old Plugin_1.0.0.0"
printf '{"name":"Intro Skipper","version":"12.0.2.0","targetAbi":"12.0.0.0"}\n' \
    > "$WORK/config/plugins/Intro Skipper_12.0.2.0/meta.json"
printf '{"name":"Old Plugin","version":"1.0.0.0","targetAbi":"10.11.0.0"}\n' \
    > "$WORK/config/plugins/Old Plugin_1.0.0.0/meta.json"
cat > "$WORK/hcbin/docker" << STUBDOCKER
#!/bin/sh
[ "\$1" = "exec" ] || exit 1
shift 2   # drop "exec" and the container name
case "\$1" in
    curl) printf '{"ServerName":"jf","Version":"12.0.0","ProductName":"Jellyfin Server"}\n' ;;
    sh)   shift 2; JELLYFIN_DATA_DIR="$WORK/config"; export JELLYFIN_DATA_DIR; eval "\$@" ;;
    cat)  shift; cat "\$@" ;;
    *)    exit 1 ;;
esac
STUBDOCKER
chmod +x "$WORK/hcbin/docker"

hc_run() { PATH="$WORK/hcbin:$PATH" sh "$HC" Jellyfin 2>/dev/null; }

# 16) server version is read from /System/Info/Public
out=$(hc_run | sed -n 's/^  jellyfin version \.\.\. //p')
check "health-check reports server version" "OK -> 12.0.0" "$out"

# 17) a plugin whose targetAbi major matches the server is OK, a stale one warns
#     (plugin directory names contain spaces -- the listing must survive that)
out=$(hc_run | sed -n 's/^  Intro Skipper  *\([^ ]*\) *targetAbi *\([^ ]*\) *\(.*\)$/\1|\2|\3/p')
check "health-check lists matching plugin as OK" "12.0.2.0|12.0.0.0|OK" "$out"
out=$(hc_run | grep -c 'WARN (built for Jellyfin 10.x, server is 12.x)' || true)
check "health-check flags stale plugin ABI" "1" "$out"

# 18) missing Intro Skipper is called out
rm -rf "$WORK/config/plugins/Intro Skipper_12.0.2.0"
out=$(hc_run | grep -c 'no Intro Skipper plugin directory found' || true)
check "health-check warns when Intro Skipper is absent" "1" "$out"

echo ""
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
