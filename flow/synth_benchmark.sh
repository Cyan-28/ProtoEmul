#!/bin/sh
# Generic-cell synthesis of the unchanged storage/SHIFT benchmark.
# Entry command for the synthesis group. Run from the repository root after
#   . flow/env.sh
# Produces build/claude/synth_<DEPTH>_<USE_LATCHES>.log and a netlist.
set -e
mkdir -p build/claude
for cfg in "32 1" "16 1" "16 0" "32 0"; do
  set -- $cfg
  DEPTH=$1
  LATCH=$2
  TAG="${DEPTH}_${LATCH}"
  yosys.exe -p "
    read_verilog src/pe_program_bank.v src/pe_program_store.v src/pe_shift.v src/pe_storage_shift_benchmark.v;
    chparam -set DEPTH ${DEPTH} -set USE_LATCHES ${LATCH} pe_storage_shift_benchmark;
    hierarchy -check -top pe_storage_shift_benchmark;
    proc; opt; memory -nomap; opt -full;
    techmap; opt -full;
    write_verilog -noattr build/claude/netlist_${TAG}.v;
    stat
  " > "build/claude/synth_${TAG}.log" 2>&1
  echo "=== DEPTH=${DEPTH} USE_LATCHES=${LATCH} ==="
  sed -n '/Printing statistics/,/^$/p' "build/claude/synth_${TAG}.log" | tail -n +1 | grep -E '^\s+[0-9]+\s+\$|wires|cells' | head -20
done
