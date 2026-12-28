#
# Adds the DDR2 controller to the open Vivado project: a MIG 7 Series core named
# mig_ddr2, with the settings of boards/nexys_a7_mig.prj. Once is enough. In the Tcl
# console of Vivado:
#
#   source <repository>/scripts/create_mig.tcl
#
# The settings are those that Digilent's reference manual gives for the board: part
# MT47H64M16HR-25E, 3077 ps (650 Mb/s), 16 bits with data mask and chip select, 50 ohm
# RTT, internal Vref, 50 ohm internal termination. The input clock is 200 MHz, not
# buffered, and is the reference clock too. The reset is active low.
#

set prj [file normalize [file join [file dirname [info script]] .. boards nexys_a7_mig.prj]]

create_ip -vendor xilinx.com -library ip -name mig_7series -module_name mig_ddr2
set ip [get_ips mig_ddr2]

# The core wants the file in its own directory. The A7-50T only differs in the part.
set in [open $prj r]
set settings [read $in]
close $in
if {[string match "xc7a50t*" [get_property PART [current_project]]]} {
    regsub {xc7a100t-csg324} $settings {xc7a50t-csg324} settings
}
set out [open [file join [get_property IP_DIR $ip] mig_ddr2.prj] w]
puts -nonewline $out $settings
close $out

set_property -dict [list \
    CONFIG.XML_INPUT_FILE           {mig_ddr2.prj} \
    CONFIG.RESET_BOARD_INTERFACE    {Custom} \
    CONFIG.MIG_DONT_TOUCH_PARAM     {Custom} \
    CONFIG.BOARD_MIG_PARAM          {Custom} \
] $ip

generate_target all $ip
