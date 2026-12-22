#!/usr/bin/env bash
# Downloads every source tarball in versions.env into a folder and checks its sha256.
# A tarball already present with the right hash is not downloaded again; one with a wrong
# hash is deleted and the script fails.
#
#   bash lib/fetch-sources.sh <dest-dir> [NAME ...]     (NAME = FFMPEG, LIBASS, ...; default all)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../versions.env
source "$here/../versions.env"

ALL_SOURCES=(ZLIB FREETYPE FRIBIDI HARFBUZZ LIBASS EXPAT FONTCONFIG NOOPENH264 FFMPEG)

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

fetch_one() {
  local name="$1" dest="$2"
  local file_var="${name}_FILE" url_var="${name}_URL" sha_var="${name}_SHA256"
  local file="${!file_var:?no ${name}_FILE}" url="${!url_var:?no ${name}_URL}" want="${!sha_var:?no ${name}_SHA256}"
  case "$url" in https://*) ;; *) echo "refusing non-https url for $name: $url" >&2; return 1 ;; esac
  local path="$dest/$file"
  if [ -f "$path" ] && [ "$(sha256_of "$path")" = "$want" ]; then
    echo "ok $file (cached)"
    return 0
  fi
  curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 --retry 3 -o "$path.part" "$url"
  local got
  got="$(sha256_of "$path.part")"
  if [ "$got" != "$want" ]; then
    rm -f "$path.part"
    echo "sha256 mismatch for $file: expected $want, got $got" >&2
    return 1
  fi
  mv "$path.part" "$path"
  echo "ok $file"
}

main() {
  local dest="${1:?usage: fetch-sources.sh <dest-dir> [NAME ...]}"
  shift
  mkdir -p "$dest"
  local names=("$@")
  [ ${#names[@]} -eq 0 ] && names=("${ALL_SOURCES[@]}")
  for n in "${names[@]}"; do fetch_one "$n" "$dest"; done
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
