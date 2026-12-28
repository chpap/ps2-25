#!/usr/bin/env bash
#
# Run the BIOS from roms/ and report what it does.
#
#   bash run_bios_tb.sh                     320 ms of 33F5381
#   bash run_bios_tb.sh 500 27f4092         500 ms of the other version
#
# Needs Verilator 5, scripts/download_roms.sh and scripts/rom_to_mem.sh.
#
set -euo pipefail

MS=${1:-320}
ROM=${2:-33f5381}
BUILD_DIR=${TB_BUILD:-$HOME/.cache/ps2-25-tb}/bios

cd "$(dirname "$0")/../.."
. boards/sources.sh
mkdir -p "$BUILD_DIR"
cp "roms/$ROM.zm46.mem" "$BUILD_DIR/bios.mem"

verilator --binary --timing -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style $INCLUDES \
    --top-module bios_tb --Mdir "$BUILD_DIR/obj" -o bios_tb \
    boards/TESTBENCH/bios_tb.sv boards/TESTBENCH/ps2_device.sv boards/TESTBENCH/xilinx_stubs.sv $SOURCES \
    > "$BUILD_DIR/build.log" 2>&1 || { cat "$BUILD_DIR/build.log"; exit 1; }

cd "$BUILD_DIR"
obj/bios_tb "+ms=$MS"
