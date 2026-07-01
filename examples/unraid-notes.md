# Unraid setup notes

Tested on Unraid 7.3.x with the **official** `jellyfin/jellyfin:latest` image
(container running as root — the official image ignores PUID/PGID, so no `--user`
is set and the entrypoint can replace the binaries).

## 1. Place the files in appdata

Your Jellyfin `/config` maps to something like `/mnt/cache/appdata/Jellyfin`.
Create the `strmwrap` folder there and drop both scripts in:

```
/mnt/cache/appdata/Jellyfin/strmwrap/ffmpeg-wrapper.sh
/mnt/cache/appdata/Jellyfin/strmwrap/install-wrapper.sh
```

```sh
chmod 755 /mnt/cache/appdata/Jellyfin/strmwrap/*.sh
```

## 2. Override the container entrypoint

Edit the Jellyfin container template → toggle **Advanced View** → **Extra Parameters**:

```
--entrypoint=/config/strmwrap/install-wrapper.sh
```

Apply. Unraid recreates the container. On start, `install-wrapper.sh` backs up the
real `ffmpeg` and `ffprobe`, installs the wrapper as both, then execs Jellyfin.

Optional: add a Variable `STRMWRAP_LOG` = `/config/strmwrap/wrapper.log` to log
every resolved URL (useful for verifying Intro Skipper actually goes through the
wrapper).

## 3. Verify

```sh
docker exec Jellyfin head -1 /usr/lib/jellyfin-ffmpeg/ffmpeg     # -> #!/bin/sh
docker exec Jellyfin head -1 /usr/lib/jellyfin-ffmpeg/ffprobe    # -> #!/bin/sh
docker exec Jellyfin ls -la /usr/lib/jellyfin-ffmpeg/*.real      # both backups
```

Or run the bundled check:

```sh
scripts/health-check.sh Jellyfin
```

## 4. Prove a .strm resolves (both tools)

```sh
# ffmpeg: audio for Chromaprint
scripts/probe-strm.sh Jellyfin "/data/tv/Some Show/S01/Some Show - S01E01.strm"

# ffprobe: duration for RunTimeTicks
docker exec Jellyfin /usr/lib/jellyfin-ffmpeg/ffprobe \
  -v error -show_entries format=duration -of default=noprint_wrappers=1 \
  "/data/tv/Some Show/S01/Some Show - S01E01.strm"
```

## 5. Populate durations, then analyze

`.strm` items need `RunTimeTicks` before Intro Skipper can compute a real analysis
window. With `ffprobe` wrapped, a probing plugin (e.g. JellySTRMprobe) can set them:

- Dashboard → Scheduled Tasks → **Probe STRM Media Info** → run

For items that already have partial media info but a missing duration (an artifact
of a pre-wrapper probe attempt), a probe plugin may skip them. A quick, lossless
fix is to hit each item's PlaybackInfo endpoint, which forces Jellyfin to resolve
the duration:

```sh
KEY="<your-api-key>"; JF="http://localhost:8096"
# for each ItemId lacking a duration:
curl -s -X POST "$JF/Items/$ID/PlaybackInfo?api_key=$KEY" \
  -H "Content-Type: application/json" \
  -d '{"MaxStreamingBitrate":140000000,"EnableDirectPlay":true,"EnableDirectStream":true}'
```

Then:

- Dashboard → Scheduled Tasks → **Clean Intro Skipper Cache** → run
- Dashboard → Scheduled Tasks → **Detect and Analyze Media Segments** → run

## Rollback

```sh
docker exec Jellyfin sh -c '
  mv /usr/lib/jellyfin-ffmpeg/ffmpeg.real  /usr/lib/jellyfin-ffmpeg/ffmpeg
  mv /usr/lib/jellyfin-ffmpeg/ffprobe.real /usr/lib/jellyfin-ffmpeg/ffprobe'
# remove the --entrypoint Extra Parameter from the template
docker restart Jellyfin
```

## After a Jellyfin update

The image ships fresh binaries. `install-wrapper.sh` detects each is a real ELF
again (not the shim) and re-wraps it, refreshing the `.real` backups. Verify with
`scripts/health-check.sh Jellyfin`.
