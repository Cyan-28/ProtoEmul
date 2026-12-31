# Used while building the layout only; the final timing check uses project.sdc.
# The same constraints, but inputs are taken to change 0.4 ns earlier after the clock, so that
# their hold times are met with room to spare. Setup is unchanged.

# LibreLane's standard constraints, plus one exception for the program store.
source $::env(SCRIPTS_DIR)/base.sdc

# Program words are held in latches that open in the second half of a clock. By default
# the tools assume a word written then must reach the instruction register by the end of
# that same clock. It never does: only the bank that is not running can be written, and a
# bank cannot start running until at least one whole clock after its last write. So the
# path gets one extra clock. It is still checked, not ignored.
# formal/latch_window.sby proves the claim.
set program_latches [all_registers -level_sensitive -clock_pins]
puts "\[INFO] Program latches given one extra clock: [llength $program_latches]"
set_multicycle_path -setup 2 -from $program_latches
set_multicycle_path -hold 1 -from $program_latches

# The word being written also stays still for a whole clock after its latches close, because
# the store accepts no new word while one is pending. So the data need not be delayed to
# outlast the closing edge, which would otherwise cost thousands of delay cells.
# formal/latch_window.sby proves this claim too.
set latch_data [all_registers -level_sensitive -data_pins]
puts "\[INFO] Program latch inputs known to be still: [llength $latch_data]"
set_multicycle_path -hold 1 -to $latch_data

set_input_delay -min [expr {$input_delay_value - 0.4}] -clock $clocks $all_inputs_wo_clk_rst

# The estimate is too kind to the wires beside the memories, whose inputs must hold longest after the clock.
# Ask for more there than anywhere else.
set memory_clocks [get_pins */A_CLK]
puts "\[INFO] Memories given extra hold margin: [llength $memory_clocks]"
set_clock_uncertainty -hold 0.8 $memory_clocks
