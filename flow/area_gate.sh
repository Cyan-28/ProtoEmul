#!/bin/sh
# Technology-mapped area for the UNCHANGED storage/SHIFT benchmark, and the
# proposal section 8.2 metric.
#
# IMPORTANT CAVEAT, stated here and in every result line: the library used is IHP
# **SG13G2**, not CMOS5L. It is the closest open 130 nm standard-cell library
# available without the physical flow. This is an ESTIMATE, not a bound: a
# different library bounds nothing. It does not discharge the CMOS5L gate. A CMOS5L number requires the real template flow.
#
# Metric, per proposal section 8.2:
#   A_equiv        = mapped standard-cell area / placement utilization
#   tile equivalents = A_equiv / 30,000 um^2
#   pass gate        = tile equivalents <= 6
#
# Utilization is pinned BEFORE measurement and must not be raised afterwards to
# make a result pass.
set -e
mkdir -p build/claude
LIB=".local-tools/dl/sg13g2_stdcell.lib"
UTIL="${UTIL:-0.50}"     # pinned planning conversion, see section 8.2
TILE_UM2=30000

[ -f "$LIB" ] || { echo "FAIL: liberty not found at $LIB"; exit 1; }

# This script inherits PATH from its caller (run_all.sh sources flow/env.sh).
# Run standalone without that, every variant failed with "yosys.exe: command not
# found" under a message that blamed SYNTHESIS. Separate the two causes: a
# missing tool is a TOOL-ERROR, not evidence about the design.
command -v yosys.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: yosys.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/area_gate.sh"
  exit 1
}

echo "library     : $LIB (IHP SG13G2, NOT CMOS5L)"
echo "utilization : $UTIL (pinned before measurement)"
echo

printf "%-22s %14s %14s %10s %s\n" "variant" "cells" "area_um2" "tile_eq" "gate(<=6)"
for cfg in "32 1" "32 0" "16 1" "16 0"; do
  set -- $cfg
  DEPTH=$1
  LATCH=$2
  TAG="${DEPTH}_${LATCH}"
  LOG="build/claude/area_${TAG}.log"

  yosys.exe -p "
    read_verilog src/pe_program_bank.v src/pe_program_store.v src/pe_shift.v src/pe_storage_shift_benchmark.v;
    chparam -set DEPTH ${DEPTH} -set USE_LATCHES ${LATCH} pe_storage_shift_benchmark;
    hierarchy -check -top pe_storage_shift_benchmark;
    synth -top pe_storage_shift_benchmark -flatten;
    dfflibmap -liberty ${LIB};
    abc -liberty ${LIB};
    opt_clean;
    stat -liberty ${LIB};
  " > "$LOG" 2>&1 || { echo "FAIL: synthesis failed for ${TAG}, see $LOG"; exit 1; }

  AREA=$(grep -E "^\s+Chip area for module" "$LOG" | tail -1 | sed 's/.*: *//')
  # With -liberty, this Yosys prints the summary as "<count> <area> cells", not
  # "Number of cells: <n>", so the old pattern silently produced an EMPTY column.
  CELLS=$(grep -E "^[[:space:]]+[0-9]+[[:space:]]+[0-9.E+]+ cells$" "$LOG" | tail -1 | awk '{print $1}')
  [ -n "$CELLS" ] || CELLS=$(grep -E "^[[:space:]]+Number of cells:" "$LOG" | tail -1 | awk '{print $4}')
  [ -n "$CELLS" ] || { echo "FAIL: could not read a cell count for ${TAG} from $LOG"; exit 1; }
  if [ -z "$AREA" ]; then echo "FAIL: no area reported for ${TAG}"; exit 1; fi

  RESULT=$(AREA="$AREA" UTIL="$UTIL" TILE="$TILE_UM2" python -c "
import os
a=float(os.environ['AREA']); u=float(os.environ['UTIL']); t=float(os.environ['TILE'])
eq=a/u/t
print('%.3f %s' % (eq, 'under' if eq<=6 else 'OVER'))
")
  EQ=$(echo "$RESULT" | awk '{print $1}')
  VERDICT=$(echo "$RESULT" | awk '{print $2}')
  printf "%-22s %14s %14.0f %10s %s\n" "DEPTH=${DEPTH} LATCH=${LATCH}" "$CELLS" "$AREA" "$EQ" "$VERDICT"
done

echo
echo "NOTE: SG13G2, not CMOS5L. ESTIMATE only, not a bound, and not a gate pass."
echo "NOTE: this is the storage/SHIFT benchmark only. Sequencer, queues, loader,"
echo "      activation, primitives, pins and host are NOT included."
