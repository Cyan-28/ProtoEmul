#!/bin/sh
# Mapped-netlist dependency-cone check (structural channel isolation).
#
# This is NOT what EQY does. EQY compares RTL against a synthesized netlist for
# functional equivalence. It says nothing about whether synthesis kept the two
# channels' stored data on separate dependency paths. This script asks that
# question directly on the flattened post-synthesis netlist.
#
# Claim under test: the transitive fan-in cone of channel j's fetch data contains
# no SEQUENTIAL storage cell belonging to channel i's banks.
#
# Shared combinational logic is expected and is reported separately, not failed.
# Yosys opt_merge does merge the per-word write-address comparators across
# channels, because they are identical functions of the shared write_addr_q. A
# merged comparator keeps one channel's instance name and then appears in both
# cones. That is shared decode of shared inputs, not a path from channel i's
# stored data to channel j's read data, so it must not be scored as a violation,
# but it must not be ignored either: any P1 argument has to account for it.
#
# Note on Yosys select globs: [ and ] are character-class metacharacters, so a
# hierarchical name like g_channel[0] must be matched as g_channel?0?.
#
# Entry command for the isolation group. Run from the repository root after
#   . flow/env.sh
set -e
mkdir -p build/claude
STATUS=0
# Sequential cell types. Yosys word-level cells are word-wide, so one $dffe is a
# whole 16-bit program word, not one bit.
SEQ='t:$dffe t:$adff t:$dff t:$dlatch t:$adlatch t:$sdff'

# grep -c already prints 0 when there is no match; it also exits nonzero, so the
# exit status must be swallowed WITHOUT emitting a second 0.
count_sel() { grep -c "^pe_program_store/" "$1" 2>/dev/null || true; }

for cfg in "32 1" "16 1" "32 0" "16 0"; do
  set -- $cfg
  DEPTH=$1
  LATCH=$2
  TAG="${DEPTH}_${LATCH}"
  B="build/claude/iso_${TAG}"

  COMMON="read_verilog src/pe_program_bank.v src/pe_program_store.v;
    chparam -set DEPTH ${DEPTH} -set USE_LATCHES ${LATCH} pe_program_store;
    hierarchy -check -top pe_program_store;
    proc; opt; flatten; opt;
    select -set bank0 c:*g_channel?0?.bank_*;
    select -set bank1 c:*g_channel?1?.bank_*;
    select -set seq ${SEQ};
    select -set ch0seq @bank0 @seq %i;
    select -set ch1seq @bank1 @seq %i;
    select -set cone0 o:fetch_data_0_o %ci*;
    select -set cone1 o:fetch_data_1_o %ci*;
    select -set v10 @cone1 @ch0seq %i;
    select -set v01 @cone0 @ch1seq %i;
    select -set shared0 @bank0 @cone1 %i;"

  yosys.exe -p "${COMMON} select -list @ch0seq" > "${B}_ch0seq.log" 2>&1
  yosys.exe -p "${COMMON} select -list @ch1seq" > "${B}_ch1seq.log" 2>&1
  yosys.exe -p "${COMMON} select -list @v10"    > "${B}_v10.log"    2>&1
  yosys.exe -p "${COMMON} select -list @v01"    > "${B}_v01.log"    2>&1
  yosys.exe -p "${COMMON} select -list @shared0" > "${B}_shared.log" 2>&1

  n_ch0=$(count_sel "${B}_ch0seq.log")
  n_ch1=$(count_sel "${B}_ch1seq.log")
  n_v10=$(count_sel "${B}_v10.log")
  n_v01=$(count_sel "${B}_v01.log")
  n_sh=$(count_sel "${B}_shared.log")

  echo "DEPTH=${DEPTH} USE_LATCHES=${LATCH}"
  echo "  channel 0 sequential storage cells: ${n_ch0}"
  echo "  channel 1 sequential storage cells: ${n_ch1}"
  echo "  ch0 STORAGE reachable from fetch_data_1_o: ${n_v10}   (must be 0)"
  echo "  ch1 STORAGE reachable from fetch_data_0_o: ${n_v01}   (must be 0)"
  echo "  ch0-named cells of any kind in cone1:      ${n_sh}   (shared decode, informational)"

  if [ "$n_ch0" -eq 0 ] || [ "$n_ch1" -eq 0 ]; then
    echo "  >>> INCONCLUSIVE: storage selection empty, the check proves nothing"
    STATUS=1
  elif [ "$n_v10" -ne 0 ] || [ "$n_v01" -ne 0 ]; then
    echo "  >>> VIOLATION: cross-channel stored-data dependency in the mapped netlist"
    STATUS=1
  else
    echo "  >>> PASS: no cross-channel stored-data dependency"
  fi
done

echo
if [ "$STATUS" -eq 0 ]; then
  echo "PASS isolation: channel storage cones are disjoint in every variant checked"
else
  echo "FAIL isolation"
  exit 1
fi
