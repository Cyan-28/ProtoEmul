#!/bin/sh
# Unbounded proof of the storage properties for the LATCH variant, under clk2fflogic.
#
# WHAT GAP THIS CLOSES
# --------------------
# formal/store.sby proves SP1 to SP6 unbounded for the FLIP-FLOP variant, but runs the
# latch variant bounded only (latch_bmc, depth 8) with SP1, SP2 and SP6 switched off via
# USE_PAST_PROPS=0. The reason is real: under `multiclock on`, $past means "previous
# GLOBAL timestep" rather than "previous posedge", so every posedge-relative property is
# misaligned. Section 11 item 6 records the consequence -- the latch variant is the only
# storage candidate that both holds the I2C programs and clears the section 8.2 gate
# (4r.6), and it had the weakest proof of the three.
#
# formal/gclk_store_fv.sv restates the same six properties with no $past at all, using
# one-step-delayed copies for pre-edge values. See that file for the alignment, which was
# MEASURED on a throwaway one-flop model rather than assumed, after two wrong guesses.
#
# FOUR CHECKS, NONE OF THEM OPTIONAL
# ----------------------------------
#  1. THE DFF CONTROL ARM. The same properties, same harness, same multiclock mode, run
#     against the flip-flop variant, whose verdict is already known independently from
#     store.sby. It must pass. This arm is what caught both earlier misalignments, each
#     of which would otherwise have become a latch claim.
#  2. LATCH INFERENCE. The latch tasks must actually infer latches and the flip-flop
#     tasks must infer none. Without this the "latch" result could be a second flip-flop
#     run under a different parameter name, which would prove nothing about latches.
#  3. COVERS REACHED. The design clock is a FREE signal here, so a trace in which it
#     never rises satisfies every edge-guarded assertion vacuously. All seven covers must
#     be reached in both variants. The count is taken with the Unreached-contains-reached
#     trap handled, which silently inverted a cover count elsewhere in this project.
#  4. MUTATION. Three defects are injected into copies of the RTL and the latch proof
#     must FAIL on each. Production sources are never modified. The baseline is checked
#     FIRST, because a mutation sweep over an already-failing baseline reports every
#     mutant as detected while measuring nothing.
#
# The sby file and harness are named gclk_store*, NOT store_gclk*, on purpose. sby derives its
# working directory from the file basename, and run_all.sh group 9 clears formal/store_*/
# before running store.sby. Working directories called store_gclk_* matched that glob,
# so group 9 tried to delete them and then failed with "Directory already exists, use -f"
# when a OneDrive file lock (1b) stopped the removal. Renaming moves them out of the way.
# The harness file was renamed for the same reason and one worse: clearing those stale
# directories with "rm -rf formal/store_gclk_*" also matched formal/store_gclk_fv.sv and
# deleted the harness itself. Nothing under formal/ should share a prefix with an sby
# working directory.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/gclkstore
MUT=build/claude/gclkmut
mkdir -p "$OUT" "$MUT"
rm -f "$OUT"/*.log 2>/dev/null
FAILED=0

if ! command -v sby >/dev/null 2>&1; then
  echo "SKIP store-gclk: sby is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/store_gclk_formal.sh"
  exit 0
fi
# sby, yosys-smtbmc and eqy are unsigned console-script stubs that Device Guard
# intermittently refuses on this host (1b). A blocked tool is SKIPPED, never reported as
# a design result either way.
if ! sby --version >/dev/null 2>&1; then
  echo "SKIP store-gclk: sby is present but will not execute (Device Guard, see 1b)."
  exit 0
fi

SRCS="src/pe_program_bank.v src/pe_program_store.v formal/gclk_store_fv.sv"
echo "latch storage, unbounded: SP1 to SP6 under clk2fflogic with no \$past"
echo "  $(sby --version 2>&1 | head -1)"
for f in $SRCS; do
  printf "  %-34s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"
done
echo

# ---- 1 and 2: the four baseline tasks, with the latch-inference guard ----
for T in dff_prove dff_cover latch_prove latch_cover dff_prove32 dff_cover32 latch_prove32 latch_cover32; do
  rm -rf "formal/gclk_store_$T" 2>/dev/null
# A OneDrive lock can stop a previous working directory being removed, and sby -f does
# NOT recover from that: it aborts with "already exists, use -f to overwrite" even though
# -f was given (1b). So the removal is best-effort and the prefix is made UNIQUE per run,
# which means a stuck directory can never block a new one.
  rm -rf "build/claude/sby/gclkstore_${T}_"* 2>/dev/null
  ( cd formal && sby -f --prefix "../build/claude/sby/gclkstore_${T}_$$" gclk_store.sby "$T" ) > "$OUT/$T.log" 2>&1
  RC=$?
  VERDICT=$(grep -oE "DONE \((PASS|FAIL|UNKNOWN|ERROR)" "$OUT/$T.log" | tail -1 | sed 's/DONE (//')
  NLATCH=$(grep -c "Latch inferred" "$OUT/$T.log")

  case "$T" in
    latch_*) WANT_LATCH=yes ;;
    *)       WANT_LATCH=no  ;;
  esac
  if [ "$WANT_LATCH" = yes ] && [ "$NLATCH" -eq 0 ]; then
    echo "  $T: TOOL-ERROR no latch was inferred, so this is not a latch result"
    FAILED=1; continue
  fi
  if [ "$WANT_LATCH" = no ] && [ "$NLATCH" -ne 0 ]; then
    echo "  $T: TOOL-ERROR latches inferred in the flip-flop arm, so the two arms are"
    echo "      not actually different and the control proves nothing"
    FAILED=1; continue
  fi

  # C4 covers an out-of-range write being rejected. At DEPTH=32 that is unreachable BY
  # CONSTRUCTION: write_addr_i is 5 bits, so it cannot exceed 31, and the reject path for
  # an out-of-range address therefore has no witness. That is a fact about the interface
  # at depth 32, not a gap. Both counts are pinned exactly, so a cover going missing
  # anywhere else still fails.
  case "$T" in
    *32) WANT_COVERS=6; WANT_UNREACHED=1 ;;
    *)   WANT_COVERS=7; WANT_UNREACHED=0 ;;
  esac

  case "$T" in
    *prove*)
      if [ "$RC" -ne 0 ] || [ "${VERDICT:-none}" != PASS ]; then
        printf "  %-13s %s (rc=%s), see %s
" "$T" "${VERDICT:-no verdict}" "$RC" "$OUT/$T.log"
        grep -E "failed assertion" "$OUT/$T.log" | head -4 | sed 's/^/        /'
        FAILED=1; continue
      fi
      BASE=$(grep -c "returned pass for basecase" "$OUT/$T.log")
      IND=$(grep -c "returned pass for induction" "$OUT/$T.log")
      if [ "$BASE" -ne 1 ] || [ "$IND" -ne 1 ]; then
        echo "  $T: TOOL-ERROR PASS without both a basecase and an induction pass"
        FAILED=1; continue
      fi
      printf "  %-13s PROVEN unbounded (basecase + k-induction), %s latch(es) inferred
"              "$T" "$NLATCH"
      ;;
    *cover*)
      # A cover task exits NON-ZERO whenever any cover is unreached, and at DEPTH=32 one
      # is unreachable by construction, so this arm is judged on the counts rather than
      # on the exit status. Two counting traps, both of which bit during this work:
      #  1. "Unreached cover statement" CONTAINS "reached cover statement", so a naive
      #     grep scores the unreachable ones as reached. The pattern anchors on
      #     "Reached ... in step", capital R, which "Unreached" cannot match.
      #  2. sby SUMMARY lines omit some covers that were in fact reached: with all seven
      #     reached the summary listed only six. The per-step PROGRESS lines are counted
      #     instead, deduplicated by source location.
      NUN=$(grep -c "Unreached cover statement" "$OUT/$T.log")
      NRE=$(grep "Reached cover statement in step" "$OUT/$T.log" | grep -oE "gclk_store_fv\.sv:[0-9]+" | sort -u | wc -l)
      if [ "$NUN" -ne "$WANT_UNREACHED" ] || [ "$NRE" -ne "$WANT_COVERS" ]; then
        printf "  %-13s TOOL-ERROR %s of %s covers reached, %s unreached (expected %s)
"                "$T" "$NRE" "$WANT_COVERS" "$NUN" "$WANT_UNREACHED"
        grep "Unreached cover statement" "$OUT/$T.log" | sed 's/.*at /        unreached at /' | head -7
        FAILED=1; continue
      fi
      if [ "$WANT_UNREACHED" -eq 0 ]; then
        printf "  %-13s all %s covers reached, so no assertion above is vacuous
" "$T" "$WANT_COVERS"
      else
        printf "  %-13s %s covers reached; the %s unreachable one is C4, which has no
"                "$T" "$WANT_COVERS" "$WANT_UNREACHED"
        printf "                witness at this depth because a 5-bit address cannot exceed 31
"
      fi
      ;;
  esac
done

# ---- 4: mutation control ----
echo
if [ "$FAILED" -ne 0 ]; then
  echo "  mutation sweep NOT RUN: the baseline above does not hold, and a sweep over a"
  echo "  failing baseline reports every mutant as detected while measuring nothing."
  echo "FAIL store-gclk: baseline does not hold"
  exit 1
fi

echo "mutation control at DEPTH=32: each defect must make the LATCH proof fail"
# name | file | exact line to replace | replacement
run_mutant() {
  NAME="$1"; TARGET="$2"; FROM="$3"; TO="$4"; BREAKS="$5"
  D="$MUT/$NAME"
  rm -rf "$D"; mkdir -p "$D"
  cp src/pe_program_bank.v src/pe_program_store.v formal/gclk_store_fv.sv "$D/" || return 1
  python - "$D/$TARGET" "$FROM" "$TO" <<'PY'
import sys
path, frm, to = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path, encoding="utf-8").read()
n = s.count(frm)
if n != 1:
    sys.stderr.write("MUTATION DID NOT APPLY: %d occurrences\n" % n)
    sys.exit(3)
open(path, "w", encoding="utf-8", newline="\n").write(s.replace(frm, to, 1))
PY
  if [ $? -ne 0 ]; then
    printf "  %-22s TOOL-ERROR the mutation did not apply, so nothing was tested\n" "$NAME"
    FAILED=1; return 0
  fi
  cat > "$D/m.sby" <<EOF
[options]
mode prove
depth 12
multiclock on

[engines]
smtbmc bitwuzla

[script]
read -formal pe_program_bank.v
read -formal pe_program_store.v
read -formal gclk_store_fv.sv
chparam -set DEPTH 32 -set USE_LATCHES 1 gclk_store_fv
prep -top gclk_store_fv
check -assert

[files]
pe_program_bank.v
pe_program_store.v
gclk_store_fv.sv
EOF
  ( cd "$D" && sby -f m.sby ) > "$OUT/mut_$NAME.log" 2>&1
  V=$(grep -oE "DONE \((PASS|FAIL|UNKNOWN|ERROR)" "$OUT/mut_$NAME.log" | tail -1 | sed 's/DONE (//')
  if [ "${V:-none}" = FAIL ]; then
    # Anchor on the failed-assertion line. Grepping the log for the first occurrence of
    # the filename picked up a wire declaration instead, so all three mutants appeared to
    # fail at the same irrelevant line.
    WHICH=$(grep "failed assertion" "$OUT/mut_$NAME.log"             | grep -oE "gclk_store_fv\.sv:[0-9]+" | head -1)
    printf "  %-22s DETECTED (breaks %s, first failure at %s)\n" "$NAME" "$BREAKS" "${WHICH:-unknown}"
  else
    printf "  %-22s MISSED: verdict %s -- the proof does not depend on this logic\n" \
           "$NAME" "${V:-none}"
    FAILED=1
  fi
}

run_mutant pending_any_channel pe_program_store.v \
  "assign pending_here = write_pending_q && (write_channel_q == channel);" \
  "assign pending_here = write_pending_q;" \
  "SP2, cross-channel isolation"

run_mutant pending_on_valid pe_program_store.v \
  "write_pending_q <= write_accept_o;" \
  "write_pending_q <= write_valid_i;" \
  "SP6, pending implies accepted"

run_mutant promote_unqualified pe_program_store.v \
  "active_bank_q <= active_bank_q ^ promote_accept_o;" \
  "active_bank_q <= active_bank_q ^ promote_i;" \
  "SP1, pointer moves only on acceptance"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS store-gclk: SP1 to SP6 proven UNBOUNDED for the latch variant under"
  echo "  clk2fflogic, with the flip-flop control arm passing, all reachable covers reached in"
  echo "  both arms, and 3 of 3 injected defects detected."
else
  echo "FAIL store-gclk: see the lines above"
  exit 1
fi
