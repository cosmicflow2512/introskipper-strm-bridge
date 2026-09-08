# introskipper-strm-bridge

[![CI](https://github.com/cosmicflow2512/introskipper-strm-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/cosmicflow2512/introskipper-strm-bridge/actions/workflows/ci.yml)

**Make Jellyfin's Intro Skipper analyze `.strm` files.**

A tiny, transparent wrapper for `ffmpeg` **and** `ffprobe` on the **official**
`jellyfin/jellyfin` Docker image. It lets the
[Intro Skipper](https://github.com/intro-skipper/intro-skipper) plugin fingerprint
the audio of `.strm`-based libraries (NzbDAV, Xtream, debrid, …) instead of failing
on them — without modifying Jellyfin or the plugin.

## The problem

A `.strm` file is plain text containing a streaming URL:

```
http://192.168.0.20:3000/view/.ids/3/4/.../34f55931-...?downloadKey=...&extension=mkv
```

Two separate things break on `.strm` because both shell out to a tool with the
**path to the file on disk**, and that path points at a text file:

1. **Intro Skipper → `ffmpeg`.** Chromaprint decodes a few hundred bytes of text
   as "audio" and gets nothing:
   ```
   [WRN] IntroSkipper.Services.Entrypoint: Chromaprint returned 0 points for
   "/data/tv/Some Show/S01/Some Show - S01E01.strm"
   ```
2. **Media probing → `ffprobe`.** Probing the text file fails with "Invalid data",
   so the episode gets **no `RunTimeTicks` (duration)**. Intro Skipper then computes
   its analysis window as "25% of an unknown duration" = `-to 0`, i.e. a
   zero-length window — and still returns 0 points, even once ffmpeg is fixed.

So fixing only ffmpeg isn't enough: without a duration, the analysis window is
empty. Both binaries have to be `.strm`-aware. Intro Skipper has no option to
resolve `.strm` URLs
([intro-skipper/intro-skipper#594](https://github.com/intro-skipper/intro-skipper/issues/594)).

## How it works

The wrapper sits in front of the real binary. When an argument is a readable
`.strm` file, it reads the URL out of it and re-invokes the real binary against
that URL (injecting `-protocol_whitelist file,crypto,data,http,https,tcp,tls,unix`
once). Every other call is passed through **byte-for-byte unchanged**.

```
ffmpeg|ffprobe <args> ─► wrapper ─┬─ arg is *.strm (and exists)? ─► real binary (probes the URL)
                                  └─ else                        ─► real binary (unchanged)
```

The **same** script is installed as both `ffmpeg` and `ffprobe`; it derives which
real binary to call from the name it was invoked as (`$0` → `ffmpeg.real` /
`ffprobe.real`).

It also strips a leading `file:` protocol prefix before checking the path, because
Jellyfin/Intro Skipper often call with `file:/data/tv/...strm` rather than the bare
path.

Because normal playback/transcode calls never carry a raw `.strm` path (Jellyfin
resolves the URL itself before invoking ffmpeg for playback), the wrapper only ever
engages during analysis and probing. Playback and transcoding are untouched.

## Requirements & scope

- **Official `jellyfin/jellyfin` image**, container running as root (the default),
  so the entrypoint can replace the binaries. (LinuxServer.io images use
  `custom-cont-init.d` instead — see
  [STRMProbe](https://github.com/cosmicflow2512/STRMProbe) for that pattern.)
- **The bundled jellyfin-ffmpeg must be network-capable.** The official image's
  ffmpeg is built with http/https, so no extra binary is needed. Check with
  `docker exec Jellyfin /usr/lib/jellyfin-ffmpeg/ffmpeg -protocols | grep -E '^\s*https?$'`.
- **Duration still needs a probe.** Wrapping `ffprobe` lets a probing plugin such
  as [JellySTRMprobe](https://github.com/cosmicflow2512/JellySTRMprobe) populate
  `RunTimeTicks` on `.strm` items. Without a duration, Intro Skipper's analysis
  window is empty regardless of the ffmpeg wrapper.
- **Intro Skipper must be the build for your server.** Jellyfin 12.0 targets
  .NET 10 and broke the plugin ABI: a plugin built for 10.11 does not load on
  12.0. Use Intro Skipper 12.0.x on Jellyfin 12.0 (`scripts/health-check.sh`
  compares each installed plugin's `targetAbi` against the running server).
- **Works for series, not movies.** Chromaprint finds intros by comparing recurring
  audio across episodes of a season; a single movie has nothing to compare against.

## Compatibility

The wrapper is plain shell in front of the ffmpeg binaries — no Jellyfin plugin,
no compiled code, so the 12.0 plugin ABI break does not affect it. Verified
against Jellyfin **10.11.x** and **12.0**:

| Assumption | Where it comes from | 12.0 |
| ---------- | ------------------- | ---- |
| Entrypoint is `/jellyfin/jellyfin` | `ENTRYPOINT ["/jellyfin/jellyfin"]` in [`jellyfin-packaging`](https://github.com/jellyfin/jellyfin-packaging) `docker/Dockerfile` | unchanged |
| ffmpeg lives in `/usr/lib/jellyfin-ffmpeg` | `ENV JELLYFIN_FFMPEG="/usr/lib/jellyfin-ffmpeg/ffmpeg"` in the same Dockerfile | unchanged (package is now `jellyfin-ffmpeg8`) |
| Container runs as root | no `USER` directive in the image | unchanged |
| `/bin/sh` is dash (the wrapper is POSIX sh) | base image `debian:trixie-slim` | unchanged |
| Intro Skipper hands ffmpeg the `.strm` path on disk | `"-i", episode.Path` in `IntroSkipper/FFmpeg/FFmpegService.cs`, `Path = item.Path` in `Manager/QueueManager.cs` | unchanged in [Intro Skipper 12.0.2.0](https://github.com/intro-skipper/intro-skipper) — still no `.strm` handling |
| ffprobe is a sibling of ffmpeg | Intro Skipper derives the ffprobe path from the configured ffmpeg path | unchanged; 12.0.2.0 also probes `item.Path` directly for the credits window |
| Analysis window needs `RunTimeTicks` | `duration = TimeSpan.FromTicks(item.RunTimeTicks ?? 0)` in `QueueManager.cs` | unchanged — a probing plugin is still required |

`jellyfin-ffmpeg8` should carry the same http/https support as previous builds;
verify it on your install with the `-protocols` command above.

## Install

Two files go into your persistent Jellyfin `/config`:

```
/config/strmwrap/ffmpeg-wrapper.sh     <- src/ffmpeg-wrapper.sh   (the shared wrapper)
/config/strmwrap/install-wrapper.sh    <- src/install-wrapper.sh  (entrypoint shim)
```

Then override the container entrypoint:

```
--entrypoint=/config/strmwrap/install-wrapper.sh
```

On start, `install-wrapper.sh` (running as root, before Jellyfin) backs up the real
`ffmpeg` and `ffprobe` to `ffmpeg.real` / `ffprobe.real`, installs the wrapper as
both, and execs Jellyfin normally. See
[`examples/unraid-notes.md`](examples/unraid-notes.md) and
[`examples/docker-compose.yml`](examples/docker-compose.yml).

## Verify

```sh
scripts/health-check.sh Jellyfin
scripts/probe-strm.sh   Jellyfin "/data/tv/Some Show/S01/Some Show - S01E01.strm"
```

`health-check.sh` checks that both binaries are wrapped and that a `.real` backup
exists, then reports the server version (read from the anonymous
`/System/Info/Public` endpoint inside the container) and every installed plugin
with its `targetAbi`, warning when one was built for a different Jellyfin major —
the typical breakage right after a 10.11 → 12.0 upgrade. Set `JF_URL` if the
server does not listen on `http://localhost:8096` inside the container.

Then, with `ffprobe` wrapped, confirm a `.strm` yields a duration:

```sh
docker exec Jellyfin /usr/lib/jellyfin-ffmpeg/ffprobe \
  -v error -show_entries format=duration -of default=noprint_wrappers=1 \
  "/data/tv/Some Show/S01/Some Show - S01E01.strm"
# -> duration=1234.567   (instead of "Invalid data found")
```

Run your probing plugin's task to populate durations, then re-run Intro Skipper's
**Detect and Analyze Media Segments**. The "0 points" warnings for `.strm` series
should be gone and the ffmpeg calls should carry real `-to` values, not `-to 0`.

## Configuration (environment variables)

| Variable                | Default                                        | Meaning                                        |
| ----------------------- | ---------------------------------------------- | ---------------------------------------------- |
| `STRMWRAP_REAL`         | *(derived from `$0`: `<name>.real`)*           | override path to the real binary               |
| `STRMWRAP_LOG`          | *(unset)*                                      | set to a path to enable debug logging          |
| `STRMWRAP_WHITELIST`    | `file,crypto,data,http,https,tcp,tls,unix`     | protocol whitelist injected on rewrite         |
| `STRMWRAP_SRC`          | `/config/strmwrap/ffmpeg-wrapper.sh`           | wrapper source the entrypoint installs         |
| `STRMWRAP_FFDIR`        | `/usr/lib/jellyfin-ffmpeg`                     | ffmpeg directory inside the container          |
| `STRMWRAP_TARGETS`      | `ffmpeg ffprobe`                               | which binaries to wrap                         |
| `STRMWRAP_JELLYFIN_BIN` | `/jellyfin/jellyfin`                           | real Jellyfin entrypoint to exec               |

## The full chain (why both binaries)

```
.strm import
   │
   ├─ ffprobe (wrapped) ─► resolves URL ─► reads duration ─► RunTimeTicks set
   │                                                            │
   └─ Intro Skipper ─► ffmpeg (wrapped) ─► resolves URL ─► Chromaprint
                                                            │
                       analysis window = 25% of RunTimeTicks ┘  (real -to, not -to 0)
```

## Bandwidth & load

Chromaprint fingerprints a chunk of each episode (Intro Skipper default: 25% of
runtime, capped at 10 min), pulling **real audio** through your remote source. A
first-time season scan can move several hundred MB to a few GB via NzbDAV/Usenet.
`ffprobe` probing is cheap by comparison (headers only). Best practice: probe
durations first, then run Intro Skipper on the series you actually care about.

## Rollback

```sh
docker exec Jellyfin sh -c '
  mv /usr/lib/jellyfin-ffmpeg/ffmpeg.real  /usr/lib/jellyfin-ffmpeg/ffmpeg
  mv /usr/lib/jellyfin-ffmpeg/ffprobe.real /usr/lib/jellyfin-ffmpeg/ffprobe'
# remove the --entrypoint override, then:
docker restart Jellyfin
```

## Testing

```sh
shellcheck -x src/*.sh scripts/*.sh tests/run.sh
sh tests/run.sh
```

The suite stubs the real binary with a script that echoes its arguments, so it
asserts routing, URL parsing, `file:` handling, ffprobe-style trailing-path args,
and `$0`-based real-binary derivation — without any real ffmpeg/ffprobe and without
root. It also stubs `docker` to cover `health-check.sh`'s server-version and
plugin-`targetAbi` reporting. CI runs ShellCheck and the suite (under dash and
bash) on every push.

## Known limitations

- **Auth-token expiry.** If the `.strm` URL embeds a time-limited token (NzbDAV
  `?downloadKey=…`), analyzing an expired token fails. Re-generate the `.strm`.
- **Movies won't get intro segments** (see scope above).
- **CLI-call assumption.** Works because Intro Skipper and the probe invoke
  ffmpeg/ffprobe as subprocesses. If a future version embeds them as a library,
  this won't apply.
- **`--user`-pinned containers** need write access to the ffmpeg directory for the
  install step; the default root container is simplest.

## Credits

Sibling project to [STRMProbe](https://github.com/cosmicflow2512/STRMProbe) (the
`ffprobe` wrapper for Sonarr/Radarr) and complementary to
[JellySTRMprobe](https://github.com/cosmicflow2512/JellySTRMprobe), which populates
`.strm` durations via Jellyfin's internal probe path.

## License

GPL-3.0. See [LICENSE](LICENSE).
