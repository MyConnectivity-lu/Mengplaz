#!/usr/bin/env bash
# Download the libpostal model data used by @library("postal").
#
#   ./scripts/download-postal-data.sh [target-dir]
#
# The target directory defaults to $GREYCAT_POSTAL_DATA_DIR, then to
# ./files/postal-data. Point GREYCAT_POSTAL_DATA_DIR at it in .env afterwards.
#
# ~1.4 GB downloaded, ~3 GB extracted. Safe to re-run: an archive whose
# extracted directory is already present is skipped, and interrupted
# downloads resume.
#
# Every archive is verified against a pinned sha256 before it is extracted, and
# the tar listing is checked to contain only paths under the archive's expected
# top-level directories - a tar that would write outside them (Zip Slip) is
# refused. To re-pin after a version bump, download once and run:
#
#   curl -fsSL "$BASE_URL/<version>/<archive>" | shasum -a 256
set -euo pipefail

BASE_URL="https://public-read-libpostal-data.s3.amazonaws.com"

# archive|version|skip marker|allowed top-level directories|sha256 of the archive.
# The marker is the directory whose presence means "already extracted"; libpostal_data
# legitimately ships three top-level directories, so the allowed list is per archive.
ARCHIVES=(
  "libpostal_data.tar.gz|v1.1.0|transliteration|transliteration,numex,address_expansions|f107e5139831cbac79d66ca231d7a2e2f657401e9149da81ab87bb8f7cfb32f9"
  "language_classifier.tar.gz|v1.1.0|language_classifier|language_classifier|16a6ecb6d37e7e25d8fe514255666852ab9dbd4d9cc762f64cf1e15b4369a277"
  "parser.tar.gz|v1.2.0|address_parser|address_parser|8d6379aafae2277e2aef75978b7fcb45d10841d8012a5e44288b93bb9c439e6a"
)

target="${1:-${GREYCAT_POSTAL_DATA_DIR:-./files/postal-data}}"

for cmd in curl tar shasum; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "error: '$cmd' is required" >&2; exit 1; }
done

# Zip Slip guard: no entry may traverse with '..', be absolute, or live outside
# the archive's expected top-level directories.
verify_archive_listing() {
  local archive="$1" allowed="$2"
  local listing
  listing="$(tar -tzf "$archive" | sed 's|^\./||' | grep -v '^$')"
  if [ -z "$listing" ]; then
    echo "error: $archive lists no entries - refusing to extract" >&2
    return 1
  fi
  if printf '%s\n' "$listing" | grep -qE '(^|/)\.\.(/|$)'; then
    echo "error: $archive contains '..' path segments - refusing to extract" >&2
    return 1
  fi
  if printf '%s\n' "$listing" | grep -q '^/'; then
    echo "error: $archive contains absolute paths - refusing to extract" >&2
    return 1
  fi
  local top
  for top in $(printf '%s\n' "$listing" | cut -d/ -f1 | sort -u); do
    case ",$allowed," in
      *",$top,"*) ;;
      *) echo "error: $archive contains unexpected top-level '$top' - refusing to extract" >&2; return 1 ;;
    esac
  done
}

mkdir -p "$target"
cd "$target"
target_abs="$(pwd)"

for entry in "${ARCHIVES[@]}"; do
  IFS='|' read -r archive version marker allowed sha256 <<<"$entry"

  if [ -d "$marker" ]; then
    echo "== $archive already extracted ($marker/), skipping"
    continue
  fi

  echo "== downloading $archive ($version)"
  curl -fSL --retry 3 --retry-delay 2 -C - "$BASE_URL/$version/$archive" -o "$archive"

  echo "== verifying $archive"
  if ! echo "$sha256  $archive" | shasum -a 256 -c -; then
    rm -f "$archive"
    echo "error: $archive does not match the pinned sha256 - refusing to extract" >&2
    exit 1
  fi
  if ! verify_archive_listing "$archive" "$allowed"; then
    rm -f "$archive"
    exit 1
  fi

  echo "== extracting $archive"
  tar -xzf "$archive"
  rm -f "$archive"
done

echo
echo "libpostal data ready in $target_abs"
echo "Add this to your .env (or export it):"
echo
echo "    GREYCAT_POSTAL_DATA_DIR=\"$target\""
