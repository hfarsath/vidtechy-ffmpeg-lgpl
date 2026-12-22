#!/usr/bin/env bash
# Prints the GitHub Release notes for one release, from the pinned versions in versions.env.
# Usage: release-notes.sh <release> [repo-url]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=versions.env
. "$here/versions.env"
release="${1:?release name, e.g. lgpl-n9.1-r1}"
repo="${2:-https://github.com/hfarsath/vidtechy-ffmpeg-lgpl}"
cisco_version="$(basename "$CISCO_OPENH264_URL" | sed -E 's/^libopenh264-([0-9.]+)-.*/\1/')"

cat <<EOF
FFmpeg ${FFMPEG_VERSION} and ffprobe for VidTechy Studio, built under LGPL-2.1-or-later. Targets: win32-x64, darwin-arm64, darwin-x64, linux-x64.

## Licence

- FFmpeg is built with \`--disable-autodetect\` and no \`--enable-gpl\`, \`--enable-version3\` or \`--enable-nonfree\`. The full configure line for each target is in \`buildconf-<target>.txt\`.
- Each \`<target>.LICENSE\` lists every component in that binary, with its licence and the full licence text.
- Complete corresponding source: [source-${release}.tar](${repo}/releases/download/${release}/source-${release}.tar). It holds the upstream tarballs and the build scripts that made these binaries.
- The build scripts are in this repository, under LGPL-2.1-or-later.

## Components

| Component | Version | Licence |
|---|---|---|
| FFmpeg | ${FFMPEG_VERSION} | LGPL-2.1-or-later |
| libass | ${LIBASS_VERSION} | ISC |
| HarfBuzz | ${HARFBUZZ_VERSION} | MIT ("Old MIT") |
| FriBidi | ${FRIBIDI_VERSION} | LGPL-2.1-or-later |
| FreeType | ${FREETYPE_VERSION} | FreeType License (FTL) |
| zlib | ${ZLIB_VERSION} | zlib |
| fontconfig (linux-x64 only) | ${FONTCONFIG_VERSION} | MIT-style |
| expat (linux-x64 only) | ${EXPAT_VERSION} | MIT |
| noopenh264 stub (linux-x64 only) | ${NOOPENH264_VERSION} | LGPL-2.1-or-later (stub code), BSD-2-Clause (headers) |

## H.264 and AAC

- Windows uses the system Media Foundation encoder (\`h264_mf\`). Windows N/KN editions need the Media Feature Pack.
- macOS uses VideoToolbox (\`h264_videotoolbox\`).
- AAC is FFmpeg's native encoder on all targets.
- Linux: \`libopenh264-stub-linux-x64.so.gz\` is a stand-in \`${OPENH264_SONAME}\` that cannot encode. With the user's consent, the app replaces it at run time with Cisco's binary (OpenH264 ${cisco_version}), downloaded straight from Cisco. That binary is not part of this release.

OpenH264 Video Codec provided by Cisco Systems, Inc.

## Checking the files

\`SHA256SUMS\` lists every asset. \`SHA256SUMS-<target>\` also lists the unpacked binaries.
EOF
