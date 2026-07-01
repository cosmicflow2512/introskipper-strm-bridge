# introskipper-strm-bridge

**Make Jellyfin's Intro Skipper analyze `.strm` files.**

A tiny, transparent `ffmpeg` wrapper for the **official** `jellyfin/jellyfin`
Docker image. It lets the [Intro Skipper](https://github.com/intro-skipper/intro-skipper)
plugin fingerprint the audio of `.strm`-based libraries (NzbDAV, Xtream, debrid,
…) instead of failing on them — without modifying Jellyfin or the plugin.

## The problem

A `.strm` file is plain text containing a streaming URL:

```
http://192.168.0.20:3000/view/.ids/3/4/.../34f55931-...?downloadKey=...&extension=mkv
```

Intro Skipper analyzes audio with Chromaprint. To do that it shells out to
`ffmpeg` with the **path to the file on disk**. For a `.strm` that path points at
a text file, so ffmpeg decodes a few hundred bytes of text as "audio" and
Chromaprint gets nothing:

```
[WRN] IntroSkipper.Services.Entrypoint: Chromaprint returned 0 points for
"/data/tv/Some Show/S01/Some Show - S01E01.strm"
```

Intro Skipper has no option to resolve `.strm` URLs
([intro-skipper/intro-skipper#594](https://github.com/intro-skipper/intro-skipper/issues/594)).

## How it works

The wrapper sits in front of ffmpeg. When an argument is a readable `.strm`
file, it reads the URL out of it and re-invokes the real ffmpeg against that URL
(injecting `-protocol_whitelist file,crypto,data,http,https,tcp,tls,unix` once).
Every other call is passed through **byte-for-byte unchanged**.

```
ffmpeg <args> ──► ffmpeg-wrapper.sh ──┬─ arg is *.strm (and exists)? ─► ffmpeg.real  (probes the URL)
                                      └─ else                        ─► ffmpeg.real  (unchanged)
```

Because normal playback/transcode calls never carry a raw `.strm` path (Jellyfin
resolves the URL itself before invoking ffmpeg for playback), the wrapper only
ever engages during analysis. Playback and transcoding are untouched.

## Requirements & scope

- **Official `jellyfin/jellyfin` image.** The entrypoint approach here is for the
  official image. (LinuxServer.io images use `custom-cont-init.d` instead — see
  [STRMProbe](https://github.com/cosmicflow2512/STRMProbe) for that pattern.)
- **The bundled jellyfin-ffmpeg must be network-capable.** Check with
  `docker exec Jellyfin /usr/lib/jellyfin-ffmpeg/ffmpeg -protocols | grep -E '^\s*https?$'`.
  The official image's ffmpeg is built with http/https, so no extra binary is needed.
- **Works for series, not movies.** Chromaprint finds intros by comparing
  recurring audio across episodes of a season. A single movie has nothing to
  compare against, so movie intros/credits won't be detected this way.
- **Container should run as root** (default for the official image), so the
  entrypoint can replace the ffmpeg binary. See notes for the `--user` case.

## Install

Two files go into your persistent Jellyfin `/config`:

```
/config/strmwrap/ffmpeg-wrapper.sh     <- src/ffmpeg-wrapper.sh
/config/strmwrap/install-wrapper.sh    <- src/install-wrapper.sh
```

Then override the container entrypoint:

```
--entrypoint=/config/strmwrap/install-wrapper.sh
```

On start, `install-wrapper.sh` (running as root, before Jellyfin) backs up the
real ffmpeg to `ffmpeg.real`, drops the wrapper in place, and execs Jellyfin
normally. See [`examples/unraid-notes.md`](examples/unraid-notes.md) and
[`examples/docker-compose.yml`](examples/docker-compose.yml) for concrete wiring.

## Verify

```sh
scripts/health-check.sh Jellyfin
scripts/probe-strm.sh   Jellyfin "/data/tv/Some Show/S01/Some Show - S01E01.strm"
```

The probe should log `REWRITE strm=... -> url=...` and produce Chromaprint output
instead of an "Invalid data" error. Then re-enable Intro Skipper's analysis and
run **Detect and Analyze Media Segments** — the "0 points" warnings for `.strm`
series should be gone.

## Configuration (environment variables)

| Variable                 | Default                                        | Meaning                                     |
| ------------------------ | ---------------------------------------------- | ------------------------------------------- |
| `STRMWRAP_REAL`          | `/usr/lib/jellyfin-ffmpeg/ffmpeg.real`         | path to the original ffmpeg                 |
| `STRMWRAP_LOG`           | *(unset)*                                      | set to a path to enable debug logging       |
| `STRMWRAP_WHITELIST`     | `file,crypto,data,http,https,tcp,tls,unix`     | protocol whitelist injected on rewrite      |
| `STRMWRAP_SRC`           | `/config/strmwrap/ffmpeg-wrapper.sh`           | wrapper source the entrypoint installs      |
| `STRMWRAP_FFDIR`         | `/usr/lib/jellyfin-ffmpeg`                     | ffmpeg directory inside the container       |
| `STRMWRAP_JELLYFIN_BIN`  | `/jellyfin/jellyfin`                           | real Jellyfin entrypoint to exec            |

## Bandwidth & load

Chromaprint fingerprints a chunk of each episode (Intro Skipper default: 25% of
runtime, capped at 10 min). Unlike metadata probing, this pulls **real audio**
through your remote source. A first-time season scan can move several hundred MB
to a few GB via NzbDAV/Usenet. Best practice: scan seasons on demand, let the
results cache, and avoid forced full re-analysis.

## Rollback

```sh
docker exec Jellyfin mv /usr/lib/jellyfin-ffmpeg/ffmpeg.real /usr/lib/jellyfin-ffmpeg/ffmpeg
# remove the --entrypoint override
docker restart Jellyfin
```

## Testing

```sh
shellcheck -x src/*.sh scripts/*.sh tests/run.sh
sh tests/run.sh
```

The suite stubs the real ffmpeg with a script that echoes its arguments, so it
asserts routing, URL parsing and option injection without any real ffmpeg and
without root.

## Known limitations

- **Auth-token expiry.** If the `.strm` URL embeds a time-limited token (NzbDAV
  `?downloadKey=…`), analyzing an expired token fails. Re-generate the `.strm`.
- **Movies won't get segments** (see scope above).
- **CLI-call assumption.** Works because Intro Skipper invokes ffmpeg as a
  subprocess. If a future version embeds ffmpeg as a library, this won't apply.
- **`--user`-pinned containers** need write access to the ffmpeg directory for the
  install step; the default root container is simplest.

## Credits

Sibling project to [STRMProbe](https://github.com/cosmicflow2512/STRMProbe) (the
`ffprobe` equivalent for Sonarr/Radarr) and inspired by
[JellySTRMprobe](https://github.com/firestaerter3/JellySTRMprobe).

## License

GPL-3.0. See [LICENSE](LICENSE).
