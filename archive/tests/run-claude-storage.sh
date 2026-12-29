#!/bin/sh
# Independent storage acceptance run for pe_program_store.
# Icarus Verilog must be on PATH. Run from the repository root.
set -e
mkdir -p build/claude
for cfg in "32 1" "16 1" "16 0"; do
  set -- $cfg
  DEPTH=$1
  LATCH=$2
  iverilog -g2012 -Wall -s tb_claude_storage -Ptb_claude_storage.DEPTH=${DEPTH} -Ptb_claude_storage.USE_LATCHES=${LATCH} -o build/claude/c_${DEPTH}_${LATCH}.vvp -c benchmark.f tests/tb_claude_storage.sv
  vvp build/claude/c_${DEPTH}_${LATCH}.vvp
done
