#!/usr/bin/env bash
#
# Run the board and IC testbenches.
#
#   bash run_tests.sh              every bench
#   bash run_tests.sh system       benches whose name matches "system"
#
# Needs Verilator 5, Icarus Verilog, and GNU as and objcopy. The IC benches in
# rtl/misc use Icarus. The system bench needs Verilator, because Icarus hangs in
# the KF8259 at the first interrupt acknowledge.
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
    { iverilog -g2012 -o "$dir/tb.vvp" "$bench" "rtl/misc/$name.sv" \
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
                 boards/TESTBENCH/system_tb.sv boards/TESTBENCH/xilinx_stubs.sv $SOURCES; } > "$log" 2>&1; then
        (cd "$dir" && timeout 600 obj/system_tb) > "$log" 2>&1
    fi
    report system "$log"
fi

echo
echo "$pass passed, $fail failed"
[ $fail -eq 0 ] && [ $pass -gt 0 ]
