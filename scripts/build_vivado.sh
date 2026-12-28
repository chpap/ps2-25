#!/usr/bin/env bash
#
# Build the PS/2 for the Digilent Nexys A7 with Vivado, and load it into the board.
#
#   bash scripts/build_vivado.sh            build for the A7-100T
#   bash scripts/build_vivado.sh 50t        build for the A7-50T
#   bash scripts/build_vivado.sh program    load the last build into the board, over USB
#
# Gets the CPU core and the ROMs first if they are missing. The bitstream is
# build/nexys_a7/nexys_a7_top.bit, and build/nexys_a7/nexys_a7.xpr opens in the Vivado
# window. The board forgets the design when it is switched off.
#
# Needs Vivado with support for the Artix-7. If the vivado command is not on the PATH,
# run Vivado's settings64.sh first, or give the command:
#
#   VIVADO=/opt/Xilinx/Vivado/2024.1/bin/vivado bash scripts/build_vivado.sh
#
# On Windows, run it in Git Bash. The build itself is scripts/build_nexys_a7.tcl.
#
set -euo pipefail

MODE=${1:-100t}
case "$MODE" in
    100t|50t|program) ;;
    *) echo "usage: bash scripts/build_vivado.sh [100t|50t|program]" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."

if [ -z "${VIVADO:-}" ]; then
    # On Windows the command is a batch file
    VIVADO=$(command -v vivado.bat || command -v vivado || true)
fi
if [ -z "$VIVADO" ]; then
    echo "vivado is not on the PATH. Run Vivado's settings64.sh first, or set VIVADO." >&2
    exit 1
fi

if [ "$MODE" != program ]; then
    if [ ! -f rtl/SPK286/rtl/spk286.sv ]; then
        git submodule update --init rtl/SPK286
    fi
    bash scripts/download_roms.sh
    bash scripts/rom_to_mem.sh
fi

mkdir -p build
exec "$VIVADO" -mode batch -log build/vivado.log -journal build/vivado.jou \
    -source scripts/build_nexys_a7.tcl -tclargs "$MODE"
