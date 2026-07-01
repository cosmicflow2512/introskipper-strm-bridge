# Unraid setup notes

Tested on Unraid 7.3.x with the **official** `jellyfin/jellyfin:latest` image
(container running as root, i.e. no `--user` set).

## 1. Place the files in appdata

Your Jellyfin `/config` maps to something like `/mnt/cache/appdata/Jellyfin`.
Create the `strmwrap` folder there and drop both scripts in:

```
/mnt/cache/appdata/Jellyfin/strmwrap/ffmpeg-wrapper.sh
/mnt/cache/appdata/Jellyfin/strmwrap/install-wrapper.sh
```

Make them executable:

```sh
chmod 755 /mnt/cache/appdata/Jellyfin/strmwrap/*.sh
```

## 2. Override the container entrypoint

Edit the Jellyfin container template → toggle **Advanced View** → **Extra Parameters**:

```
--entrypoint=/config/strmwrap/install-wrapper.sh
```

Apply. Unraid recreates the container. On start, `install-wrapper.sh` backs up the
real ffmpeg to `ffmpeg.real`, installs the wrapper, then execs Jellyfin normally.

## 3. Verify

```sh
docker exec Jellyfin head -1 /usr/lib/jellyfin-ffmpeg/ffmpeg      # -> #!/bin/sh
docker exec Jellyfin ls -la /usr/lib/jellyfin-ffmpeg/ffmpeg.real  # backup present
docker exec Jellyfin /usr/lib/jellyfin-ffmpeg/ffmpeg -version | head -1
```

Or run the bundled check from a clone on the host:

```sh
scripts/health-check.sh Jellyfin
```

## 4. Prove a .strm resolves

```sh
scripts/probe-strm.sh Jellyfin "/data/tv/Some Show/S01/Some Show - S01E01.strm"
```

Look for `REWRITE strm=... -> url=...` and Chromaprint output (no "Invalid data").

## Rollback

```sh
docker exec Jellyfin mv /usr/lib/jellyfin-ffmpeg/ffmpeg.real /usr/lib/jellyfin-ffmpeg/ffmpeg
# remove the --entrypoint Extra Parameter from the template
docker restart Jellyfin
```

## After a Jellyfin update

The image ships a fresh ffmpeg. `install-wrapper.sh` detects that the binary is a
real ELF again (not the shim) and re-wraps it, refreshing `ffmpeg.real` to the new
version automatically. Verify with `scripts/health-check.sh Jellyfin`.
