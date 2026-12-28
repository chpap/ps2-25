#!/usr/bin/env bash
#
# Download the IBM PS/2 Model 25 286 system ROM into roms/.
#
#   bash scripts/download_roms.sh
#
# The system board has one ROM, ZM46, of 128 KB: POST, BIOS and BASIC. It is the
# same as in the Model 30 286.
#
#   27f4092.zm46   08/25/88
#   33f5381.zm46   06/28/89
#
# The images come from the 86Box project's ROM set, at a fixed commit. Files that
# are already in roms/ and correct are not downloaded again.
#
# The ROMs are copyrighted by IBM. roms/ is in .gitignore: do not commit them.
#
# Needs curl, and sha256sum or shasum.
#
set -euo pipefail

BASE_URL=https://raw.githubusercontent.com/86Box/roms/62ec4d09156e819f365ce5fd61e17bacf877a12e/machines/ibmps2_m30_286
ROMS=$(cd "$(dirname "$0")/.." && pwd)/roms

# File in roms/, SHA-256, source image
CHIPS="
27f4092.zm46 b8d5d00197e67f33b3fcea866af74cfb3aa9feca857e42a2422cb99017d41cf3 27F4092.BIN
33f5381.zm46 0996ceabe56fe3c7ae2d39e31c1b2172832feb2c45a17ba5f09f83b1a3b1452f 33f5381a.bin
"

if command -v sha256sum > /dev/null; then
    sha256() { sha256sum < "$1" | cut -d ' ' -f 1; }
else
    sha256() { shasum -a 256 < "$1" | cut -d ' ' -f 1; }
fi

mkdir -p "$ROMS"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

while read -r name sum source; do
    [ -n "$name" ] || continue

    if [ -f "$ROMS/$name" ] && [ "$(sha256 "$ROMS/$name")" = "$sum" ]; then
        echo "ok          $name"
        continue
    fi

    # Check the file before it goes into roms/, so a bad one never gets there
    curl -fsSL --retry 3 -o "$TMP/$name" "$BASE_URL/$source"
    if [ "$(sha256 "$TMP/$name")" != "$sum" ]; then
        echo "FAIL: wrong checksum for $name from $BASE_URL/$source" >&2
        exit 1
    fi
    mv "$TMP/$name" "$ROMS/$name"
    echo "downloaded  $name"
done <<< "$CHIPS"
