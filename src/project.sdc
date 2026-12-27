# LibreLane's standard constraints, plus one exception for the program store.
source $::env(SCRIPTS_DIR)/base.sdc

# Program words are held in latches that open in the second half of a clock. By default
# the tools assume a word written then must reach the instruction decoder by the end of
# that same clock. It never does: only the bank that is not running can be written, and a
# bank cannot start running until at least one whole clock after its last write. So the
# path gets one extra clock. It is still checked, not ignored.
# formal/latch_window.sby proves the claim.
set program_latches [all_registers -level_sensitive -clock_pins]
puts "\[INFO] Program latches given one extra clock: [llength $program_latches]"
set_multicycle_path -setup 2 -from $program_latches
set_multicycle_path -hold 1 -from $program_latches
