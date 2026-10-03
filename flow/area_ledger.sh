#!/bin/sh
# Technology-mapped area for EVERY delivered module, to build the complete-channel
# ledger the proposal's week-5 gate (section 8.5) needs: C <= 8, H <= 4, 2C+H <= 20.
#
# CAVEAT repeated on every run: the library is IHP **SG13G2**, not CMOS5L. This
# is an ESTIMATE only. A different library bounds nothing.
#
# Entry command for the area group. Run from the repository root after
#   . flow/env.sh
set -e
mkdir -p build/claude
LIB=".local-tools/dl/sg13g2_stdcell.lib"
UTIL="${UTIL:-0.50}"
TILE=30000
SRC="src/pe_program_bank.v src/pe_program_store.v src/pe_program_store_local.v \
     src/pe_shift.v src/pe_div.v src/pe_cnt.v src/pe_edge.v src/pe_fifo.v \
     src/pe_channel_queues.v src/pe_safe_drain.v src/pe_activation.v \
     src/pe_transfer_engine.v src/pe_channel.v src/pe_image_store.v \
     src/pe_pin_bank.v src/pe_image_loader.v src/pe_storage_shift_benchmark.v"

[ -f "$LIB" ] || { echo "FAIL: liberty not found at $LIB"; exit 1; }

echo "library     : IHP SG13G2 (NOT CMOS5L) -- ESTIMATE only, not a bound"
echo "utilization : $UTIL (pinned before measurement)"
echo
printf "%-30s %12s %9s\n" "module" "area_um2" "tile_eq"

TOTAL=0
measure() {
  TOP="$1"; CHP="$2"; LABEL="$3"
  LOG="build/claude/area_mod_${TOP}$(echo "$CHP" | tr -cd '0-9').log"
  if ! yosys.exe -p "
      read_verilog ${SRC};
      ${CHP}
      hierarchy -check -top ${TOP};
      synth -top ${TOP} -flatten;
      dfflibmap -liberty ${LIB};
      abc -liberty ${LIB};
      opt_clean;
      stat -liberty ${LIB};
    " > "$LOG" 2>&1; then
    printf "%-30s %12s %9s\n" "$LABEL" "FAILED" "-"
    return
  fi
  AREA=$(grep -E "Chip area for (top )?module" "$LOG" | tail -1 | sed 's/.*: *//')
  [ -n "$AREA" ] || { printf "%-30s %12s %9s\n" "$LABEL" "no-area" "-"; return; }
  EQ=$(AREA="$AREA" UTIL="$UTIL" TILE="$TILE" python -c "
import os
print('%.3f' % (float(os.environ['AREA'])/float(os.environ['UTIL'])/float(os.environ['TILE'])))
")
  printf "%-30s %12.0f %9s\n" "$LABEL" "$AREA" "$EQ"
}

echo "--- storage variants (the section 8.2 benchmark top) ---"
measure pe_storage_shift_benchmark "chparam -set DEPTH 32 -set USE_LATCHES 1 pe_storage_shift_benchmark;" "benchmark 32w latch"
measure pe_storage_shift_benchmark "chparam -set DEPTH 32 -set USE_LATCHES 0 pe_storage_shift_benchmark;" "benchmark 32w DFF"
measure pe_storage_shift_benchmark "chparam -set DEPTH 16 -set USE_LATCHES 1 pe_storage_shift_benchmark;" "benchmark 16w latch"
measure pe_storage_shift_benchmark "chparam -set DEPTH 16 -set USE_LATCHES 0 pe_storage_shift_benchmark;" "benchmark 16w DFF"

echo "--- per-channel blocks (NOT in the benchmark; add to C) ---"
measure pe_channel        "" "pe_channel (ASSEMBLED, no store)"
measure pe_transfer_engine "" "pe_transfer_engine"
measure pe_image_store    "" "pe_image_store (config)"
measure pe_safe_drain     "" "pe_safe_drain"
measure pe_activation     "" "pe_activation"
measure pe_channel_queues "" "pe_channel_queues"
measure pe_image_loader   "" "pe_image_loader"
measure pe_div            "" "pe_div"
measure pe_cnt            "" "pe_cnt"
measure pe_edge           "" "pe_edge"
measure pe_pin_bank       "" "pe_pin_bank"

echo
echo "NOTE: SG13G2 not CMOS5L: ESTIMATE only, not a bound. Benchmark rows are storage+SHIFT only."
echo "NOTE: no sequencer/ISA, no host SPI front end and no configuration storage"
echo "      exist yet; the complete channel is strictly larger than any sum here."
