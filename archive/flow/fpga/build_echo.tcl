# Reproducible Quartus build for pe_uart_echo_top on an Arria 10 candidate.
#
# Usage, from the repository root:
#   quartus_sh -t flow/fpga/build_echo.tcl <DEVICE> <PROJECT_DIR>
# e.g.
#   quartus_sh -t flow/fpga/build_echo.tcl 10AT115S2F45E2SG build/echo_fit
#   quartus_sh -t flow/fpga/build_echo.tcl 10AX115S2F45I1SG build/echo_gx
#
# This file lives in the Claude-owned flow directory, NOT under ignored build/,
# so the project is reproducible from source rather than from a generated QSF.
#
# STATUS: the board is NOT identified. The device argument is a CANDIDATE. The
# JTAG IDCODE 0x02E060DD appears against several Arria 10 parts, GT and GX, so a
# successful fit here is evidence for THAT candidate only, not for the board.
# No pin locations, I/O standards, oscillator frequency or programming file are
# produced. Do not treat the output as hardware-ready.

package require ::quartus::project

if {$argc < 2} {
    post_message -type error "usage: build_echo.tcl <DEVICE> <PROJECT_DIR>"
    qexit -error
}
set device      [lindex $quartus(args) 0]
set project_dir [lindex $quartus(args) 1]

file mkdir $project_dir
set repo [pwd]
cd $project_dir

project_new pe_echo -overwrite
set_global_assignment -name FAMILY "Arria 10"
set_global_assignment -name DEVICE $device
set_global_assignment -name TOP_LEVEL_ENTITY pe_uart_echo_top
set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005

# Exclude developer-only assertions from the synthesized build.
set_global_assignment -name VERILOG_MACRO "SYNTHESIS=1"

set_global_assignment -name SDC_FILE "$repo/flow/fpga/echo.sdc"

# Ask the tool to identify synchronizer chains so MTBF is reported rather than
# left to inspection.
set_global_assignment -name SYNCHRONIZER_IDENTIFICATION "FORCED IF ASYNCHRONOUS"

foreach f [split [string trim [read [open "$repo/fpga-echo.f" r]]] "\n"] {
    set f [string trim $f]
    if {$f ne ""} {
        set_global_assignment -name SYSTEMVERILOG_FILE "$repo/$f"
    }
}

project_close
post_message "project created for $device in $project_dir"
