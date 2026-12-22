#!/usr/bin/env bash
# Copies the FFmpeg build scripts (and nothing else of Studio) into the public build repo's
# working tree, so it can be reviewed, scanned for secrets and committed there.
#
#   bash tools/ffmpeg-lgpl/export-public.sh <path to the public repo working tree>
#
# The public repo holds exactly:
#   tools/ffmpeg-lgpl/**   (no sources/, work/, dist/, out/)
#   scripts/ffmpeg-lgpl/** (build checks + test fixtures)
#   .github/workflows/ffmpeg-lgpl.yml   (from tools/ffmpeg-lgpl/ci/)
#   README.md              (from tools/ffmpeg-lgpl/README.md)
#   LICENSE                (from tools/ffmpeg-lgpl/LICENSE.scripts)
#   .gitignore
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$ROOT/../.." && pwd)"
DEST="${1:?usage: export-public.sh <public repo dir>}"
[ -d "$DEST/.git" ] || { echo "$DEST is not a git working tree" >&2; exit 1; }

# Start from a clean copy of the exported paths, so deleted files disappear there too.
rm -rf "${DEST:?}/tools" "${DEST:?}/scripts" "${DEST:?}/.github"
mkdir -p "$DEST/.github/workflows"
(cd "$REPO" && git ls-files -z -- tools/ffmpeg-lgpl scripts/ffmpeg-lgpl) |
  (cd "$REPO" && xargs -0 tar -cf -) | tar -xf - -C "$DEST"
# Only committed files are exported: commit in Studio first, then export.
rm -rf "$DEST/tools/ffmpeg-lgpl/ci"
cp "$ROOT/ci/ffmpeg-lgpl.yml" "$DEST/.github/workflows/ffmpeg-lgpl.yml"
cp "$ROOT/README.md" "$DEST/README.md"
cp "$ROOT/LICENSE.scripts" "$DEST/LICENSE"
printf '%s\n' 'node_modules/' 'tools/ffmpeg-lgpl/dist/' 'tools/ffmpeg-lgpl/out/' >"$DEST/.gitignore"
echo "exported to $DEST:"
(cd "$DEST" && git status --short)
