#
# Build the PS/2 for the Digilent Nexys A7 with Vivado, and load it into the board.
#
# scripts/build_vivado.sh runs this, and gets the ROMs first. To run it without that:
#
#   vivado -mode batch -source scripts/build_nexys_a7.tcl -tclargs 100t|50t|program
#
# The project goes into build/nexys_a7, which every build makes anew. It can be opened in
# the Vivado window too: build/nexys_a7/nexys_a7.xpr. The result is
# build/nexys_a7/nexys_a7_top.bit. The board forgets it when it is switched off.
#

set repo  [file normalize [file join [file dirname [info script]] ..]]
set build $repo/build/nexys_a7
set bit   $build/nexys_a7_top.bit
set mode  [expr {$argc > 0 ? [lindex $argv 0] : "100t"}]

if {$mode eq "program"} {
    if {![file exists $bit]} { error "$bit does not exist: build it first" }
    open_hw_manager
    connect_hw_server
    open_hw_target
    set device [lindex [get_hw_devices xc7a*] 0]
    current_hw_device $device
    set_property PROGRAM.FILE $bit $device
    program_hw_devices $device
    puts "Loaded $bit"
    return
}

switch $mode {
    100t    { set part xc7a100tcsg324-1 }
    50t     { set part xc7a50tcsg324-1 }
    default { error "the argument must be 100t, 50t or program, not $mode" }
}

# The file that nexys_a7_top.sv names in ROM_FILE
set rom $repo/roms/33f5381.zm46.mem
if {![file exists $rom]} {
    error "$rom is missing: run scripts/download_roms.sh and scripts/rom_to_mem.sh"
}

set cpu $repo/rtl/SPK286
if {![file exists $cpu/rtl/spk286.sv]} {
    error "rtl/SPK286 is empty: run git submodule update --init"
}

# The same files as in boards/sources.sh, which the benches use
set kf $repo/rtl/KFPC-XT/HDL
set sources [concat \
    [glob $repo/boards/*.sv $repo/rtl/misc/*.sv $cpu/rtl/*.sv] \
    $cpu/rtl/native/spk286_native.sv \
    $cpu/microcode/generated/spk286_microcode_pkg.sv \
    $cpu/microcode/generated/spk286_microcode_rom.sv \
    $cpu/microcode/generated/spk286_microcode_sync_rom.sv \
    [glob $kf/KF8237/HDL/*.sv $kf/KF8259/HDL/*.sv] \
    $kf/KF8253/HDL/KF8253.sv \
    $kf/KF8253/HDL/KF8253_Control_Logic.sv \
    $kf/KF8253/HDL/KF8253_Counter.sv]

create_project -force nexys_a7 $build -part $part
add_files -norecurse $sources
add_files -norecurse $rom
add_files -fileset constrs_1 -norecurse $repo/boards/nexys_a7.xdc
set_property include_dirs [list $kf/KF8237/HDL $kf/KF8253/HDL $kf/KF8259/HDL] \
    [current_fileset]
set_property top nexys_a7_top [current_fileset]
if {$mode eq "50t"} {
    # It has 75 blocks of RAM, and the ROM and 256 KB of video memory take 96
    puts "The A7-50T has room for 128 KB of video memory only: no 640 x 480 modes"
    set_property generic VGA_MAP_BITS=15 [current_fileset]
}

# Start a run, and stop here if it fails
proc run {name what args} {
    global build
    launch_runs $name {*}$args -jobs 4
    wait_on_run $name
    if {[get_property PROGRESS [get_runs $name]] ne "100%"} {
        error "$what failed: see $build/nexys_a7.runs/$name/runme.log"
    }
}

# The DDR2 controller first, on its own
source $repo/scripts/create_mig.tcl
if {[llength [get_runs -quiet mig_ddr2_synth_1]] == 0} {
    create_ip_run [get_files mig_ddr2.xci]
}
run mig_ddr2_synth_1 "synthesis of the DDR2 controller"

run synth_1 "synthesis"
run impl_1 "implementation" -to_step write_bitstream
file copy -force $build/nexys_a7.runs/impl_1/nexys_a7_top.bit $bit

# A negative slack means that the design is too slow for its clocks and may not work
set setup [get_property STATS.WNS [get_runs impl_1]]
set hold  [get_property STATS.WHS [get_runs impl_1]]
puts "Built $bit"
puts "Worst setup slack: $setup ns, worst hold slack: $hold ns"
if {$setup < 0 || $hold < 0} {
    puts "WARNING: timing is not met, so the PS/2 may not work reliably"
}
