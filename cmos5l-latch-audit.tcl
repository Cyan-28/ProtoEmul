# Read-only extra report hook for LibreLane's per-corner STA process.
# No constraints, clock definitions or exceptions are changed here.
set latch_data [list]
set latch_gates [list]
foreach inst [[ord::get_db_block] getInsts] {
    if {[[$inst getMaster] getName] eq "sg13cmos5l_dlhq_1"} {
        set name [$inst getName]
        lappend latch_data [get_pins $name/D]
        lappend latch_gates [get_pins $name/GATE]
    }
}
if {[llength $latch_data] != 2048} {
    error "Expected 2048 deployed program latches, found [llength $latch_data]"
}
puts "%OL_CREATE_REPORT latch-inventory.rpt"
puts "corner $corner_name"
puts "mapped_latches [llength $latch_data]"
puts "recognized_latch_data_pins [llength [all_registers -level_sensitive -data_pins]]"
puts "recognized_latch_clock_pins [llength [all_registers -level_sensitive -clock_pins]]"
puts "%OL_END_REPORT"

foreach {delay label} {max setup min hold} {
    puts "%OL_CREATE_REPORT latch-$label.json"
    report_checks -to $latch_data -path_delay $delay -corner $corner_name \
        -group_path_count 3000 -endpoint_path_count 1 -unique_paths_to_endpoint \
        -format json
    puts "%OL_END_REPORT"
    puts "%OL_CREATE_REPORT latch-$label-worst.rpt"
    report_checks -to $latch_data -path_delay $delay -corner $corner_name \
        -group_path_count 1 -sort_by_slack -format full_clock_expanded
    puts "%OL_END_REPORT"
}
puts "%OL_CREATE_REPORT clock-checks.rpt"
report_check_types -corner $corner_name -clock_gating_setup -clock_gating_hold \
    -min_pulse_width -min_period -recovery -removal -verbose
puts "%OL_END_REPORT"
puts "%OL_CREATE_REPORT clock-violations.rpt"
report_check_types -corner $corner_name -clock_gating_setup -clock_gating_hold \
    -min_pulse_width -min_period -recovery -removal -violators -verbose
puts "%OL_END_REPORT"
