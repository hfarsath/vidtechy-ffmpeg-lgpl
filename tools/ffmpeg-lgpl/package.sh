#!/usr/bin/env bash
# Turns dist/<target>/ into the release assets that scripts/fetch-ffmpeg.ts downloads.
#
#   bash package.sh <target> <release>      e.g. bash package.sh linux-x64 lgpl-n9.1-r1
#
# Writes to out/<release>/:
#   ffmpeg-<target>.gz, ffprobe-<target>.gz   gzip -n -9 (reproducible bytes)
#   <target>.LICENSE                          notice/NOTICE.md.in filled in + full licence texts,
#                                             taken from the pinned source tarballs themselves
#   buildconf-<target>.txt                    FFmpeg's configure line for this build
#   libopenh264-stub-<target>.so.gz           linux only: the noopenh264 stub
#   SHA256SUMS-<target>                       sha256 of every asset, plus of the unpacked files
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:?usage: package.sh <target> <release>}"
RELEASE="${2:?usage: package.sh <target> <release>}"
REPO_URL="${REPO_URL:-https://github.com/hfarsath/vidtechy-ffmpeg-lgpl}"
# shellcheck source=versions.env
source "$ROOT/versions.env"

DIST="$ROOT/dist/$TARGET"
OUT="$ROOT/out/$RELEASE"
SOURCES="${SOURCES:-$ROOT/sources}"
exe=""
[ "$TARGET" = win32-x64 ] && exe=".exe"
for f in "ffmpeg$exe" "ffprobe$exe" buildconf.txt; do
  [ -f "$DIST/$f" ] || { echo "missing $DIST/$f (run build.sh $TARGET first)" >&2; exit 1; }
done
mkdir -p "$OUT"

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# --- binaries ---------------------------------------------------------------------------
gzip -n -9 -c "$DIST/ffmpeg$exe" >"$OUT/ffmpeg-$TARGET.gz"
gzip -n -9 -c "$DIST/ffprobe$exe" >"$OUT/ffprobe-$TARGET.gz"
cp "$DIST/buildconf.txt" "$OUT/buildconf-$TARGET.txt"
assets=("ffmpeg-$TARGET.gz" "ffprobe-$TARGET.gz" "buildconf-$TARGET.txt" "$TARGET.LICENSE")
unpacked=("ffmpeg$exe" "ffprobe$exe")
if [ "$TARGET" = linux-x64 ]; then
  gzip -n -9 -c "$DIST/$OPENH264_SONAME" >"$OUT/libopenh264-stub-$TARGET.so.gz"
  assets+=("libopenh264-stub-$TARGET.so.gz")
  unpacked+=("$OPENH264_SONAME")
fi

# --- licence notice ---------------------------------------------------------------------
# name|VERSION var|licence|file inside the tarball (relative to its top folder)
LIBS=(
  "FFmpeg|FFMPEG|LGPL-2.1-or-later|COPYING.LGPLv2.1"
  "libass|LIBASS|ISC|COPYING"
  "HarfBuzz|HARFBUZZ|MIT (Old MIT)|COPYING"
  "FriBidi|FRIBIDI|LGPL-2.1-or-later|COPYING"
  "FreeType|FREETYPE|FreeType License (FTL)|docs/FTL.TXT"
  "zlib|ZLIB|zlib|LICENSE"
)
if [ "$TARGET" = linux-x64 ]; then
  LIBS+=(
    "fontconfig|FONTCONFIG|MIT-style (fontconfig)|COPYING"
    "expat|EXPAT|MIT|COPYING"
    "noopenh264 (stub, separate libopenh264.so.8)|NOOPENH264|LGPL-2.1-or-later (stub code), BSD-2-Clause (OpenH264 API headers)|COPYING.LGPL-2.1+"
    "OpenH264 API headers (in noopenh264)|NOOPENH264|BSD-2-Clause|COPYING.LICENSE"
  )
fi
case "$TARGET" in
  win32-x64) os_libs="Windows system libraries (Media Foundation, DirectWrite)" ;;
  darwin-*) os_libs="macOS system frameworks (VideoToolbox, AudioToolbox, CoreText)" ;;
  linux-x64) os_libs="glibc (system C library)" ;;
esac

table=""
for l in "${LIBS[@]}"; do
  IFS='|' read -r name var lic _ <<<"$l"
  v="${var}_VERSION"
  table+="| $name | ${!v} | $lic |"$'\n'
done
table+="| $os_libs | system | used as system libraries, not distributed |"

openh264_section=""
if [ "$TARGET" = linux-x64 ]; then
  openh264_section=$'\n'"## H.264 encoding on Linux (OpenH264)

\`libopenh264.so.8\` next to \`ffmpeg\` is the noopenh264 stub: it can't encode. H.264 export on
Linux uses Cisco's OpenH264 binary, which VidTechy Studio downloads from Cisco
(\`$CISCO_OPENH264_URL\`) only after you agree to Cisco's licence, and which you can turn off.
OpenH264 Video Codec provided by Cisco Systems, Inc.
"
fi

# extract_text <VAR> <path inside tarball>
extract_text() {
  local file_var="${1}_FILE"
  local tarball="$SOURCES/${!file_var}"
  local top
  top="$(tar -tf "$tarball" 2>/dev/null | head -1 | cut -d/ -f1 || true)" # tar gets SIGPIPE from head
  [ -n "$top" ] || { echo "cannot list $tarball" >&2; return 1; }
  tar -xOf "$tarball" "$top/$2"
}

notice="$OUT/$TARGET.LICENSE"
configuration="$(cat "$DIST/buildconf.txt")"
# FTL credit year: the "Copyright (C) 2006-<year>" line of the FreeType release's README.
freetype_year="$(extract_text FREETYPE README | grep -oE 'Copyright \(C\) [0-9]{4}-[0-9]{4}' | head -1 | grep -oE '[0-9]{4}$' || true)"
[ -n "$freetype_year" ] || { echo "no copyright year in FreeType README" >&2; exit 1; }
# Values go through the environment: BSD awk (macOS) rejects newlines in -v values.
N_TARGET="$TARGET" N_RELEASE="$RELEASE" N_FFV="$FFMPEG_VERSION" \
  N_SRC="$REPO_URL/releases/download/$RELEASE/source-$RELEASE.tar" N_REPO="$REPO_URL" \
  N_CONF="$configuration" N_LIBS="$table" N_FTY="$freetype_year" N_OH="$openh264_section" \
  awk '
  {
    gsub(/@TARGET@/, ENVIRON["N_TARGET"]); gsub(/@RELEASE@/, ENVIRON["N_RELEASE"])
    gsub(/@FFMPEG_VERSION@/, ENVIRON["N_FFV"]); gsub(/@SOURCE_URL@/, ENVIRON["N_SRC"])
    gsub(/@REPO_URL@/, ENVIRON["N_REPO"]); gsub(/@FREETYPE_YEAR@/, ENVIRON["N_FTY"])
    if ($0 == "@CONFIGURATION@") { print ENVIRON["N_CONF"]; next }
    if ($0 == "@LIBRARIES@") { print ENVIRON["N_LIBS"]; next }
    if ($0 == "@OPENH264_SECTION@") { print ENVIRON["N_OH"]; next }
    print
  }' "$ROOT/notice/NOTICE.md.in" >"$notice"

for l in "${LIBS[@]}"; do
  IFS='|' read -r name var _ path <<<"$l"
  v="${var}_VERSION"
  {
    printf '\n\n================================================================================\n'
    printf '%s %s: %s\n' "$name" "${!v}" "$path"
    printf '================================================================================\n\n'
    extract_text "$var" "$path"
  } >>"$notice"
done

# --- checksums --------------------------------------------------------------------------
{
  for a in "${assets[@]}"; do printf '%s  %s\n' "$(sha256_of "$OUT/$a")" "$a"; done
  for u in "${unpacked[@]}"; do printf '%s  unpacked/%s\n' "$(sha256_of "$DIST/$u")" "$u"; done
} >"$OUT/SHA256SUMS-$TARGET"
echo "== packaged $TARGET into $OUT"
cat "$OUT/SHA256SUMS-$TARGET"
