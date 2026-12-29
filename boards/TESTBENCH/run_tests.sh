#!/usr/bin/env bash
#
# Run the board and IC testbenches.
#
#   bash run_tests.sh              every bench
#   bash run_tests.sh system       benches whose name matches "system"
#
# Needs Verilator 5, Icarus Verilog, and GNU as and objcopy. The IC benches in
# rtl/misc use Icarus. The others need Verilator: Icarus hangs in the KF8259 at the
# first interrupt acknowledge.
#
set -uo pipefail

BUILD_DIR=${TB_BUILD:-$HOME/.cache/ps2-25-tb}
FILTER=${1:-}

cd "$(dirname "$0")/../.." || exit 1
. boards/sources.sh

pass=0; fail=0

report() {      # name, log
    if grep -qE '^(RESULT: )?PASS' "$2" && ! grep -qE 'FAIL|Error' "$2"; then
        printf '  %-10s pass\n' "$1"
        pass=$((pass+1))
    else
        printf '  %-10s FAIL        %s\n' "$1" "$2"
        grep -E 'FAIL|rror' "$2" | head -10 | sed 's/^/      /'
        fail=$((fail+1))
    fi
}

for bench in rtl/misc/TESTBENCH/*_tb.sv; do
    name=$(basename "$bench" _tb.sv)
    [[ "$name" == *"$FILTER"* ]] || continue
    dir=$BUILD_DIR/$name; log=$dir/run.log
    mkdir -p "$dir"
    { iverilog -g2012 -o "$dir/tb.vvp" -y rtl/misc -Y .sv "$bench" \
        && (cd "$dir" && timeout 120 vvp tb.vvp); } > "$log" 2>&1
    report "$name" "$log"
done

if [[ system == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/system; log=$dir/run.log
    mkdir -p "$dir"

    # The program is the upper 64 KB of the ROM. The lower half holds a mark.
    # -O0 keeps Verilator from folding away the idle signals that the bench forces.
    if { as --32 -o "$dir/system_test.o" boards/TESTBENCH/system_test.S \
            && objcopy -O binary -j .text "$dir/system_test.o" "$dir/upper.bin" \
            && { printf '\x5a\xa5'; head -c 65534 /dev/zero; cat "$dir/upper.bin"; } > "$dir/system_test.bin" \
            && bash scripts/rom_to_mem.sh "$dir/system_test.bin" \
            && verilator --binary --timing -j 2 -O0 -Wno-fatal -Wno-lint -Wno-style $INCLUDES \
                 --top-module system_tb --Mdir "$dir/obj" -o system_tb \
                 boards/TESTBENCH/system_tb.sv boards/TESTBENCH/sd_card.sv boards/TESTBENCH/ps2_device.sv boards/TESTBENCH/xilinx_stubs.sv $SOURCES; } > "$log" 2>&1; then
        (cd "$dir" && timeout 600 obj/system_tb) > "$log" 2>&1
    fi
    report system "$log"
fi

if [[ cpu_hold == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/cpu_hold; log=$dir/run.log
    mkdir -p "$dir"
    { verilator --binary --timing -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style --top-module cpu_hold_tb \
          --Mdir "$dir/obj" -o cpu_hold_tb boards/TESTBENCH/cpu_hold_tb.sv \
          $(echo "$SOURCES" | grep SPK286) rtl/misc/spk286_native.sv \
          && timeout 300 "$dir/obj/cpu_hold_tb"; } > "$log" 2>&1
    report cpu_hold "$log"
fi

if [[ ddr2_ram == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/ddr2_ram; log=$dir/run.log
    mkdir -p "$dir"
    { verilator --binary --timing -j 2 -O0 -Wno-fatal -Wno-lint -Wno-style --top-module ddr2_ram_tb \
          --Mdir "$dir/obj" -o ddr2_ram_tb boards/TESTBENCH/ddr2_ram_tb.sv \
          boards/TESTBENCH/xilinx_stubs.sv boards/ddr2_ram.sv && timeout 300 "$dir/obj/ddr2_ram_tb"; } > "$log" 2>&1
    report ddr2_ram "$log"
fi

if [[ vga == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/vga; log=$dir/run.log
    mkdir -p "$dir"
    { verilator --binary --timing -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style --top-module vga_tb \
          --Mdir "$dir/obj" -o vga_tb boards/TESTBENCH/vga_tb.sv boards/sb6.sv rtl/misc/ibm_vga*.sv \
          rtl/misc/imsg171.sv rtl/misc/vram64kx8.sv rtl/misc/ls245.sv \
          && (cd "$dir" && timeout 300 obj/vga_tb +ppm); } > "$log" 2>&1
    report vga "$log"
fi

if [[ diskette == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/diskette; log=$dir/run.log
    mkdir -p "$dir"
    { verilator --binary --timing -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style --top-module diskette_tb \
          --Mdir "$dir/obj" -o diskette_tb boards/TESTBENCH/diskette_tb.sv boards/TESTBENCH/sd_card.sv \
          boards/sb3.sv boards/sd_diskette.sv rtl/misc/ibm_72x8206.sv rtl/misc/upd765.sv \
          rtl/misc/i8042.sv rtl/misc/ls74.sv && timeout 300 "$dir/obj/diskette_tb"; } > "$log" 2>&1
    report diskette "$log"
fi

echo
echo "$pass passed, $fail failed"
[ $fail -eq 0 ] && [ $pass -gt 0 ]
