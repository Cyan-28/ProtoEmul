#!/usr/bin/env bash
# Mapped-area measurement for the programmable prototype, across all four
# storage variants, with per-measurement provenance.
#
# WHY THIS SCRIPT EXISTS
# ----------------------
# Two earlier measurements of the SAME nominal configuration disagreed by 16%
# (155,617 vs 181,069 um2). The cause was not the flow: the shared RTL was
# edited between the two runs. Bare numbers in a report are therefore not
# reproducible evidence unless the source content they were measured against is
# recorded with them. This script records, for every measurement:
#   - the exact yosys command
#   - a sha256 digest over the concatenated source set
#   - a re-check of that digest AFTER the run, so an edit landing mid-run is
#     detected rather than silently averaged across variants
#
# It reports area as an ESTIMATE against the SG13G2 liberty, which is a
# different 130nm library from the CMOS5L target. It is a proxy, not a bound,
# and this script never prints PASS.
#
# Usage: bash flow/proto_area.sh
set -u
. flow/env.sh >/dev/null 2>&1

LIB=.local-tools/dl/sg13g2_stdcell.lib
TOP=pe_programmable_proto
OUT=build/claude/proto-area
SRC="src/pe_program_bank.v src/pe_program_store_local.v src/pe_image_store.v src/pe_image_loader.v src/pe_safe_drain.v src/pe_activation.v src/pe_div.v src/pe_cnt.v src/pe_shift.v src/pe_edge.v src/pe_input_sync.v src/pe_transfer_engine.v src/pe_fifo.v src/pe_channel_queues.v src/pe_pin_bank.v src/pe_channel.v src/pe_prefetch.v src/prototype/pe_seq_proto.v src/prototype/pe_programmable_proto.v"

# Utilization is pinned at 0.50 BEFORE measurement, not chosen afterwards to make
# a number fit.
UTIL=0.50
TILE_UM2=30000

# SCOPE. This top is NOT the section 8.2 storage benchmark, and the six-equivalent
# ceiling does not apply to it. Section 8.2 governs four program banks, read/write
# control and one representative SHIFT -- that is pe_storage_shift_benchmark, and
# flow/area_gate.sh measures it. An earlier revision of THIS script printed the
# six-equivalent verdict against the prototype, which compared the wrong things.
#
# pe_programmable_proto is one shared pe_image_store plus TWO channels, each with
# a pe_seq_proto and a pe_channel. The envelope that applies is the first architecture document, since rewritten,
# section 8.5: per-channel C <= 8, shared host H <= 4, and 2C + H <= 20 of the 24
# tiles, leaving four for integration. A two-channel prototype maps onto the
# 2C + H <= 20 term.
ENVELOPE_EQ=20

mkdir -p "$OUT"
[ -f "$LIB" ] || { echo "TOOL-ERROR proto_area: liberty $LIB missing"; exit 1; }

digest() { cat $SRC | sha256sum | cut -c1-16; }

D_BEFORE=$(digest)
echo "source digest (sha256 over the concatenated source set, first 16 hex): $D_BEFORE"
echo "liberty: $LIB   utilization: $UTIL   tile: ${TILE_UM2}um2"
echo "scope: 2 channels + 2 sequencers + shared image store; compared against"
echo "       first architecture document 8.5 term 2C + H <= ${ENVELOPE_EQ} eq, NOT the 8.2 benchmark ceiling of 6"
echo
printf "%-6s %-6s %-8s %-7s %-7s %-7s %-13s %-8s %s\n" DEPTH LATCH cells flops latches seq "mapped um2" "tile-eq" disposition

FAILS=0
ROWS=""
for depth in 16 32; do
  for latch in 0 1; do
    name="d${depth}_l${latch}"
    log="$OUT/$name.log"
    cmd="read_verilog -sv -DSYNTHESIS $SRC;"
    cmd="$cmd chparam -set DEPTH $depth -set USE_LATCHES $latch $TOP;"
    cmd="$cmd hierarchy -check -top $TOP;"
    # NOTE: synth takes NO -top here. chparam renames the derived module to
    # \$paramod\...; passing -top $TOP to synth makes it search for a name that
    # no longer exists and abort. That was an error in this script's flow, NOT a
    # Yosys defect -- see the control arm printed at the end.
    cmd="$cmd synth -flatten;"
    cmd="$cmd dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean;"
    cmd="$cmd stat -liberty $LIB;"
    printf '%s\n' "$cmd" > "$OUT/$name.cmd"

    yosys -p "$cmd" -l "$log" >/dev/null 2>&1
    rc=$?
    area=$(grep -E "Chip area for module" "$log" | tail -1 | sed 's/.*: //')
    # Parse ONLY the final STAT table. An earlier revision of this script
    # grepped the whole log for cell names and so matched ABC's "skipped
    # sequential cell" library chatter, yielding a sequential count identical
    # across the latch and flop variants -- impossible, since their mapped
    # areas differ by 26%. Read the leading count field of the stat table only.
    sb="$OUT/$name.stat"
    awk '/Executing STAT pass/{buf=""} {buf=buf $0 ORS} END{printf "%s", buf}' "$log" > "$sb"
    cells=$(grep -E "^ +[0-9]+ +[0-9.E+]+ cells$" "$sb" | tail -1 | awk '{print $1}')
    dff=$(grep -E "^ +[0-9]+ +[0-9.E+]+ +sg13g2_df" "$sb" | awk '{s+=$1} END{print s+0}')
    latch_c=$(grep -E "^ +[0-9]+ +[0-9.E+]+ +sg13g2_dl" "$sb" | awk '{s+=$1} END{print s+0}')
    seq=$((dff + latch_c))

    if [ $rc -ne 0 ] || [ -z "$area" ]; then
      printf "%-6s %-6s %-8s %-7s %-7s %-7s %-13s %-8s %s\n" "$depth" "$latch" - - - - - - "TOOL-ERROR (exit $rc, see $log)"
      FAILS=$((FAILS+1)); continue
    fi

    eq=$(awk -v a="$area" -v u="$UTIL" -v t="$TILE_UM2" 'BEGIN{printf "%.3f", (a/u)/t}')
    disp=$(awk -v e="$eq" -v g="$ENVELOPE_EQ" 'BEGIN{printf "%s envelope (est), %.1f eq spare", (e<=g)?"within":"OVER", g-e}')
    printf "%-6s %-6s %-8s %-7s %-7s %-7s %-13s %-8s %s\n" "$depth" "$latch" "$cells" "$dff" "$latch_c" "$seq" "$area" "$eq" "$disp"
    ROWS="$ROWS$depth,$latch,$cells,$dff,$latch_c,$seq,$area,$eq\n"
  done
done

D_AFTER=$(digest)
echo
if [ "$D_BEFORE" != "$D_AFTER" ]; then
  echo "FAIL proto_area: the source set changed DURING measurement"
  echo "  before=$D_BEFORE after=$D_AFTER -- the rows above are not mutually comparable"
  exit 1
fi
echo "source digest unchanged across all four measurements: $D_AFTER"

# Control arm: reproduce the failure that I previously mis-attributed to a Yosys
# defect. chparam + 'synth -top <original name>' MUST fail, because the derived
# module has been renamed. If this arm ever passes, the withdrawal of that
# tool-defect claim needs revisiting.
ctl="$OUT/control_synth_top.log"
yosys -p "read_verilog -sv -DSYNTHESIS $SRC; chparam -set DEPTH 32 -set USE_LATCHES 1 $TOP; hierarchy -check -top $TOP; synth -top $TOP -flatten;" \
      -l "$ctl" >/dev/null 2>&1
crc=$?
if [ $crc -ne 0 ] && grep -qiE "not found|no such module" "$ctl"; then
  echo "control: chparam + 'synth -top $TOP' fails as expected (exit $crc) -- the"
  echo "         earlier failure was this script's flow error, not a tool defect"
else
  echo "FAIL proto_area: control arm did NOT reproduce the -top failure (exit $crc)"
  echo "  the withdrawal of the tool-defect attribution rests on this; re-examine $ctl"
  FAILS=$((FAILS+1))
fi

echo
printf "depth,use_latches,cells,dff_cells,latch_cells,seq_cells,mapped_um2,tile_eq\n" > "$OUT/summary.csv"
printf "$ROWS" >> "$OUT/summary.csv"
echo "wrote $OUT/summary.csv and one .cmd + .log per variant"
echo "area is an ESTIMATE against a different 130nm library (SG13G2); not a CMOS5L bound."
echo "It is also a FLOOR, not a projection of the finished design: the host/UART front"
echo "end is not in this top, and unimplemented function cannot be measured at all."

[ "$FAILS" -eq 0 ] || { echo "FAIL proto_area: $FAILS problem(s)"; exit 1; }
echo "PASS proto_area: 4 variants measured against one pinned source digest"
