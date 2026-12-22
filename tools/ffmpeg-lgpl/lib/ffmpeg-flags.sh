#!/usr/bin/env bash
# FFmpeg configure flags per target, one per line. The single source of truth for what goes
# into the LGPL build; scripts/ffmpeg-lgpl/check-build.ts holds the matching allow-list.
#
#   source lib/ffmpeg-flags.sh && ffmpeg_configure_flags linux-x64
#   bash lib/ffmpeg-flags.sh linux-x64
#
# --disable-autodetect: nothing is picked up from the build machine by accident; every
# library is switched on by name below. Never add --enable-gpl, --enable-nonfree or
# --enable-version3 (the result must stay LGPL-2.1-or-later).

ffmpeg_configure_flags() {
  local target="$1"
  case "$target" in
    win32-x64 | darwin-arm64 | darwin-x64 | linux-x64) ;;
    *)
      echo "ffmpeg_configure_flags: unknown target '$target'" >&2
      return 1
      ;;
  esac

  # Shared by every target. --disable-network: Studio downloads files itself, FFmpeg needs no TLS.
  # No capture/playback devices (Studio renders files only; on Windows the vfwcap device would
  # also import AVICAP32.dll), except lavfi: `-f lavfi -i color=...` makes test and title clips.
  printf '%s\n' \
    --disable-autodetect \
    --enable-static \
    --disable-shared \
    --pkg-config-flags=--static \
    --disable-debug \
    --disable-doc \
    --disable-ffplay \
    --disable-network \
    --disable-indevs \
    --enable-indev=lavfi \
    --disable-outdevs \
    --enable-zlib \
    --enable-libfreetype \
    --enable-libharfbuzz \
    --enable-libfribidi \
    --enable-libass

  case "$target" in
    win32-x64)
      # No system iconv on Windows; captions are UTF-8 ASS, so iconv stays off.
      # Media Foundation is loaded at run time, so ffmpeg.exe still starts on Windows N.
      printf '%s\n' \
        --target-os=mingw32 \
        --arch=x86_64 \
        --cross-prefix=x86_64-w64-mingw32- \
        --enable-w32threads \
        --enable-mediafoundation \
        --extra-ldflags=-static
      ;;
    darwin-arm64 | darwin-x64)
      local arch=arm64
      if [ "$target" = darwin-x64 ]; then arch=x86_64; fi
      # 12.0 = Electron 45's minimum macOS.
      printf '%s\n' \
        --enable-iconv \
        --arch="$arch" \
        --enable-videotoolbox \
        --enable-audiotoolbox \
        "--extra-cflags=-arch $arch -mmacosx-version-min=12.0" \
        "--extra-ldflags=-arch $arch -mmacosx-version-min=12.0"
      # Either arch may be built on either kind of Mac (CI builds both on Intel), so configure
      # never runs test programs; harmless on a native build.
      printf '%s\n' --enable-cross-compile --target-os=darwin
      ;;
    linux-x64)
      # libopenh264 is linked dynamically: the noopenh264 stub ships next to ffmpeg, and the
      # app puts Cisco's binary first via LD_LIBRARY_PATH. build.sh sets RUNPATH=$ORIGIN with
      # patchelf afterwards ($ORIGIN does not survive configure/make/shell quoting).
      # -static-libgcc: no libgcc_s.so.1 dependency (only glibc and the stub stay dynamic).
      printf '%s\n' \
        --enable-iconv \
        --enable-pthreads \
        --enable-libfontconfig \
        --enable-libopenh264 \
        --extra-ldflags=-static-libgcc
      ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  ffmpeg_configure_flags "${1:?usage: ffmpeg-flags.sh <target>}"
fi
