#!/bin/sh
# RTL-versus-generic-netlist equivalence, whole-module, for every synthesisable module.
#
# WHY THIS EXISTS ALONGSIDE equiv_check.sh
# ----------------------------------------
# flow/equiv_check.sh drives EQY, which PARTITIONS each module and proves one
# partition at a time. Partitioning is sound in one direction only: if every
# partition proves, the module is equivalent. A partition that FAILS proves nothing,
# because EQY hands that partition's inputs to the solver as free variables, and the
# solver may then choose a combination of them the surrounding design can never
# produce.
#
# That is not hypothetical. pe_fifo.head_o failed in the partitioned run with this
# counterexample:
#       __pi_count_o = 1   __pi_empty_o = 1
# In src/pe_fifo.v those two outputs are two views of one register:
#       assign empty_o = (count_q == 0);
#       assign count_o = count_q;
#       assign head_o  = (reset_n_i && !empty_o) ? words[read_q] : 0;
# so count_o = 1 together with empty_o = 1 is unreachable. Synthesis had rewritten
# head_o to test count_o rather than the empty_o net, a legal substitution because the
# two are equal by construction. Gold read empty_o and returned 0; gate read count_o
# and returned words[0]. A difference that exists only in a state the design cannot
# enter. Compared whole-module, pe_fifo proves cleanly.
#
# THREE ARMS, TRIED IN ORDER OF STRENGTH
# --------------------------------------
# ARM A, unbounded, internal nodes included. equiv_make matches gold and gate nodes
#   BY NAME and inserts a $equiv cell at each match; equiv_simple then equiv_induct
#   discharge them; equiv_status -assert fails if any remain. equiv_induct is
#   unbounded temporal induction, so a proof here is not depth-limited. This is the
#   strongest arm because it also pins internal nodes.
#
# ARM A2, unbounded, outputs only. Arm A can be left inconclusive by an internal node
#   that has no counterpart to match, which says nothing about observable behaviour.
#   pe_shift is the case: its three unproven nodes are rx_insert[7], [15] and [31],
#   bits of a 32-bit combinational intermediate (src/pe_shift.v:23) that is not a
#   port. So this arm builds an output-only miter and proves it by unbounded temporal
#   induction. sat -tempinduct requires an explicit initial-state policy, and
#   -set-init-zero is used: it starts gold and gate in the SAME state, which is sound
#   only while the two sides have corresponding registers, so this arm is skipped
#   whenever synthesis recoded an FSM. For pe_shift zero is also the real post-reset
#   state, since tx_q and rx_q are its only state and both reset to 32'b0.
#
# ARM B, bounded, encoding-agnostic. Needed when the two sides do not share a state
#   encoding: yosys `synth` runs FSM_RECODE, and on pe_safe_drain it re-encoded a
#   2-bit binary state register as 4-bit one-hot (00 -> ---1, 10 -> --1-, 01 -> -1--,
#   11 -> 1---). Matching state_q by name then compares binary-coded bits against
#   one-hot bits, which is meaningless, and -set-init-zero would start the gate side
#   in 0000, an INVALID one-hot code. Neither side carries an init attribute either,
#   because these blocks reset asynchronously rather than through an initial value, so
#   induction otherwise starts the two designs in arbitrary and unrelated states and
#   the base case fails for no design reason. Arm B drives both instances from one set
#   of inputs through a real reset and compares every output bit from then on,
#   assuming nothing about encoding. It is BMC to BMC_DEPTH, so it is bounded: it is
#   reported as such and never called a proof.
#
# GUARDS, ALL NECESSARY
# ---------------------
#  1. OUTPUT COVERAGE (arm A). equiv_make only compares nodes it can MATCH. An output
#     with no $equiv cell is not compared at all and equiv_status would still report
#     success. So every output bit is checked to carry a $equiv cell, with the port
#     list taken from the elaborated design rather than from a grep of the Verilog so
#     vectors carry their real widths. Arms A2 and B get this structurally: the miter
#     ties every output, and the generated wrapper asserts on every output in that
#     same list.
#  2. MUTATION CONTROL (every arm). Three independent yosys mutations are applied to
#     the gate netlist and the arm must reject each. A comparison that cannot fail is
#     not evidence. This guard has already earned its place twice: it caught a marker
#     string of mine that matched the satisfiability verdict but not the proof
#     verdict, so mutants were being counted as surviving when the solver had in fact
#     caught them. A mutant may legitimately survive by being equivalent, for instance
#     when it perturbs logic opt has already made unobservable, so the bar is that at
#     least one of the three is caught, and the rate is reported.
#  3. REACHABILITY WITNESSES (arm B). A bounded run on a design that never leaves its
#     reset state would pass while checking nothing interesting. So single-bit outputs
#     are queried for a witness driving them high at the last step. Each query is a full
#     BMC solve, so they are capped at MAX_WITNESS and the verdict line reports how many
#     were SAMPLED as well as how many were reached -- the figure is evidence that the
#     run is live, not a claim of full reachability coverage.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/equivmiter
BMC_DEPTH=30
MAX_WITNESS=6
mkdir -p "$OUT"
# Stale logs from an earlier configuration have been mistaken for current results in
# this project before.
rm -f "$OUT"/*.log "$OUT"/*.ys "$OUT"/*.json "$OUT"/*.txt "$OUT"/*_wrap.sv 2>/dev/null

command -v yosys.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: yosys.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/equiv_miter.sh"
  exit 1
}

# Every synthesisable module, not only the leaves. Hierarchical modules work because
# `prep -flatten` and `synth -flatten` both flatten the hierarchy, so the comparison is
# still between two flat designs; what they need is for the WHOLE source set to be read
# so their submodules resolve. src/bench, src/demo and src/fpga are excluded: they are
# not part of what gets fabricated.
SRC_DIRS="src src/prototype"
SRCS=$(ls $(for d in $SRC_DIRS; do echo "$d"/*.v; done) 2>/dev/null | tr '\n' ' ')

MODULES="pe_cnt pe_shift pe_edge pe_div pe_safe_drain pe_fifo pe_program_bank pe_input_sync
         pe_image_loader pe_pin_bank pe_seq_proto pe_channel_queues pe_activation
         pe_program_store_local pe_program_store pe_image_store pe_transfer_engine
         pe_spi_transport pe_spi_host"

# The whole-channel and whole-chip modules are run ON DEMAND, not in the suite: one
# arm-A pass over pe_channel takes about nine minutes on this host (1588 matched nodes),
# and with three mutants and a fallback arm it would dominate the suite runtime. Run
# them with EQUIV_DEEP=1. Their results are reported separately rather than folded into
# the suite verdict, and the suite is honest about not covering them.
DEEP_MODULES="pe_channel pe_programmable_proto pe_spi_programmable_proto"
if [ "${EQUIV_DEEP:-0}" = 1 ]; then
  MODULES="$MODULES $DEEP_MODULES"
fi

# Modules this script ATTEMPTS and cannot establish. They are listed BY NAME, printed on
# every run, and excluded from the pass verdict -- not accommodated by loosening a
# threshold, which would hide them.
#
# None today. pe_spi_transport was listed here until arm A learned to leave an unproven
# internal signal out of the comparison (cs_q, its chip-select synchroniser).
KNOWN_UNESTABLISHED=""

is_known_unestablished() {
  for k in $KNOWN_UNESTABLISHED; do [ "$1" = "$k" ] && return 0; done
  return 1
}

# Which file declares a module. Needed because the modules now live in more than one
# directory, so src/<module>.v is no longer a safe assumption.
src_of() {
  grep -lE "^module $1( |#|\()" $SRCS 2>/dev/null | head -1
}

# Read the whole source set, as a yosys script fragment.
read_all() {
  for f in $SRCS; do echo "read_verilog -sv -DSYNTHESIS $f"; done
}
read_all_inline() {
  for f in $SRCS; do printf 'read_verilog -sv -DSYNTHESIS %s; ' "$f"; done
}
SEEDS="1 2 3"

# Exact yosys verdict strings. These differ between a PROOF query and a plain
# SATISFIABILITY query, and conflating them silently inverted a control once.
PROVE_OK="SAT proof finished - no model found"
PROVE_FAIL="SAT proof finished - model found"
INDUCT_OK="Induction step proven: SUCCESS!"
WITNESS_OK="SAT solving finished - model found"

echo "whole-module RTL versus generic-netlist equivalence (no partitioning)"
echo "  $(yosys.exe -V 2>&1 | head -1)"
echo "  source set: $(echo $SRCS | wc -w) files, digest $(cat $SRCS | sha256sum | cut -c1-16)"
echo "  arm A  unbounded, internal nodes included: equiv_make + equiv_simple + equiv_induct"
echo "  arm A2 unbounded, outputs only: miter + sat -tempinduct"
echo "  arm B  bounded to depth $BMC_DEPTH from reset, encoding-agnostic"
echo "  3 mutants must be caught in whichever arm establishes the block"
echo

ANY_GAP=0
NBLOCK=0
N_A=0
N_A2=0
N_B=0
TOT_CELLS=0
TOT_BITS=0
TOT_CLK=0
TOT_ERR=0
N_UNEST=0
UNEST_LIST=""

# Everything the arms share: load gold and gate, optionally mutate gate.
common_prologue() {
  _M="$1"; _GEN="$2"; _SEED="$3"
  read_all
  echo "prep -top $_M -flatten"
  echo "memory_map"
  echo "async2sync"
  echo "opt -full"
  echo "design -stash gold"
  echo "read_verilog $_GEN"
  echo "prep -top $_M -flatten"
  echo "memory_map"
  echo "async2sync"
  echo "opt -full"
  if [ "$_SEED" != "-" ]; then
    # mutate -list emits a full mutate command; running it applies the mutation.
    # Paths stay repository-relative: yosys.exe is a native Windows binary and does
    # not resolve MSYS-style absolute paths.
    echo "mutate -list 1 -seed $_SEED -o $OUT/${_M}_m$_SEED.txt"
    echo "script $OUT/${_M}_m$_SEED.txt"
  fi
  echo "design -stash gate"
  echo "design -reset"
  echo "design -copy-from gold -as gold $_M"
  echo "design -copy-from gate -as gate $_M"
}

# A mutation of a flip-flop CLK port is INVISIBLE to every arm here, and saying it
# "survived" would misdescribe it. prep and async2sync abstract the clock away: a $dff
# becomes Q(t+1) = D(t) with no edge polarity in the model, so inverting its CLK
# changes nothing the solver can see. It would matter in silicon. These are therefore
# counted separately as out of scope rather than as misses, and the scope limit is
# stated in the summary: this check compares the synchronous next-state and output
# functions, not clocking.
mut_class() {      # <mutate list file> -> CLK or DATA
  if grep -q -- " -port CLK" "$1" 2>/dev/null; then echo CLK; else echo DATA; fi
}

clk_note() {       # <count> -> a parenthetical, printed only when there were any
  [ "$1" -gt 0 ] && printf " (+%s clock-port mutant out of scope)" "$1"
  return 0
}

# A log that is missing or empty is a TOOL ERROR, not a surviving mutant. This host
# puts build/ inside OneDrive, which intermittently locks files (1b), and one run of
# this script lost pe_program_store_local_am2.log that way and scored the mutant as a
# survivor. Under-reporting is the safe direction, but conflating an absent measurement
# with a negative result is the exact habit the rest of this suite exists to avoid.
log_missing() {    # <log> -> true when there is no usable log
  [ ! -s "$1" ]
}

skip_note() {      # <count> -> makes the sampling cap visible in the verdict line
  [ "$1" -gt 0 ] && printf ", %s more not sampled" "$1"
  return 0
}

note_unestablished() {
  N_UNEST=$((N_UNEST+1))
  UNEST_LIST="$UNEST_LIST $1"
  if is_known_unestablished "$1"; then
    echo "                   ^ a NAMED known exception; see KNOWN_UNESTABLISHED above"
  else
    echo "                   ^ NOT a known exception: this is a NEW gap"
    ANY_GAP=1
  fi
}

err_note() {       # <count> -> flags mutant runs whose log never appeared
  [ "$1" -gt 0 ] && printf " (%s mutant log LOST to a file lock, not counted either way)" "$1"
  return 0
}

arm_a_script() {   # <module> <generic> <seed|-> <out.ys>
  { common_prologue "$1" "$2" "$3"
    if [ -n "${UNMATCHED:-}" ]; then
      echo "cd gate"
      for W in $UNMATCHED; do echo "rename $W unmatched_$W"; done
      echo "cd .."
    fi
    echo "equiv_make gold gate equiv"
    echo "hierarchy -top equiv"
    echo "equiv_simple -seq 8"
    echo "equiv_induct -seq 8"
    echo "equiv_status -assert"
  } > "$4"
}

arm_a2_script() {  # <module> <generic> <seed|-> <out.ys>
  { common_prologue "$1" "$2" "$3"
    echo "miter -equiv -flatten -make_assert gold gate miter"
    echo "hierarchy -top miter"
    echo "opt -full"
    echo "sat -tempinduct -prove-asserts -set-init-zero -verify -maxsteps 20 miter"
  } > "$4"
}

arm_b_script() {   # <module> <generic> <seed|-> <out.ys> <sat command>
  { common_prologue "$1" "$2" "$3"
    echo "read_verilog -sv $OUT/${1}_wrap.sv"
    echo "hierarchy -top equivwrap"
    echo "proc"
    # Keep the comparison wires so witness queries can name them: flatten otherwise
    # renames out_gold to gold_i.out and a query by the wrapper name silently finds
    # nothing, which looked like an unreachable output until the log was read.
    echo "setattr -set keep 1 w:*_gold w:*_gate"
    echo "flatten"
    echo "async2sync"
    echo "opt -full"
    echo "$5"
  } > "$4"
}

for M in $MODULES; do
  SRC=$(src_of "$M")
  if [ -z "${SRC:-}" ] || [ ! -f "$SRC" ]; then
    echo "  $M: TOOL-ERROR no source file declares this module"
    ANY_GAP=1; continue
  fi
  NBLOCK=$((NBLOCK+1))
  GEN="$OUT/${M}_generic.v"

  # Regenerate every time, so no comparison is against a stale netlist, and record the
  # digest of the RTL it came from. An area measurement in this project was once wrong
  # because the source changed between two runs. For a hierarchical module the declaring
  # file alone does not pin its behaviour, so the digest of the whole source set is
  # recorded too, once, in the header.
  SRC_SHA=$(sha256sum "$SRC" | cut -c1-16)
  rm -f "$GEN"
  yosys.exe -p "$(read_all_inline) hierarchy -check -top $M; synth -flatten; write_verilog -noattr $GEN;" \
        -l "$OUT/${M}_synth.log" >/dev/null 2>&1
  if [ ! -s "$GEN" ]; then
    echo "  $M: TOOL-ERROR synthesis produced no netlist, see $OUT/${M}_synth.log"
    ANY_GAP=1; continue
  fi
  # Match the ACTION, not the pass name: yosys prints "FSM_RECODE" on every run even
  # when it recodes nothing, so grepping the pass name reported every block recoded.
  if grep -q "Recoding FSM" "$OUT/${M}_synth.log"; then RECODED=yes; else RECODED=no; fi

  yosys.exe -p "$(read_all_inline) hierarchy -check -top $M; proc; write_json $OUT/${M}_ports.json" \
        >/dev/null 2>&1
  if [ ! -s "$OUT/${M}_ports.json" ]; then
    echo "  $M: TOOL-ERROR could not dump the elaborated port list"
    ANY_GAP=1; continue
  fi
  NBITS=$(python - "$OUT/${M}_ports.json" "$M" <<'BITS_PY'
import json, sys
mod = json.load(open(sys.argv[1]))["modules"][sys.argv[2]]
print(sum(len(p["bits"]) for p in mod["ports"].values()
          if p["direction"] in ("output", "inout")))
BITS_PY
)

  # ---------------- ARM A ----------------
  UNMATCHED=""
  arm_a_script "$M" "$GEN" "-" "$OUT/${M}_a.ys"
  yosys.exe -s "$OUT/${M}_a.ys" > "$OUT/${M}_a.log" 2>&1
  ARC=$?
  # Synthesis may give an internal wire another value whenever nothing uses it, so the two
  # sides then differ on that wire and on nothing visible. Rename such wires on one side,
  # so they are not compared, and prove everything else again. This cannot hide a real
  # difference: fewer matches give the proof less to rely on, and the coverage check below
  # still needs every output bit. An unproven output is never renamed.
  if [ "$ARC" -ne 0 ] && [ "$RECODED" = no ]; then
    UNMATCHED=$(python - "$OUT/${M}_a.log" "$OUT/${M}_ports.json" "$M" <<'LOOSE_PY'
import json, re, sys
log = open(sys.argv[1], encoding="utf-8", errors="replace").read()
ports = json.load(open(sys.argv[2]))["modules"][sys.argv[3]]["ports"]
names = {n[:-5] for n in re.findall(r"Unproven \$equiv \S+: \\(\S+)", log)}
print(" ".join(sorted(names)) if names and not names & set(ports) else "")
LOOSE_PY
)
    UNMATCHED=$(echo "$UNMATCHED" | tr -d '\r')
    if [ -n "$UNMATCHED" ]; then
      arm_a_script "$M" "$GEN" "-" "$OUT/${M}_ar.ys"
      yosys.exe -s "$OUT/${M}_ar.ys" > "$OUT/${M}_ar.log" 2>&1
      ARC=$?
      if [ "$ARC" -eq 0 ]; then cp "$OUT/${M}_ar.log" "$OUT/${M}_a.log"; else UNMATCHED=""; fi
    fi
  fi
  NC=$(grep -oE 'Found [0-9]+ .equiv cells in equiv' "$OUT/${M}_a.log" | tail -1 | grep -oE '[0-9]+' | head -1)
  [ -z "${NC:-}" ] && NC=0

  ARM_A_OK=0
  if [ "$ARC" -eq 0 ] && grep -q "Equivalence successfully proven" "$OUT/${M}_a.log"; then
    python - "$OUT/${M}_a.log" "$OUT/${M}_ports.json" "$M" > "$OUT/${M}_cover.txt" 2>&1 <<'COVER_PY'
import json, re, sys
log = open(sys.argv[1], encoding="utf-8", errors="replace").read()
mod = json.load(open(sys.argv[2]))["modules"][sys.argv[3]]
# Each node the engine attempted, exactly as yosys prints it, e.g.
#   Trying to prove $equiv for \count_o [0]: success!
tried = {t.strip() for t in re.findall(r"\$equiv for \\([^\n:]+):", log)}
outs = [(n, len(p["bits"])) for n, p in mod["ports"].items()
        if p["direction"] in ("output", "inout")]
if not outs:
    print("NOOUTPUTS"); sys.exit(0)
missing = []
for name, n in outs:
    for i in range(n):
        tok = name if n == 1 else "%s [%d]" % (name, i)
        if tok not in tried:
            missing.append(tok)
print("MISSING:" + ",".join(missing) if missing else "COVERED")
COVER_PY
    COV=$(cat "$OUT/${M}_cover.txt")
    if [ "$COV" = "COVERED" ]; then
      ARM_A_OK=1
    else
      printf "  %-16s arm A output bits not compared: %s\n" "$M" "$COV"
    fi
  fi

  if [ "$ARM_A_OK" -eq 1 ]; then
    FIRED=0; NMUT=0; NCLK=0; NERR=0
    for S in $SEEDS; do
      NMUT=$((NMUT+1))
      arm_a_script "$M" "$GEN" "$S" "$OUT/${M}_am$S.ys"
      yosys.exe -s "$OUT/${M}_am$S.ys" > "$OUT/${M}_am$S.log" 2>&1
      MRC=$?
      if log_missing "$OUT/${M}_am$S.log"; then
        NERR=$((NERR+1)); NMUT=$((NMUT-1))
      elif [ "$MRC" -ne 0 ] && grep -q "unproven .equiv cells in" "$OUT/${M}_am$S.log"; then
        FIRED=$((FIRED+1))
      elif [ "$(mut_class "$OUT/${M}_m$S.txt")" = CLK ]; then
        NCLK=$((NCLK+1)); NMUT=$((NMUT-1))
      fi
    done
    TOT_CLK=$((TOT_CLK+NCLK)); TOT_ERR=$((TOT_ERR+NERR))
    if [ "$FIRED" -eq 0 ]; then
      printf "  %-16s TOOL-ERROR arm A caught no mutant: this comparison cannot fail\n" "$M"
      ANY_GAP=1; continue
    fi
    TOT_CELLS=$((TOT_CELLS+NC)); TOT_BITS=$((TOT_BITS+NBITS))
    N_A=$((N_A+1))
    printf "  %-16s UNBOUNDED  %3s nodes incl. internal, %2s output bits, %s/%s mutants caught%s (src %s)\n" \
           "$M" "$NC" "$NBITS" "$FIRED" "$NMUT" "$(clk_note $NCLK)$(err_note $NERR)" "$SRC_SHA"
    [ -z "$UNMATCHED" ] || echo "                   internal signals not compared (every output still is): $UNMATCHED"
    continue
  fi

  UNP=$(grep -c "Unproven .equiv" "$OUT/${M}_a.log")
  printf "  %-16s arm A inconclusive: %s of %s matched nodes unproven, fsm_recode=%s\n" \
         "$M" "$UNP" "$NC" "$RECODED"
  grep "Unproven .equiv" "$OUT/${M}_a.log" | sed -E 's/.*: //' | head -4 | sed 's/^/        /'

  # ---------------- ARM A2 ----------------
  # Skipped when an FSM was recoded: -set-init-zero would then start the gate side in
  # an invalid one-hot code rather than in a state matching gold.
  if [ "$RECODED" = no ]; then
    arm_a2_script "$M" "$GEN" "-" "$OUT/${M}_a2.ys"
    yosys.exe -s "$OUT/${M}_a2.ys" > "$OUT/${M}_a2.log" 2>&1
    A2RC=$?
    if [ "$A2RC" -eq 0 ] && grep -q "$INDUCT_OK" "$OUT/${M}_a2.log"; then
      FIRED=0; NMUT=0; NCLK=0; NERR=0
      for S in $SEEDS; do
        NMUT=$((NMUT+1))
        arm_a2_script "$M" "$GEN" "$S" "$OUT/${M}_a2m$S.ys"
        yosys.exe -s "$OUT/${M}_a2m$S.ys" > "$OUT/${M}_a2m$S.log" 2>&1
        MRC=$?
        if log_missing "$OUT/${M}_a2m$S.log"; then
          NERR=$((NERR+1)); NMUT=$((NMUT-1))
        elif [ "$MRC" -ne 0 ]; then
          FIRED=$((FIRED+1))
        elif [ "$(mut_class "$OUT/${M}_m$S.txt")" = CLK ]; then
          NCLK=$((NCLK+1)); NMUT=$((NMUT-1))
        fi
      done
      TOT_CLK=$((TOT_CLK+NCLK)); TOT_ERR=$((TOT_ERR+NERR))
      if [ "$FIRED" -eq 0 ]; then
        printf "  %-16s TOOL-ERROR arm A2 caught no mutant: this comparison cannot fail\n" "$M"
        ANY_GAP=1; continue
      fi
      TOT_BITS=$((TOT_BITS+NBITS))
      N_A2=$((N_A2+1))
      printf "  %-16s UNBOUNDED  outputs only, %2s output bits, %s/%s mutants caught%s (internal nodes unmatched; src %s)\n" \
             "$M" "$NBITS" "$FIRED" "$NMUT" "$(clk_note $NCLK)$(err_note $NERR)" "$SRC_SHA"
      continue
    fi
    printf "  %-16s arm A2 inconclusive, see %s\n" "$M" "$OUT/${M}_a2.log"
  else
    printf "  %-16s arm A2 skipped: synthesis recoded an FSM, so registers do not correspond\n" "$M"
  fi

  # ---------------- ARM B ----------------
  WRAPINFO=$(python flow/gen_equiv_wrapper.py "$OUT/${M}_ports.json" "$M" "$OUT/${M}_wrap.sv" 2>&1)
  if [ ! -s "$OUT/${M}_wrap.sv" ]; then
    printf "  %-16s TOOL-ERROR wrapper generation failed: %s\n" "$M" "$WRAPINFO"
    ANY_GAP=1; continue
  fi

  arm_b_script "$M" "$GEN" "-" "$OUT/${M}_b.ys" \
      "sat -seq $BMC_DEPTH -prove-asserts -verify equivwrap"
  yosys.exe -s "$OUT/${M}_b.ys" > "$OUT/${M}_b.log" 2>&1
  BRC=$?
  if [ "$BRC" -ne 0 ] || ! grep -q "$PROVE_OK" "$OUT/${M}_b.log"; then
    printf "  %-16s BMC FOUND A DIFFERENCE within depth %s, see %s\n" "$M" "$BMC_DEPTH" "$OUT/${M}_b.log"
    ANY_GAP=1; continue
  fi

  BFIRED=0; BNMUT=0; BNCLK=0; NERR=0
  for S in $SEEDS; do
    BNMUT=$((BNMUT+1))
    arm_b_script "$M" "$GEN" "$S" "$OUT/${M}_bm$S.ys" \
        "sat -seq $BMC_DEPTH -prove-asserts -verify equivwrap"
    yosys.exe -s "$OUT/${M}_bm$S.ys" > "$OUT/${M}_bm$S.log" 2>&1
    if log_missing "$OUT/${M}_bm$S.log"; then
      NERR=$((NERR+1)); BNMUT=$((BNMUT-1))
    elif grep -q "$PROVE_FAIL" "$OUT/${M}_bm$S.log"; then
      BFIRED=$((BFIRED+1))
    elif [ "$(mut_class "$OUT/${M}_m$S.txt")" = CLK ]; then
      BNCLK=$((BNCLK+1)); BNMUT=$((BNMUT-1))
    fi
  done
  TOT_CLK=$((TOT_CLK+BNCLK)); TOT_ERR=$((TOT_ERR+NERR))
  if [ "$BFIRED" -eq 0 ]; then
    printf "  %-16s UNESTABLISHED arm B caught no mutant: this comparison cannot fail\n" "$M"
    note_unestablished "$M"; continue
  fi

  SINGLE=$(python - "$OUT/${M}_ports.json" "$M" <<'ONEBIT_PY'
import json, sys
mod = json.load(open(sys.argv[1]))["modules"][sys.argv[2]]
print(" ".join(n for n, p in mod["ports"].items()
               if p["direction"] == "output" and len(p["bits"]) == 1))
ONEBIT_PY
)
  # Capped at MAX_WITNESS: each query is a full BMC solve, and a block with twenty
  # single-bit outputs would spend longer proving its outputs reachable than proving
  # the equivalence. The purpose is to show the run is not dormant, which a handful
  # establishes; the count queried is reported alongside the count reached so the
  # figure is never mistaken for full reachability coverage.
  NW=0; NWR=0; NSKIP=0
  for SIG in $SINGLE; do
    if [ "$NW" -ge "$MAX_WITNESS" ]; then NSKIP=$((NSKIP+1)); continue; fi
    NW=$((NW+1))
    arm_b_script "$M" "$GEN" "-" "$OUT/${M}_w.ys" \
        "sat -seq $BMC_DEPTH -set-at $BMC_DEPTH ${SIG}_gold 1 equivwrap"
    yosys.exe -s "$OUT/${M}_w.ys" > "$OUT/${M}_w_$SIG.log" 2>&1
    if grep -q "$WITNESS_OK" "$OUT/${M}_w_$SIG.log"; then NWR=$((NWR+1)); fi
  done
  if [ "$NWR" -eq 0 ]; then
    printf "  %-16s UNESTABLISHED no output could be driven high: the run is dormant\n" "$M"
    note_unestablished "$M"; continue
  fi

  TOT_BITS=$((TOT_BITS+NBITS))
  N_B=$((N_B+1))
  printf "  %-16s BOUNDED    no difference to depth %s, %2s output bits, %s/%s mutants caught%s, %s/%s sampled outputs shown reachable%s (src %s)\n" \
         "$M" "$BMC_DEPTH" "$NBITS" "$BFIRED" "$BNMUT" "$(clk_note $BNCLK)$(err_note $NERR)" "$NWR" "$NW" "$(skip_note $NSKIP)" "$SRC_SHA"
done

echo
N_EST=$((N_A+N_A2+N_B))
echo "  $NBLOCK modules attempted: $N_EST established, $N_UNEST unestablished"
echo "  of the established: $N_A unbounded incl. internal nodes, $N_A2 unbounded on outputs, $N_B bounded to depth $BMC_DEPTH"
echo "  $TOT_CELLS matched nodes, $TOT_BITS output bits compared in total"
if [ "$TOT_ERR" -gt 0 ]; then
  echo "  $TOT_ERR mutant run(s) produced no log at all and are counted neither way."
  echo "  build/ sits inside OneDrive on this host, which intermittently locks files (1b)."
fi
if [ "$TOT_CLK" -gt 0 ]; then
  echo "  $TOT_CLK mutant(s) targeted a flip-flop clock port and are OUT OF SCOPE here:"
  echo "  prep and async2sync abstract the clock, so a \$dff is modelled as Q(t+1)=D(t)"
  echo "  with no edge polarity. This check compares the synchronous next-state and"
  echo "  output functions; it does not check clocking, which needs timing and a"
  echo "  mapped netlist."
fi
if [ "$N_UNEST" -gt 0 ]; then
  echo "  UNESTABLISHED:$UNEST_LIST"
fi
if [ "$ANY_GAP" -ne 0 ]; then
  echo "NOTE equiv-miter: a module failed, or a gap appeared that is not a named exception."
  echo "  This is reported as INCOMPLETE COVERAGE, not as equivalence."
  exit 1
fi
if [ "$N_B" -eq 0 ] && [ "$N_UNEST" -eq 0 ]; then
  echo "PASS equiv-miter: every module proven equivalent unbounded, every output compared"
else
  echo "PASS equiv-miter: $N_EST of $NBLOCK modules established."
  if [ "$N_B" -gt 0 ]; then
    echo "  $N_B of them are BOUNDED, NOT proven equivalent: no counterexample within"
    echo "  $BMC_DEPTH cycles of reset. Making one unbounded needs the state-encoding"
    echo "  relation supplied as an invariant, which is not done here."
  fi
  if [ "$N_UNEST" -gt 0 ]; then
    echo "  $N_UNEST module(s) are NOT established at all and are named above. They are"
    echo "  known exceptions, printed every run on purpose; nothing about them is claimed."
  fi
fi
