#!/usr/bin/env bash
# Builds LGPL FFmpeg + ffprobe for one target into dist/<target>/.
#
#   bash build.sh <win32-x64|darwin-arm64|darwin-x64|linux-x64> [--jobs N] [--clean]
#
# win32-x64 and linux-x64 build on Linux (WSL or a container); darwin-* build on macOS.
# Sources are downloaded once into sources/ and checked against versions.env.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:?usage: build.sh <target> [--jobs N] [--clean]}"
shift
JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
CLEAN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs) JOBS="$2"; shift 2 ;;
    --clean) CLEAN=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# shellcheck source=versions.env
source "$ROOT/versions.env"
# shellcheck source=lib/ffmpeg-flags.sh
source "$ROOT/lib/ffmpeg-flags.sh"
# shellcheck source=lib/deps.sh
source "$ROOT/lib/deps.sh"

SOURCES="${SOURCES:-$ROOT/sources}"
WORK="$ROOT/work/$TARGET"
PREFIX="$WORK/prefix"
DIST="$ROOT/dist/$TARGET"
[ "$CLEAN" = 1 ] && rm -rf "$WORK"
mkdir -p "$WORK" "$PREFIX/lib/pkgconfig" "$DIST"

ffmpeg_configure_flags "$TARGET" >/dev/null # fails early on an unknown target
bash "$ROOT/lib/fetch-sources.sh" "$SOURCES"

setup_target
echo "== $TARGET: deps into $PREFIX (jobs $JOBS)"
build_all_deps

echo "== $TARGET: ffmpeg $FFMPEG_VERSION"
src="$(unpack FFMPEG)"
flags=() # no mapfile: macOS ships bash 3.2
while IFS= read -r f; do flags+=("$f"); done < <(ffmpeg_configure_flags "$TARGET")
(
  cd "$src"
  # CC/CFLAGS come from setup_target; FFmpeg takes them via its own options, not the env.
  cc_args=()
  if [ "$TARGET" != win32-x64 ]; then cc_args=(--cc="${CC%% *}" --cxx="${CXX%% *}"); fi
  # Plain pkg-config with PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig (set by setup_target), so only
  # our static libraries are found, also when cross-compiling.
  ./configure --prefix="$PREFIX" --pkg-config=pkg-config ${cc_args[@]+"${cc_args[@]}"} \
    --extra-cflags="-I$PREFIX/include" --extra-ldflags="-L$PREFIX/lib" \
    "${flags[@]}" || { tail -50 ffbuild/config.log; exit 1; }
  make -j "$JOBS"
)

exe=""
[ "$TARGET" = win32-x64 ] && exe=".exe"
rm -rf "${DIST:?}"/*
install -m 755 "$src/ffmpeg$exe" "$src/ffprobe$exe" "$DIST/"
# The configure line as `ffmpeg -buildconf` prints it, for the notice (the Windows build can't
# be run on the Linux build machine).
sed -n 's/^#define FFMPEG_CONFIGURATION "\(.*\)"$/\1/p' "$src/config.h" | sed 's/\\"/"/g' >"$DIST/buildconf.txt"
[ -s "$DIST/buildconf.txt" ] || { echo "could not read FFMPEG_CONFIGURATION from config.h" >&2; exit 1; }
"$STRIP" "$DIST/ffmpeg$exe" "$DIST/ffprobe$exe"
if [ "$TARGET" = linux-x64 ]; then
  # RUNPATH (not RPATH) = $ORIGIN: the stub next to ffmpeg is found, and LD_LIBRARY_PATH (the
  # user's Cisco download) still wins over it.
  patchelf --set-rpath '$ORIGIN' "$DIST/ffmpeg" "$DIST/ffprobe"
  # The stub under its soname; Studio's Cisco download replaces it via LD_LIBRARY_PATH.
  install -m 755 "$PREFIX/lib/$(readlink "$PREFIX/lib/$OPENH264_SONAME" || echo "$OPENH264_SONAME")" "$DIST/$OPENH264_SONAME"
  "$STRIP" "$DIST/$OPENH264_SONAME"
fi
echo "== done: $DIST"
ls -la "$DIST"
