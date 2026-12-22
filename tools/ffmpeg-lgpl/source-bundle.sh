#!/usr/bin/env bash
# Makes out/<release>/source-<release>.tar (plain tar: the upstream tarballs inside are already
# compressed): the complete corresponding source of the LGPL
# binaries. It holds every pinned upstream tarball exactly as downloaded (checked against
# versions.env), these build scripts and the build checks. It is published next to the binaries
# in the same GitHub Release ("equivalent access to the source from the same place").
#
#   bash source-bundle.sh <release>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$ROOT/../.." && pwd)"
RELEASE="${1:?usage: source-bundle.sh <release>}"
SOURCES="${SOURCES:-$ROOT/sources}"
OUT="$ROOT/out/$RELEASE"
NAME="source-$RELEASE"

bash "$ROOT/lib/fetch-sources.sh" "$SOURCES" # verifies every tarball (downloads if missing)
# shellcheck source=versions.env
source "$ROOT/versions.env"
# shellcheck source=lib/fetch-sources.sh
source "$ROOT/lib/fetch-sources.sh"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/$NAME/upstream" "$OUT"
for n in "${ALL_SOURCES[@]}"; do
  f="${n}_FILE"
  cp "$SOURCES/${!f}" "$STAGE/$NAME/upstream/"
done
# The build scripts and checks, without downloaded or built files.
(cd "$REPO" && tar -cf - --exclude='tools/ffmpeg-lgpl/sources' --exclude='tools/ffmpeg-lgpl/work' \
  --exclude='tools/ffmpeg-lgpl/dist' --exclude='tools/ffmpeg-lgpl/out' \
  tools/ffmpeg-lgpl scripts/ffmpeg-lgpl $(ls README.md LICENSE 2>/dev/null)) | tar -xf - -C "$STAGE/$NAME"
cat >"$STAGE/$NAME/README-SOURCE.txt" <<EOF
Complete source for the LGPL FFmpeg binaries of release $RELEASE.

upstream/   the unmodified source tarballs (sha256 values in tools/ffmpeg-lgpl/versions.env)
tools/      the build scripts: put the tarballs in tools/ffmpeg-lgpl/sources/ and run
            bash tools/ffmpeg-lgpl/build.sh <win32-x64|darwin-arm64|darwin-x64|linux-x64>
scripts/    the licence, linkage and caption checks run on every build

No source file is patched.
EOF
(cd "$STAGE" && tar -cf "$OUT/$NAME.tar" "$NAME")
echo "== $OUT/$NAME.tar"
ls -la "$OUT/$NAME.tar"
