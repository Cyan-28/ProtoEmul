# Synthesis smoke only. This device matches Claude's pe_lint project; it is
# NOT confirmation of the physical board, package wiring or oscillator.
package require ::quartus::project
# The PowerShell entry point starts this script in build/fpga-echo/quartus.
# Avoid Tcl's file-normalize handling of this machine's OneDrive reparse path.
set root ../../..
if {![file exists [file join $root fpga-echo.f]]} {
    error "Run through run-quartus-echo-synth.ps1 from the project workspace"
}
project_new pe_echo -overwrite
set_global_assignment -name FAMILY "Arria 10"
set_global_assignment -name DEVICE 10AX115S2F45I1SG
set_global_assignment -name TOP_LEVEL_ENTITY pe_uart_echo_top
set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005
set_global_assignment -name VERILOG_MACRO "SYNTHESIS=1"
set source_file [open [file join $root fpga-echo.f] r]
set source_list [read $source_file]
close $source_file
foreach entry [split $source_list "\n"] {
    set entry [string trim $entry]
    if {$entry ne ""} {
        set_global_assignment -name SYSTEMVERILOG_FILE [file join $root $entry]
    }
}
# No pins, I/O standards or board timing are assigned here. Do not use this
# project for fitting/programming without the separate board integration work.
project_close
