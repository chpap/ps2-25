#!/usr/bin/env bash
#
# Convert binary ROM images to text for $readmemh, one 16-bit word per line.
#
#   bash scripts/rom_to_mem.sh             every ROM in roms/
#   bash scripts/rom_to_mem.sh FILE...     only these files
#
# Writes FILE.mem next to each FILE. The byte at the even address is the low half
# of the word. boards/nexys_a7_top.sv names the .mem file it uses: add that to the
# Vivado project as a memory file.
#
# The images in roms/ are copyrighted by IBM, and so are the .mem files made from
# them. roms/ is in .gitignore: do not commit either.
#
set -euo pipefail

if [ $# -eq 0 ]; then
    ROMS=$(cd "$(dirname "$0")/.." && pwd)/roms
    shopt -s nullglob
    set -- "$ROMS"/*.zm[0-9][0-9]
    if [ $# -eq 0 ]; then
        echo "No ROMs in $ROMS. Run scripts/download_roms.sh first." >&2
        exit 1
    fi
fi

for file in "$@"; do
    # Bytes, not words, so that the byte order of this computer does not matter
    od -An -v -tx1 -w2 "$file" | awk '{ print $2 $1 }' > "$file.mem"
    echo "converted  $file.mem"
done
