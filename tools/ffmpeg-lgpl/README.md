# LGPL FFmpeg builds for VidTechy Studio

Build scripts for the `ffmpeg` and `ffprobe` binaries that VidTechy Studio bundles. The binaries
are FFmpeg under the **GNU Lesser General Public License 2.1 or later**. Nothing GPL or nonfree
is included, and every build is checked for that.

| Target                       | Built on                                 | H.264 encoder                                             | Caption fonts via |
| ---------------------------- | ---------------------------------------- | --------------------------------------------------------- | ----------------- |
| `win32-x64`                  | Linux, MinGW-w64 cross build             | `h264_mf` (Windows Media Foundation)                      | DirectWrite       |
| `darwin-arm64`, `darwin-x64` | macOS (x64 cross-built on Apple Silicon) | `h264_videotoolbox`                                       | CoreText          |
| `linux-x64`                  | AlmaLinux 8 (glibc 2.28)                 | `libopenh264` with Cisco's binary, downloaded by the user | fontconfig        |

AAC uses FFmpeg's native encoder everywhere. Captions use libass with HarfBuzz and FriBidi, so
Indian scripts (Tamil, Hindi and others) are shaped correctly.

## Layout

```
tools/ffmpeg-lgpl/
  versions.env          pinned source versions, URLs and sha256 (the only place versions live)
  build.sh <target>     download + verify sources, build the static libraries, build FFmpeg
  lib/ffmpeg-flags.sh   FFmpeg configure flags per target (--disable-autodetect + an explicit list)
  lib/deps.sh           zlib, FreeType, FriBidi, HarfBuzz, libass (+ expat, fontconfig, noopenh264 on Linux)
  package.sh            release assets: ffmpeg-<target>.gz, ffprobe-<target>.gz, <target>.LICENSE, ...
  source-bundle.sh      source-<release>.tar: every upstream tarball + these scripts
  notice/NOTICE.md.in   the licence notice shipped as <target>.LICENSE
  ci/ffmpeg-lgpl.yml    the GitHub Actions workflow
scripts/ffmpeg-lgpl/
  check-build.ts        rejects GPL/nonfree flags, a GPL licence banner, GPL encoders, non-system libraries
  caption-test.ts       Tamil + Hindi caption shaping test and H.264/AAC encode test
```

## Building

Release binaries are built only by the GitHub Actions workflow (`ci/ffmpeg-lgpl.yml`):
a manual run builds and checks all four targets; pushing a tag `lgpl-*` also creates a
**draft** release with the binaries, the notices and the complete source (`source-<tag>.tar`).

To build by hand, install a C/C++ compiler, make, meson, ninja, nasm and pkg-config (Linux also
gperf and patchelf; the Windows build needs the MinGW-w64 cross compilers), then:

```
bash tools/ffmpeg-lgpl/build.sh linux-x64      # or win32-x64 (on Linux), darwin-arm64, darwin-x64 (on macOS)
npx tsx scripts/ffmpeg-lgpl/check-build.ts --dir tools/ffmpeg-lgpl/dist/linux-x64 --target linux-x64 --linkage
```

The result is in `tools/ffmpeg-lgpl/dist/<target>/`. To use your own build in VidTechy Studio,
replace `ffmpeg` and `ffprobe` in the app's `resources/bin` folder.

## H.264 on Linux

`libopenh264.so.8` shipped next to `ffmpeg` is the [noopenh264](https://gitlab.com/freedesktop-sdk/noopenh264)
stub and can't encode. VidTechy Studio downloads Cisco's own OpenH264 binary from
`ciscobinary.openh264.org` (pinned by sha256 in `versions.env`) only after the user agrees to
Cisco's licence, and loads it with `LD_LIBRARY_PATH`. Cisco's binary is never redistributed here.
OpenH264 Video Codec provided by Cisco Systems, Inc.

## Licences

The binaries: see `<target>.LICENSE` in each release (FFmpeg and FriBidi LGPL-2.1-or-later,
libass ISC, HarfBuzz MIT, FreeType FTL, zlib, fontconfig and expat MIT-style, noopenh264
LGPL-2.1-or-later/BSD-2-Clause). The test fonts in `scripts/ffmpeg-lgpl/fixtures/fonts` are
under the SIL Open Font License 1.1. The scripts in this repository: see `LICENSE`.
