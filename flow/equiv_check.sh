#!/bin/sh
# RTL versus synthesised-netlist equivalence, across the leaf blocks, using EQY.
#
# WHY THIS MATTERS
# ----------------
# Every property in formal/ is proven about the RTL. What gets fabricated is the
# synthesised netlist. Synthesis sits between them and nothing else in this suite
# checks that it preserves behaviour.
#
# WHY IT NEEDS A DRIVER SCRIPT
# ----------------------------
# EQY does its own setup and partitioning, then shells out to `make` to run one
# solver job per partition. There is no `make` on this host, which is why this check
# was listed as blocked for weeks. The generated strategies.mk turns out to be
# trivial: every target is literally
#     bash -c "cd strategies/<partition>/<strategy>; source run.sh"
# so this script runs those same commands directly. That is the identical command
# sequence the makefile would issue, not a way around anything.
#
# WHAT IS COMPARED
# ----------------
# The GENERIC netlist: the output of `synth` before `dfflibmap` and `abc`. It holds
# only Yosys's own cells, which the solver models exactly, so this isolates whether
# flatten/opt/fsm/memory preserved behaviour, independently of how standard cells are
# modelled.
#
# A MAPPED-netlist comparison is deliberately NOT attempted here. It needs cell
# definitions and only the SG13G2 liberty is available locally, with no Verilog
# simulation models; building the flip-flop from liberty attributes produced a
# base-case failure that the generic comparison does not show, and I cannot separate
# a modelling artifact from a real difference without the vendor models. See 4w.
#
# HONESTY CONTRACT
# ----------------
# An unproved partition is reported and never counted as a pass. This script exits
# non-zero whenever any partition is unproved, and says in words that the result is
# incomplete coverage rather than equivalence. It is intentionally NOT part of the
# pass/fail suite: a permanently red group gets ignored, and relaxing its threshold
# to accommodate a known gap would be worse.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/equiv
mkdir -p "$OUT"

command -v eqy.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: eqy.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/equiv_check.sh"
  exit 1
}

# Leaf blocks: each has no submodule instances, so each is read on its own.
MODULES="pe_cnt pe_shift pe_edge pe_div pe_safe_drain pe_fifo pe_program_bank pe_input_sync"

echo "RTL versus generic-netlist equivalence"
echo "  $(eqy.exe --version 2>&1 | head -1)"
echo "  comparison: synth output BEFORE dfflibmap/abc, so every cell is solver-exact"
echo

TOTAL_P=0
TOTAL_OK=0
ANY_GAP=0

for M in $MODULES; do
  SRC="src/$M.v"
  if [ ! -f "$SRC" ]; then
    echo "  $M: TOOL-ERROR source $SRC not found"
    ANY_GAP=1; continue
  fi
  GEN="$OUT/${M}_generic.v"
  CFG="$OUT/${M}.eqy"
  WORK="$OUT/${M}_work"

  # Always regenerate, so a comparison is never against a stale netlist.
  rm -f "$GEN"
  yosys -p "read_verilog -sv -DSYNTHESIS $SRC; hierarchy -check -top $M; synth -flatten; write_verilog -noattr $GEN;" \
        -l "$OUT/${M}_synth.log" >/dev/null 2>&1
  YRC=$?
  if [ "$YRC" -ne 0 ] || [ ! -s "$GEN" ]; then
    echo "  $M: TOOL-ERROR synthesis failed (exit $YRC), see $OUT/${M}_synth.log"
    ANY_GAP=1; continue
  fi

  # Paths are relative to the directory eqy runs in, which is $OUT.
  cat > "$CFG" <<EOF
[gold]
read_verilog -sv -DSYNTHESIS ../../../$SRC
prep -top $M
# The gate side comes from synth, which has already turned memories into logic.
# Without the same step here the gold side still holds a \$mem_v2 cell and the
# solver reports "Unhandled cell ... (\$mem_v2)" rather than a verdict, which is
# what happened to pe_fifo.head_o. A no-op for blocks with no memory.
memory_map

[gate]
read_verilog ${M}_generic.v
prep -top $M

# Strategies are tried in order until one proves a partition. SAT induction handles
# combinational and small sequential partitions; property-directed reachability is the
# fallback for counters and wider state. UNKNOWN is not a result.
[strategy sat]
use sat
depth 12

[strategy pdr]
use sby
engine abc pdr -r
timeout 240
EOF

  # EQY refuses to overwrite its working directory, and one it still holds open
  # cannot be removed from inside, so clear it from the repository root.
  rm -rf "$WORK" 2>/dev/null
  ( cd "$OUT" && eqy.exe -d "${M}_work" -f "${M}.eqy" ) > "$OUT/${M}_eqy.log" 2>&1
  # A non-zero exit here is EXPECTED: it is the missing `make`. What matters is that
  # partitioning completed, which the strategies directory proves.
  if [ ! -d "$WORK/strategies" ]; then
    echo "  $M: TOOL-ERROR EQY did not reach partitioning, see $OUT/${M}_eqy.log"
    grep -iE "^ERROR|error:" "$OUT/${M}_eqy.log" | head -3 | sed 's/^/      /'
    ANY_GAP=1; continue
  fi

  ( cd "$WORK" && for d in strategies/*/*; do
      [ -f "$d/run.sh" ] || continue
      ( cd "$d" && bash -c "source run.sh" ) >/dev/null 2>&1
    done )

  NP=$(ls "$WORK/strategies" | wc -l)
  OK=0
  UNPROVED=""
  for d in "$WORK"/strategies/*; do
    got=no
    for st in "$d"/*/status; do
      [ -f "$st" ] && [ "$(cat "$st")" = "PASS" ] && got=yes
    done
    if [ "$got" = yes ]; then
      OK=$((OK+1))
    else
      UNPROVED="$UNPROVED $(basename "$d")[$(cat "$d"/*/status 2>/dev/null | tr '\n' '/')]"
    fi
  done

  TOTAL_P=$((TOTAL_P+NP))
  TOTAL_OK=$((TOTAL_OK+OK))
  if [ "$OK" -eq "$NP" ]; then
    printf "  %-16s %2d/%2d partitions proven\n" "$M" "$OK" "$NP"
  else
    printf "  %-16s %2d/%2d proven, UNPROVED:%s\n" "$M" "$OK" "$NP" "$UNPROVED"
    ANY_GAP=1
  fi
done

echo
echo "  total: $TOTAL_OK of $TOTAL_P partitions proven across $(echo $MODULES | wc -w) blocks"
if [ "$ANY_GAP" -eq 0 ]; then
  echo "PASS equiv-check: synthesis preserved behaviour on every partition of every block"
else
  echo "NOTE equiv-check: $((TOTAL_P-TOTAL_OK)) partition(s) unproved."
  echo "  This is reported as INCOMPLETE COVERAGE, not as equivalence."
  exit 1
fi
