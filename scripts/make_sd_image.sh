#!/usr/bin/env bash
#
# Put one or two diskette images into an image for the SD card of the Nexys A7.
#
#   bash scripts/make_sd_image.sh A.img             a diskette in drive A
#   bash scripts/make_sd_image.sh A.img B.img       and one in drive B
#   bash scripts/make_sd_image.sh -r A.img B.img    both write-protected
#   bash scripts/make_sd_image.sh -o FILE ...       write FILE instead of sd.img
#
# The diskette images are plain copies of all the sectors, of 720 KB or 1.44 MB. They
# are often called .img, .ima or .dsk. Put SW[0] of the board up to have a drive B.
#
# Then write sd.img over the whole SD card, not into a file on it. ALL THAT IS ON THE CARD
# IS LOST. Balena Etcher and Raspberry Pi Imager do it on any system. On Linux, with the
# card's own name in place of sdX (lsblk lists them):
#
#   sudo dd if=sd.img of=/dev/sdX bs=1M conv=fsync
#
# Windows and macOS say afterwards that they cannot read the card: do not let them format
# it. The machine writes to the diskettes on the card. To get diskette A back from it (or B,
# with skip=6144), give count the number of sectors: 1440 or 2880.
#
#   sudo dd if=/dev/sdX of=A.img bs=512 skip=2048 count=2880
#
# boards/sd_diskette.sv describes what is on the card.
#
set -euo pipefail

OUT=sd.img
FLAGS=1                     # bit 0: there is a diskette, bit 1: write-protected
FIRST_BLOCK=(2048 6144)     # of drives A and B
BLOCKS=10240

usage() { echo "usage: bash scripts/make_sd_image.sh [-r] [-o FILE] A.img [B.img]" >&2; exit 2; }

while getopts "ro:" option; do
    case $option in
        r) FLAGS=3 ;;
        o) OUT=$OPTARG ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))
if [ $# -lt 1 ] || [ $# -gt 2 ]; then usage; fi

# One byte for each argument
bytes() { for value; do printf "\\x$(printf %02x "$value")"; done; }

# Tracks, sides and sectors on a track, for each diskette, before anything is written
geometry=()
for image; do
    if [ ! -f "$image" ]; then echo "$image does not exist" >&2; exit 1; fi
    if [ "$image" -ef "$OUT" ]; then echo "$image would be overwritten: use -o" >&2; exit 1; fi
    size=$(($(wc -c < "$image")))
    case $size in
        737280)  geometry+=("80 2 9") ;;
        1474560) geometry+=("80 2 18") ;;
        *) echo "$image has $size bytes. It must be a plain image of 737280 (720 KB)" \
                "or 1474560 (1.44 MB)" >&2
           exit 1 ;;
    esac
done

TMP=$(mktemp "$OUT.XXXXXX")
trap 'rm -f "$TMP"' EXIT

dd if=/dev/zero of="$TMP" bs=512 count=$BLOCKS 2> /dev/null
{ printf PCXTDISK; bytes 1; } | dd of="$TMP" bs=1 conv=notrunc 2> /dev/null

drive=0
for image; do
    first=${FIRST_BLOCK[drive]}
    # shellcheck disable=SC2086
    bytes $FLAGS ${geometry[drive]} $((first & 255)) $((first >> 8)) 0 0 \
        | dd of="$TMP" bs=1 seek=$((16 + 8 * drive)) conv=notrunc 2> /dev/null
    dd if="$image" of="$TMP" bs=512 seek="$first" conv=notrunc 2> /dev/null
    echo "drive $([ $drive = 0 ] && echo A || echo B)     $image"
    drive=$((drive + 1))
done

chmod 644 "$TMP"
mv "$TMP" "$OUT"
echo "wrote       $OUT"
