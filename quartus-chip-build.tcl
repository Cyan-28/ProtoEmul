# Full chip on an Arria 10: quartus_sh -t quartus-chip-build.tcl, run from build/fpga-chip.
# Every pin is virtual, so this shows size and speed only. It does not make a file for a
# real board: that needs the board's pin locations, voltages and clock.
# Not yet run to completion: this needs an Arria 10 licence for Quartus Pro.
package require ::quartus::project
package require ::quartus::flow
set root ../..
project_new pe_chip -overwrite
set_global_assignment -name FAMILY "Arria 10"
set_global_assignment -name DEVICE 10AX115S2F45I1SG
set_global_assignment -name TOP_LEVEL_ENTITY pe_chip_fpga_top
set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005
set_global_assignment -name VERILOG_MACRO "SYNTHESIS=1"
set_global_assignment -name VERILOG_MACRO "PE_SIM_FLOP_STORE=1"
set info [open [file join $root info.yaml] r]
foreach {- name} [regexp -all -inline -line {^    - "(.+?\.v)"} [read $info]] {
    set_global_assignment -name SYSTEMVERILOG_FILE $root/src/$name
}
close $info
set_global_assignment -name SYSTEMVERILOG_FILE $root/src/fpga/pe_reset_release.v
set_global_assignment -name SYSTEMVERILOG_FILE $root/src/fpga/pe_chip_fpga_top.v
set sdc [open pe_chip.sdc w]
puts $sdc "create_clock -name clk -period 20.000 \[get_ports clk_i\]"
puts $sdc "derive_clock_uncertainty"
close $sdc
set_global_assignment -name SDC_FILE pe_chip.sdc
foreach pin {reset_n_i host_cs_n_i host_sck_i host_mosi_i host_miso_o pins_io[*]} {
    set_instance_assignment -name VIRTUAL_PIN ON -to $pin
}
export_assignments
execute_module -tool syn
execute_module -tool fit
execute_module -tool sta
project_close
