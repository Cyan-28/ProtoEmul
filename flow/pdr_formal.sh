#!/bin/sh
# Unbounded proofs, by property-directed reachability, for the three harnesses that
# blocks.sby runs BOUNDED only: the input synchroniser, the image loader and the
# activation controller.
#
# WHY THESE THREE, AND WHY NOW
# ----------------------------
# Nothing about the harnesses or the properties changes here. The same files, the same
# sources, the same property sets -- only the ENGINE and the MODE. blocks.sby runs them
# as bmc at depths 14, 14 and 16; `abc pdr` discharges all three unbounded.
#
# The reason this was not tried earlier is that k-induction was the only prove engine in
# use, and k-induction fails on harnesses like these for reasons that are about the
# proof method rather than the design: it begins from an arbitrary state, including
# states the design cannot reach, and a harness that cannot read the DUT's internal
# registers cannot constrain them. Reachability derives its own inductive invariant over
# the whole model, internals included, so it establishes exactly the facts k-induction
# had to be told and could not be. 4b records the DIV case in detail; these three are
# the same situation.
#
# WHAT IS AT STAKE
# ----------------
# The image loader is the P8 admission gate -- the block the whole swap contract rests
# on, since nothing may be offered as a ready image unless it was completely and
# correctly transferred. Moving it from "bounded to depth 14" to unbounded is the most
# consequential of the three.
#
# CONTROLS, NONE OPTIONAL
# -----------------------
#  - COVER. Every cover statement in each harness must be reached, or the assertions
#    could be holding over scenarios the harness never enters. Counts are pinned
#    exactly: 5, 8 and 7.
#  - MUTATION. Three defects per block are injected into copies of the production RTL and
#    the PDR proof must reject each. A proof engine that cannot fail is not evidence.
#    Production sources are never modified. Each baseline is checked BEFORE its own
#    sweep, because a sweep over an already-failing baseline reports every mutant as
#    detected while measuring nothing.
#
#    A SURVIVING MUTANT IS NOT WAVED THROUGH. It is equivalence-checked against the
#    original RTL, whole-module, and only a mutant PROVEN equivalent is excused -- in
#    which case it could not be detected by any property, because the design it produces
#    behaves identically. Anything else is a genuine coverage gap and fails the run. The
#    classification is therefore earned on every run rather than asserted once in a
#    comment, which is the only way it stays true as the RTL changes.
#
#    This is not hypothetical. Two mutants survived the first sweep. One, dropping the
#    index check from the loader's word_ok guard, was a REAL GAP: no property constrained
#    where an accepted word lands, which matters because the CRC is computed over the
#    data stream and is independent of the index. LD11 was added and it is now detected.
#    The other, dropping guard_held from activation_success_o, is proven EQUIVALENT: the
#    activation FSM reaches CHECK only through boundary_capture_o, which is what drives
#    pe_safe_drain into HELD, so the term is redundant. AC15 was added anyway, because
#    "success only at a captured boundary" deserves to be stated even where the RTL
#    happens to imply it.
#
# ONE ENGINE, STATED PLAINLY
# --------------------------
# No second unbounded engine corroborates these. k-induction cannot, for the reason
# above, and `avy` -- the other unbounded engine in the OSS CAD Suite -- does not execute
# on this host: empty log, empty trace, "Could not determine engine status". So a single
# engine carries these results, with the cover runs and the mutation sweeps as the
# controls. A second implementation agreeing would make them stronger.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/pdrformal
MUT=build/claude/pdrmut
mkdir -p "$OUT" "$MUT"
rm -f "$OUT"/*.log 2>/dev/null
FAILED=0

if ! command -v sby.exe >/dev/null 2>&1; then
  echo "SKIP pdr-formal: sby.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/pdr_formal.sh"
  exit 0
fi
if ! sby.exe --version >/dev/null 2>&1; then
  echo "SKIP pdr-formal: sby is present but will not execute (Device Guard, see 1b)."
  exit 0
fi

echo "unbounded by reachability: input sync, image loader, activation controller"
echo "  $(sby.exe --version 2>&1 | head -1)"
for f in src/pe_input_sync.v formal/inputsync_fv.sv \
         src/pe_image_loader.v formal/loader_fv.sv \
         src/pe_safe_drain.v src/pe_activation.v formal/activation_fv.sv; do
  printf "  %-30s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"
done
echo

# Solver working directories go under build/, never beside the sources: nothing in
# formal/ should share a prefix with an sby working directory (4g).
run_task() {   # <sbyfile> <prefix> <task>
# A OneDrive lock can stop a previous working directory being removed, and sby -f does
# NOT recover from that: it aborts with "already exists, use -f to overwrite" even though
# -f was given (1b). So the removal is best-effort and the prefix is made UNIQUE per run,
# which means a stuck directory can never block a new one.
  rm -rf "build/claude/sby/$2_$3" "build/claude/sby/$2_$3_"* 2>/dev/null
  ( cd formal && sby.exe -f --prefix "../build/claude/sby/$2_$3_$$" "$1" "$3" ) \
      > "$OUT/$3.log" 2>&1
  return $?
}

# ---- baselines: unbounded by PDR ----
BASE_OK=1
for spec in "sync_pdr:input synchroniser" "ldr_pdr:image loader, the P8 gate" "act_pdr:activation controller"; do
  T=${spec%%:*}; WHAT=${spec#*:}
  run_task pdrsweep.sby pdrsweep "$T"
  RC=$?
  if [ "$RC" -ne 0 ] || ! grep -q "returned PASS" "$OUT/$T.log"; then
    printf "  %-9s NOT PROVEN (rc=%s) -- %s, see %s\n" "$T" "$RC" "$WHAT" "$OUT/$T.log"
    grep -E "failed assertion|returned FAIL" "$OUT/$T.log" | head -3 | sed 's/^/      /'
    FAILED=1; BASE_OK=0
  else
    printf "  %-9s PROVEN UNBOUNDED -- %s\n" "$T" "$WHAT"
  fi
done

# ---- covers: pinned counts, with the Unreached-contains-reached trap handled ----
echo
for spec in "sync_cover:inputsync_fv:5" "ldr_cover:loader_fv:8" "act_cover:activation_fv:7"; do
  T=$(echo "$spec" | cut -d: -f1); H=$(echo "$spec" | cut -d: -f2); WANT=$(echo "$spec" | cut -d: -f3)
  run_task blocks.sby blocks "$T"
  NUN=$(grep -c "Unreached cover statement" "$OUT/$T.log")
  NRE=$(grep "Reached cover statement in step" "$OUT/$T.log" \
        | grep -oE "$H\.sv:[0-9]+" | sort -u | wc -l)
  if [ "$NUN" -ne 0 ] || [ "$NRE" -ne "$WANT" ]; then
    printf "  %-11s TOOL-ERROR %s of %s covers reached, %s unreached\n" "$T" "$NRE" "$WANT" "$NUN"
    grep "Unreached cover statement" "$OUT/$T.log" | sed 's/.*at /      unreached at /' | head -8
    FAILED=1; BASE_OK=0
  else
    printf "  %-11s all %s covers reached, so no assertion above is vacuous\n" "$T" "$WANT"
  fi
done

# ---- mutation ----
echo
if [ "$BASE_OK" -ne 1 ]; then
  echo "  mutation sweep NOT RUN: a baseline above does not hold, and a sweep over a"
  echo "  failing baseline reports every mutant as detected while measuring nothing."
  echo "FAIL pdr-formal: baseline does not hold"
  exit 1
fi

echo "mutation control by BMC: each defect must fail its NAMED property"
# run_mutant <name> <harness top> <depth> <srclist> <target file> <rtl top> <from> <to> <breaks>
#   srclist  - every file the harness needs, RTL and harness together
#   rtl top  - the RTL module being mutated, used for the equivalence check on a survivor
run_mutant() {
  NAME="$1"; TOP="$2"; DEPTH="$3"; SRCS="$4"; TARGET="$5"; RTLTOP="$6"
  FROM="$7"; TO="$8"; BREAKS="$9"; shift 9; EXPECT="$1"
  D="$MUT/$NAME"
  rm -rf "$D"; mkdir -p "$D"
  for f in $SRCS; do cp "$f" "$D/" || return 1; done
  python - "$D/$(basename "$TARGET")" "$FROM" "$TO" <<'PY'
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
  {
    echo "[options]"
    echo "mode bmc"
    echo "depth $DEPTH"
    echo
    echo "[engines]"
    echo "smtbmc bitwuzla"
    echo
    echo "[script]"
    for f in $SRCS; do echo "read -formal $(basename "$f")"; done
    echo "prep -top $TOP"
    echo "check -assert"
    echo
    echo "[files]"
    for f in $SRCS; do echo "$(basename "$f")"; done
  } > "$D/m.sby"
  ( cd "$D" && sby.exe -f m.sby ) > "$OUT/mut_$NAME.log" 2>&1
  # BMC, not PDR, for the refutation arm. GPT's 5 October review pointed out that
  # matching abc pdr's "returned FAIL" text established only that the engine refuted
  # something: sby then exits ERROR 16 because witness replay fails with
  #   yosys-witness aiw2yw ... signal mismatch for dut.execution_enable_i[0]
  # so there is no replayable counterexample and no statement of WHICH property broke.
  # Detecting a mutant needs a counterexample, not unbounded reachability, and BMC gives
  # one: a native FAIL verdict naming the failing assertion. Each mutant declares the
  # property it should break and that name is checked against the harness source, so the
  # check cannot rot when the harness is edited.
  if grep -q "DONE (FAIL" "$OUT/mut_$NAME.log"; then
    HARN=$(basename "$(echo $SRCS | tr ' ' '\n' | grep '_fv\.sv$' | head -1)")
    LINES=$(grep "failed assertion" "$OUT/mut_$NAME.log" \
            | grep -oE "$HARN:[0-9]+" | cut -d: -f2 | sort -un)
    HIT=""
    for L in $LINES; do
      if sed -n "${L}p" "formal/$HARN" | grep -qF "$EXPECT"; then HIT="$L"; break; fi
    done
    if [ -n "$HIT" ]; then
      printf "  %-26s DETECTED at %s:%s, the expected property (%s)\n" \
             "$NAME" "$HARN" "$HIT" "$BREAKS"
    else
      printf "  %-26s DETECTED but by an UNEXPECTED property (lines %s); expected source\n" \
             "$NAME" "$(echo $LINES | tr '\n' ' ')"
      printf "                             containing: %s\n" "$EXPECT"
      FAILED=1
    fi
    return 0
  fi

  # Survived. Decide WHY, with a proof rather than a judgement: is the mutated RTL
  # equivalent to the original? Only the RTL files are compared, not the harness.
  RTLS=""
  for f in $SRCS; do
    case "$f" in src/*) RTLS="$RTLS $f" ;; esac
  done
  {
    for f in $RTLS; do echo "read_verilog -sv -DSYNTHESIS $f"; done
    echo "prep -top $RTLTOP -flatten"
    echo "memory_map"
    echo "async2sync"
    echo "opt -full"
    echo "design -stash gold"
    for f in $RTLS; do echo "read_verilog -sv -DSYNTHESIS $D/$(basename "$f")"; done
    echo "prep -top $RTLTOP -flatten"
    echo "memory_map"
    echo "async2sync"
    echo "opt -full"
    echo "design -stash gate"
    echo "design -reset"
    echo "design -copy-from gold -as gold $RTLTOP"
    echo "design -copy-from gate -as gate $RTLTOP"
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
    printf "  %-26s EQUIVALENT, proven over %s nodes: no property could detect it\n" \
           "$NAME" "${NC:-?}"
  else
    printf "  %-26s MISSED: survived and is NOT proven equivalent, so this is a real\n" "$NAME"
    printf "                             coverage gap -- %s\n" "$BREAKS"
    FAILED=1
  fi
}

SYNC_SRC="src/pe_input_sync.v formal/inputsync_fv.sv"
LDR_SRC="src/pe_image_loader.v formal/loader_fv.sv"
ACT_SRC="src/pe_safe_drain.v src/pe_activation.v formal/activation_fv.sv"

run_mutant sync_bypass_stage1 inputsync_fv 14 "$SYNC_SRC" src/pe_input_sync.v pe_input_sync \
  "synced_q<=meta_q;" "synced_q<=asynchronous_i;" \
  "IN4 and IN6: the second stage would sample the pin directly" \
  'assert (levels == $past(m_stage1))'
run_mutant sync_ready_one_early inputsync_fv 14 "$SYNC_SRC" src/pe_input_sync.v pe_input_sync \
  "assign ready_o=reset_n_i && !rearm_i && settled_q[1];" \
  "assign ready_o=reset_n_i && !rearm_i && settled_q[0];" \
  "IN5: readiness would appear one edge after a rearm" \
  "assert (!ready"
run_mutant sync_rearm_no_discard inputsync_fv 14 "$SYNC_SRC" src/pe_input_sync.v pe_input_sync \
  "if(rearm_i) settled_q<=0;" "if(1'b0) settled_q<=0;" \
  "IN5: a rearm would not discard queued observations" \
  "assert (!ready"

run_mutant ldr_ready_without_crc loader_fv 14 "$LDR_SRC" src/pe_image_loader.v pe_image_loader \
  "wire finish_ok = loading_q && target_matches && count_q == IMAGE_WORDS && crc_q == expected_crc_q;" \
  "wire finish_ok = loading_q && target_matches && count_q == IMAGE_WORDS;" \
  "LD1 and LD9: an image would be offered ready on a CRC mismatch" \
  "assert (crc == shadow_expected)"
run_mutant ldr_ready_short_image loader_fv 14 "$LDR_SRC" src/pe_image_loader.v pe_image_loader \
  "wire finish_ok = loading_q && target_matches && count_q == IMAGE_WORDS && crc_q == expected_crc_q;" \
  "wire finish_ok = loading_q && target_matches && crc_q == expected_crc_q;" \
  "LD1 and LD2: an incomplete image would be offered ready" \
  "assert (words_accepted =="
run_mutant ldr_word_out_of_order loader_fv 14 "$LDR_SRC" src/pe_image_loader.v pe_image_loader \
  "wire word_ok = loading_q && target_matches && count_q < IMAGE_WORDS && word_index_i == count_q;" \
  "wire word_ok = loading_q && target_matches && count_q < IMAGE_WORDS;" \
  "LD2: words could be written out of order" \
  "assert (write_index == words_accepted)"

run_mutant act_success_unheld activation_fv 16 "$ACT_SRC" src/pe_activation.v pe_activation \
  "(state_q == CHECK) && guard_held &&" "(state_q == CHECK) &&" \
  "AC1 and AC2: success would not require the guard to be held" \
  "assert (held)"
run_mutant act_commit_no_lock activation_fv 16 "$ACT_SRC" src/pe_activation.v pe_activation \
  "((!cold && (state_q != RUN)) || commit_accept_o || error_o);" \
  "((!cold && (state_q != RUN)) || error_o);" \
  "AC7: accepting a commit would not lock staging" \
  "assert (staging_locked)"
run_mutant act_ignore_resident_tag activation_fv 16 "$ACT_SRC" src/pe_activation.v pe_activation \
  "wire resident_ok = selection_ok && resident_valid_i && (resident_tag_i == tag_q);" \
  "wire resident_ok = selection_ok && resident_valid_i;" \
  "AC1: release would ignore the resident tag" \
  "assert (resident_tag == expected_tag_out)"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS pdr-formal: input sync, image loader and activation controller all proven"
  echo "  UNBOUNDED by reachability, 20 of 20 covers reached, and every injected defect"
  echo "  either detected or PROVEN EQUIVALENT to the original RTL."
  echo "  ONE ENGINE ONLY: see the header for why nothing corroborates these proofs."
else
  echo "FAIL pdr-formal: see the lines above"
  exit 1
fi
