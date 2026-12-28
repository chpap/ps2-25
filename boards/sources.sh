#
# Sources of boards/nexys_a7_top.sv, for the simulation scripts. Source this from
# the root of the repository: it sets SOURCES and INCLUDES.
#
# scripts/build_nexys_a7.tcl has the same list for Vivado.
#

if [ ! -f rtl/SPK286/rtl/spk286.sv ]; then
    echo "rtl/SPK286 is empty. Run: git submodule update --init" >&2
    exit 1
fi

CPU=rtl/SPK286
KF=rtl/KFPC-XT/HDL

INCLUDES="-I$KF/KF8237/HDL -I$KF/KF8253/HDL -I$KF/KF8259/HDL"

# Packages first
SOURCES="$CPU/microcode/generated/spk286_microcode_pkg.sv
         $CPU/microcode/generated/spk286_microcode_rom.sv
         $CPU/microcode/generated/spk286_microcode_sync_rom.sv
         $CPU/rtl/spk286_protected_pkg.sv
         $CPU/rtl/spk286_tss_pkg.sv
         $(ls $CPU/rtl/*.sv | grep -v '_pkg\.sv$')
         $CPU/rtl/native/spk286_native.sv
         $(ls $KF/KF8237/HDL/*.sv $KF/KF8259/HDL/*.sv)
         $KF/KF8253/HDL/KF8253.sv
         $KF/KF8253/HDL/KF8253_Control_Logic.sv
         $KF/KF8253/HDL/KF8253_Counter.sv
         $(ls rtl/misc/*.sv)
         $(ls boards/*.sv)"
