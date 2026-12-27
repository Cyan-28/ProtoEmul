#!/bin/sh
# Unbounded proof for pe_program_store_local -- the store the CHIP deploys -- including
# cross-channel isolation in continuous time with both channel resets free.
#
# WHY THIS EXISTS
# ---------------
# GPT's 2 October review of section 6b made the point that the gclk latch proof there
# instantiates `pe_program_store`, the fixed area benchmark, not
# `pe_program_store_local`, which is what the chip builds. That is correct: the deployed
# store derives a per-channel local reset, keeps pending as a two-bit one-hot register
# rather than a flag plus tag, and zeroes fetch data on the READING channel's own reset.
# Nothing in 6b transfers to it. This closes that obligation rather than restating it.
#
# THE HAZARD IT IS FOR
# --------------------
# The write payload is shared between the channels and deliberately never reset
# (src/pe_program_store_local.v:22-25), while each channel's bank write enable is a
# LEVEL: pending_q[channel], which the local reset clears at once. On the latch variant the bank is
# transparent while the clock is high and the shared payload moves on the clock edge, so
# whether one channel's payload can reach the other channel's bank is a real question.
# LS2C states isolation in continuous time, which by 6b.3 is the only form that can see
# that class of defect on a latch.
#
# WHY REACHABILITY RATHER THAN k-INDUCTION
# ----------------------------------------
# pending_q cannot be read from the ports: write_pending_o is only the OR of the two bits
# and pending_channel_o is the shared payload's channel tag, so with per-channel pending
# neither identifies which channel is pending when both are. The harness mirrors
# pending_q from the ports exactly as the RTL computes it, with the same per-channel
# asynchronous reset. A port mirror is exact from reset but unsound under k-induction,
# whose arbitrary start state may have mirror and DUT disagreeing -- see 4b. It is sound
# under property-directed reachability, which derives the mirror-versus-DUT relation
# itself.
#
# CONTROLS
# --------
#  - THE FLIP-FLOP ARM. Same harness, same properties, against the variant that is not
#    level-sensitive, so a latch-only failure would be attributable to transparency
#    rather than to the properties being wrong.
#  - LATCH INFERENCE. The latch arm must infer latches and the flip-flop arm must infer
#    none, else the two arms are not actually different.
#  - COVERS. Six of the seven are required reachable. The seventh, an out-of-range write
#    being rejected, has no witness at DEPTH=32 because write_addr_i is five bits and
#    cannot exceed 31; that is a fact about the interface, not a gap, and it is pinned
#    exactly so a cover going missing anywhere else still fails. The independent-reset
#    covers C2 and C3, and the shared-payload cover C4, are the ones that make this a
#    test of what the deployed store ADDS, and they are required.
#  - MUTATION. Defects are injected into copies of the production RTL and each must be
#    rejected. A surviving mutant is equivalence-checked against the original and only a
#    mutant PROVEN equivalent is excused; anything else is a real coverage gap.
#
#    THE MUTANT ARM USES BMC, NOT PDR, AND THAT IS A CORRECTION. GPT's 5 October review
#    pointed out that this runner previously accepted the text "returned FAIL" from
#    abc pdr as proof of detection, while native sby then exited ERROR 16 because
#    witness replay failed:
#        yosys-witness aiw2yw ... ValueError: Yosys witness signal mismatch for
#        dut.execution_enable_i[0]: signal not found in design
#    That established only that the engine refuted something. It produced no replayable
#    counterexample and did not say WHICH property failed, so the claim rested on a
#    string in a log.
#
#    Detecting a mutant does not need unbounded reachability; it needs a counterexample.
#    BMC with smtbmc produces one, exits native FAIL rather than ERROR, and NAMES the
#    failing assertion with a line number. Each mutant therefore declares the property it
#    is supposed to break, and this runner checks that the named failing line really is
#    that property by reading the harness source back. The proof arms remain PDR; the
#    refutation arm is a different engine, which is also a small independent cross-check.
#
# ONE ENGINE: as in 4b, no second unbounded engine corroborates these. k-induction cannot
# because of the mirror, and avy does not execute on this host.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/localstore
MUT=build/claude/localmut
mkdir -p "$OUT" "$MUT"
# Keep baseline.digest and the per-arm *.ok records: they are cross-phase evidence,
# not logs, and wiping them would silently discard a completed proof arm.
rm -f "$OUT"/*.log 2>/dev/null
FAILED=0

# PHASES, because the two DEPTH=32 reachability proofs together outlast the longest job
# this host will run (1b). The prove phase is also RESUMABLE: each arm records the
# harness digest it succeeded against, and an arm already recorded for the current
# harness is skipped rather than repeated, so the phase can be completed across several
# invocations. Editing the harness changes its digest and invalidates every record, so a
# cached arm can never stand in for one that was never run on the current text. LOCAL_STORE_PHASE=prove runs the proof and cover arms and
# records the harness digest it proved; LOCAL_STORE_PHASE=mutate runs the mutation sweep
# but REFUSES unless that record exists and matches the current harness, so the
# baseline-before-sweep discipline survives being split across two invocations. The
# default runs both, which is what a host without a job limit should do.
PHASE="${LOCAL_STORE_PHASE:-all}"
case "$PHASE" in
  all|prove|mutate) ;;
  *) echo "TOOL-ERROR: LOCAL_STORE_PHASE must be all, prove or mutate"; exit 1 ;;
esac
BASE_MARK=build/claude/localstore/baseline.digest
# Covers the design files as well as the harness: a pass recorded for older RTL must never
# stand in for a run on the current RTL.
HARNESS_DIGEST=$(cat src/pe_program_bank.v src/pe_program_store_local.v \
  formal/gclk_local_fv.sv formal/gclk_local.sby | sha256sum | awk '{print $1}')

if ! command -v sby.exe >/dev/null 2>&1; then
  echo "SKIP local-store: sby.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/local_store_formal.sh"
  exit 0
fi
if ! sby.exe --version >/dev/null 2>&1; then
  echo "SKIP local-store: sby is present but will not execute (Device Guard, see 1b)."
  exit 0
fi

SRCS="src/pe_program_bank.v src/pe_program_store_local.v formal/gclk_local_fv.sv"
echo "deployed store pe_program_store_local, DEPTH=32, both channel resets free"
echo "  $(sby.exe --version 2>&1 | head -1)"
for f in $SRCS; do printf "  %-34s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"; done
echo

run_task() {   # <task>
# A OneDrive lock can stop a previous working directory being removed, and sby -f does
# NOT recover from that: it aborts with "already exists, use -f to overwrite" even though
# -f was given (1b). So the removal is best-effort and the prefix is made UNIQUE per run,
# which means a stuck directory can never block a new one.
  rm -rf "build/claude/sby/gclklocal_$1" "build/claude/sby/gclklocal_$1_"* 2>/dev/null
  ( cd formal && sby.exe -f --prefix "../build/claude/sby/gclklocal_$1_$$" gclk_local.sby "$1" ) \
      > "$OUT/$1.log" 2>&1
  return $?
}

# ---- prove arms, with the latch-inference guard ----
BASE_OK=1
if [ "$PHASE" = mutate ]; then
  # Not run in this phase: require the record the prove phase left, for THIS harness.
  if [ ! -f "$BASE_MARK" ]; then
    echo "  REFUSED: no baseline record at $BASE_MARK."
    echo "  Run LOCAL_STORE_PHASE=prove first; a mutation sweep over an unverified"
    echo "  baseline reports every mutant as detected while measuring nothing."
    echo "FAIL local-store: no baseline to sweep against"
    exit 1
  fi
  RECORDED=$(cat "$BASE_MARK")
  if [ "$RECORDED" != "$HARNESS_DIGEST" ]; then
    echo "  REFUSED: the baseline record is for a DIFFERENT harness."
    echo "    recorded $RECORDED"
    echo "    current  $HARNESS_DIGEST"
    echo "  Re-run LOCAL_STORE_PHASE=prove against the current harness."
    echo "FAIL local-store: baseline record does not match the current harness"
    exit 1
  fi
  echo "  baseline: proof and cover arms recorded for harness $(echo "$RECORDED" | cut -c1-16)"
  echo
fi
[ "$PHASE" = mutate ] || for T in dff_pdr16 latch_pdr; do
  if [ "$(cat "$OUT/$T.ok" 2>/dev/null)" = "$HARNESS_DIGEST" ]; then
    printf "  %-11s cached PASS for this harness, not repeated\n" "$T"
    continue
  fi
  run_task "$T"
  RC=$?
  NL=$(grep -c "Latch inferred" "$OUT/$T.log")
  case "$T" in latch_*) WANT=yes ;; *) WANT=no ;; esac
  if [ "$WANT" = yes ] && [ "$NL" -eq 0 ]; then
    echo "  $T: TOOL-ERROR no latch was inferred, so this is not a latch result"
    FAILED=1; BASE_OK=0; continue
  fi
  if [ "$WANT" = no ] && [ "$NL" -ne 0 ]; then
    echo "  $T: TOOL-ERROR latches inferred in the flip-flop arm; the arms are not distinct"
    FAILED=1; BASE_OK=0; continue
  fi
  if [ "$RC" -ne 0 ] || ! grep -q "returned PASS" "$OUT/$T.log"; then
    printf "  %-11s NOT PROVEN (rc=%s), see %s\n" "$T" "$RC" "$OUT/$T.log"
    grep -E "failed assertion|returned FAIL" "$OUT/$T.log" | head -3 | sed 's/^/      /'
    FAILED=1; BASE_OK=0
  else
    printf "  %-11s PROVEN UNBOUNDED by reachability, %s latch(es) inferred\n" "$T" "$NL"
    printf '%s' "$HARNESS_DIGEST" > "$OUT/$T.ok"
  fi
done

# ---- covers ----
[ "$PHASE" = mutate ] || echo
[ "$PHASE" = mutate ] || for T in dff_cover16 latch_cover; do
  if [ "$(cat "$OUT/$T.ok" 2>/dev/null)" = "$HARNESS_DIGEST" ]; then
    printf "  %-11s cached PASS for this harness, not repeated\n" "$T"
    continue
  fi
  run_task "$T"
  # The cover expectation depends on the DEPTH the task runs at, and pinning one number
  # for both arms would be wrong in one direction or the other. C5 covers an out-of-range
  # write being rejected: write_addr_i is five bits, so at DEPTH=32 it cannot exceed 31
  # and C5 has no witness, while at DEPTH=16 it can and C5 must be reached. Both counts
  # stay exact, so a cover going missing anywhere else still fails either way.
  case "$T" in
    *16) WANT_RE=8; WANT_UN=0
         WHY="all 8 covers reached; at DEPTH=16 the out-of-range write C5 has a witness" ;;
    *)   WANT_RE=7; WANT_UN=1
         WHY="7 reachable covers reached; the 1 unreachable is C5, with no witness at DEPTH=32 because a 5-bit address cannot exceed 31" ;;
  esac
  NUN=$(grep -c "Unreached cover statement" "$OUT/$T.log")
  NRE=$(grep "Reached cover statement in step" "$OUT/$T.log" \
        | grep -oE "gclk_local_fv\.sv:[0-9]+" | sort -u | wc -l)
  if [ "$NUN" -ne "$WANT_UN" ] || [ "$NRE" -ne "$WANT_RE" ]; then
    printf "  %-11s TOOL-ERROR %s of %s covers reached, %s unreached (expected %s)\n" \
           "$T" "$NRE" "$WANT_RE" "$NUN" "$WANT_UN"
    grep "Unreached cover statement" "$OUT/$T.log" | sed 's/.*at /      unreached at /' | head -7
    FAILED=1; BASE_OK=0
  else
    printf "  %-11s %s\n" "$T" "$WHY"
    printf "              (includes both independent-reset cases and the shared-payload case)\n"
    printf '%s' "$HARNESS_DIGEST" > "$OUT/$T.ok"
  fi
done

# ---- record the verified baseline, so a later mutate phase can rely on it ----
if [ "$PHASE" != mutate ]; then
  ALL_OK=1
  for T in dff_pdr16 latch_pdr dff_cover16 latch_cover; do
    [ "$(cat "$OUT/$T.ok" 2>/dev/null)" = "$HARNESS_DIGEST" ] || ALL_OK=0
  done
  if [ "$ALL_OK" -eq 1 ] && [ "$FAILED" -eq 0 ]; then
    printf '%s' "$HARNESS_DIGEST" > "$BASE_MARK"
  else
    rm -f "$BASE_MARK" 2>/dev/null
  fi
fi
if [ "$PHASE" = prove ]; then
  echo
  if [ "$FAILED" -ne 0 ]; then
    echo "FAIL local-store (prove phase): see the lines above"
    exit 1
  fi
  if [ "$ALL_OK" -eq 1 ]; then
    echo "PASS local-store (prove phase): all four arms hold for harness"
    echo "  $(echo "$HARNESS_DIGEST" | cut -c1-16). Run LOCAL_STORE_PHASE=mutate next;"
    echo "  nothing is claimed until the mutation sweep has run."
    exit 0
  fi
  echo "INCOMPLETE local-store (prove phase): no arm failed, but not all four have a"
  echo "  record for this harness yet. Re-run this phase to continue; completed arms are"
  echo "  cached and will not be repeated."
  for T in dff_pdr16 latch_pdr dff_cover16 latch_cover; do
    if [ "$(cat "$OUT/$T.ok" 2>/dev/null)" = "$HARNESS_DIGEST" ]; then
      printf "    %-11s recorded\n" "$T"
    else
      printf "    %-11s NOT yet recorded\n" "$T"
    fi
  done
  exit 2
fi

# ---- mutation ----
echo
if [ "$BASE_OK" -ne 1 ]; then
  echo "  mutation sweep NOT RUN: the baseline above does not hold, and a sweep over a"
  echo "  failing baseline reports every mutant as detected while measuring nothing."
  echo "FAIL local-store: baseline does not hold"
  exit 1
fi

echo "mutation control at DEPTH=32: each defect must make the LATCH proof fail"
run_mutant() {   # <name> <from> <to> <breaks> <expected assert source fragment>
  NAME="$1"; FROM="$2"; TO="$3"; BREAKS="$4"; EXPECT="$5"
  D="$MUT/$NAME"
  rm -rf "$D"; mkdir -p "$D"
  for f in $SRCS; do cp "$f" "$D/" || return 1; done
  python - "$D/pe_program_store_local.v" "$FROM" "$TO" <<'PY'
import sys
path, frm, to = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path, encoding="utf-8").read()
if s.count(frm) != 1:
    sys.stderr.write("MUTATION DID NOT APPLY: %d occurrences\n" % s.count(frm))
    sys.exit(3)
open(path, "w", encoding="utf-8", newline="\n").write(s.replace(frm, to, 1))
PY
  if [ $? -ne 0 ]; then
    printf "  %-26s TOOL-ERROR the mutation did not apply, so nothing was tested\n" "$NAME"
    FAILED=1; return 0
  fi
  cat > "$D/m.sby" <<'EOF'
[options]
mode bmc
depth 24
multiclock on

[engines]
smtbmc bitwuzla

[script]
read -formal pe_program_bank.v
read -formal pe_program_store_local.v
read -formal gclk_local_fv.sv
chparam -set DEPTH 32 -set USE_LATCHES 1 gclk_local_fv
prep -top gclk_local_fv
check -assert

[files]
pe_program_bank.v
pe_program_store_local.v
gclk_local_fv.sv
EOF
  ( cd "$D" && sby.exe -f m.sby ) > "$OUT/mut_$NAME.log" 2>&1
  MRC=$?
  if grep -q "DONE (FAIL" "$OUT/mut_$NAME.log"; then
    # Confirm the NAMED failing assertion really is the property this mutant declares,
    # by reading that line back out of the harness source rather than trusting a line
    # number recorded here, which would rot the moment the harness is edited.
    LINES=$(grep "failed assertion" "$OUT/mut_$NAME.log" \
            | grep -oE "gclk_local_fv\.sv:[0-9]+" | cut -d: -f2 | sort -un)
    HIT=""
    for L in $LINES; do
      if sed -n "${L}p" formal/gclk_local_fv.sv | grep -qF "$EXPECT"; then HIT="$L"; break; fi
    done
    if [ -n "$HIT" ]; then
      printf "  %-26s DETECTED at %s:%s, the expected property (%s)\n" \
             "$NAME" "gclk_local_fv.sv" "$HIT" "$BREAKS"
    else
      printf "  %-26s DETECTED but by an UNEXPECTED property (lines %s); expected source\n" \
             "$NAME" "$(echo $LINES | tr '\n' ' ')"
      printf "                             containing: %s\n" "$EXPECT"
      FAILED=1
    fi
    return 0
  fi
  # Survived, or the run errored. Decide why with a proof, not a judgement.
  if ! grep -q "DONE (PASS" "$OUT/mut_$NAME.log"; then
    V=$(grep -oE "DONE \([A-Z]+" "$OUT/mut_$NAME.log" | tail -1 | sed 's/DONE (//')
    printf "  %-26s TOOL-ERROR neither FAIL nor PASS (verdict %s), see %s\n" \
           "$NAME" "${V:-none}" "$OUT/mut_$NAME.log"
    FAILED=1; return 0
  fi
  {
    echo "read_verilog -sv -DSYNTHESIS src/pe_program_bank.v"
    echo "read_verilog -sv -DSYNTHESIS src/pe_program_store_local.v"
    echo "prep -top pe_program_store_local -flatten"
    echo "memory_map"
    echo "async2sync"
    echo "opt -full"
    echo "design -stash gold"
    echo "read_verilog -sv -DSYNTHESIS $D/pe_program_bank.v"
    echo "read_verilog -sv -DSYNTHESIS $D/pe_program_store_local.v"
    echo "prep -top pe_program_store_local -flatten"
    echo "memory_map"
    echo "async2sync"
    echo "opt -full"
    echo "design -stash gate"
    echo "design -reset"
    echo "design -copy-from gold -as gold pe_program_store_local"
    echo "design -copy-from gate -as gate pe_program_store_local"
    echo "equiv_make gold gate equiv"
    echo "hierarchy -top equiv"
    echo "equiv_simple -seq 8"
    echo "equiv_induct -seq 8"
    echo "equiv_status -assert"
  } > "$OUT/eq_$NAME.ys"
  yosys.exe -s "$OUT/eq_$NAME.ys" > "$OUT/eq_$NAME.log" 2>&1
  EQRC=$?
  NC=$(grep -oE "Found [0-9]+ .equiv cells in equiv" "$OUT/eq_$NAME.log" | tail -1 | grep -oE "[0-9]+" | head -1)
  if [ "$EQRC" -eq 0 ] && grep -q "Equivalence successfully proven" "$OUT/eq_$NAME.log"; then
    printf "  %-26s EQUIVALENT, proven over %s nodes: no property could detect it\n" "$NAME" "${NC:-?}"
  else
    printf "  %-26s MISSED: survived and is NOT proven equivalent -- a real gap (%s)\n" "$NAME" "$BREAKS"
    FAILED=1
  fi
}

run_mutant bank_writes_on_any_pending \
  ".clk_i(clk_i), .write_enable_i(pending_q[channel] && !write_bank_q)," \
  ".clk_i(clk_i), .write_enable_i((|pending_q) && !write_bank_q)," \
  "LS2C: one channel's pending write would enable the OTHER channel's bank" \
  "assert (fetch_data_1 == p_fetch_data_1);"
run_mutant read_ignores_local_reset \
  "assign fetch_data_0_o = !local_reset_n ? 16'b0 : (fetch_bank ? data_1 : data_0);" \
  "assign fetch_data_0_o = (fetch_bank ? data_1 : data_0);" \
  "LS7: a locally reset channel would not read zero" \
  "assert (fetch_data_0 == 16'b0);"
run_mutant accept_ignores_liveness \
  "assign write_accept_o = channel_live[write_channel_i] && write_valid_i &&" \
  "assign write_accept_o = reset_n_i && write_valid_i &&" \
  "LS3: a locally reset channel could be written" \
  "assert (p_live[p_write_channel]);"
run_mutant promote_ignores_pending \
  "staging_locked_i[channel] && !pending_q[channel];" \
  "staging_locked_i[channel];" \
  "LS5: a promotion would be accepted with the channel's own write in flight" \
  "assert (!p_m_pending_"
# This one exists to show LS2D earns its place. It sends writes to the ACTIVE bank
# instead of the staging bank, so a write moves what the channel is reading. LS2C cannot
# see it, because LS2C excuses exactly the steps where the victim has its own write
# pending; only the strict form catches it.
run_mutant write_hits_active_bank \
  "write_bank_q <= !active_bank_q[write_channel_i];" \
  "write_bank_q <= active_bank_q[write_channel_i];" \
  "LS2D: a write would land in the ACTIVE bank and move what the channel reads" \
  "assert (fetch_data_1 == p_fetch_data_1);"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS local-store: the DEPLOYED store pe_program_store_local is proven UNBOUNDED"
  echo "  at DEPTH=32 on the latch variant, with cross-channel isolation stated in"
  echo "  CONTINUOUS time and both channel resets free, both independent-reset covers and"
  echo "  the shared-payload cover reached, and every injected defect detected by a NAMED"
  echo "  failing property or proven equivalent."
  echo "  The flip-flop control arm runs at DEPTH=16 for reproducibility; see the sby file."
  echo "  ONE ENGINE ONLY: see the header. This is logic, NOT latch physical timing."
else
  echo "FAIL local-store: see the lines above"
  exit 1
fi
