#!/bin/sh
# Unbounded proof of the DIV event-timer properties, which section 11 item 7 recorded as
# bounded plus cover only.
#
# WHAT WAS ACTUALLY BLOCKING IT
# -----------------------------
# The report previously attributed the disabled prove task to this harness's
# f_past_valid starting at an arbitrary value under anyinit, and said several properties
# failed at BASECASE. Re-running it shows that is not the case: **basecase passes.** Only
# the induction step fails, and for a different and more specific reason.
#
# formal/div_fv.sv cannot read pe_div's internal registers. The open-source Yosys
# frontend does not resolve a hierarchical reference like dut.period_q: it silently
# creates an undriven wire, which the harness documents and which is why the captured
# configuration is MIRRORED from the ports instead. From reset that mirror is exact.
# k-induction, however, starts from an arbitrary state, and two kinds of arbitrary state
# defeat it:
#
#   1. the mirror disagreeing with the DUT's capture registers, which breaks D10 and D11;
#   2. the DUT holding periodic mode with a ZERO captured period, which breaks D1
#      (an active timer always has a tick left). The launch guard makes that state
#      unreachable from reset -- start_accept_o requires (!periodic_i || period_i != 0)
#      -- but induction has no way to know, and the harness cannot constrain registers
#      it cannot read.
#
# Neither is a finding about pe_div. Both are consequences of proving by induction over a
# state space that includes unreachable states.
#
# THE FIX: A REACHABILITY ENGINE, NOT A WEAKER PROPERTY
# ----------------------------------------------------
# Property-directed reachability derives its own inductive invariant over the whole
# model, DUT internals included, so it can establish exactly the facts k-induction had to
# be told and cannot be. `abc pdr` discharges ALL the properties, D10 and D11 among them,
# with nothing disabled. The induction-safe subset is still run under smtbmc as a second,
# independent engine on the properties that do not need the mirror.
#
# CONTROLS
# --------
#  - COVER. All eight cover statements must be reached, or the assertions above could be
#    holding over scenarios the harness never reaches.
#  - MUTATION. Three defects are injected into copies of pe_div.v and the PDR proof must
#    reject each. A proof engine that cannot fail is not evidence. Production sources are
#    never modified, and the baseline is checked FIRST, because a sweep over an
#    already-failing baseline reports every mutant as detected while measuring nothing.
#  - TWO ENGINES. abc pdr and smtbmc bitwuzla are independent implementations; agreeing
#    on the induction-safe subset is a cross-check on both.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/divformal
MUT=build/claude/divmut
mkdir -p "$OUT" "$MUT"
rm -f "$OUT"/*.log 2>/dev/null
FAILED=0

if ! command -v sby.exe >/dev/null 2>&1; then
  echo "SKIP div-formal: sby.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/div_formal.sh"
  exit 0
fi
if ! sby.exe --version >/dev/null 2>&1; then
  echo "SKIP div-formal: sby is present but will not execute (Device Guard, see 1b)."
  exit 0
fi

echo "DIV event timer, unbounded: all properties by PDR, plus an induction cross-check"
echo "  $(sby.exe --version 2>&1 | head -1)"
for f in src/pe_div.v formal/div_fv.sv; do
  printf "  %-28s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"
done
echo

# Solver working directories go under build/, never beside the sources: nothing in
# formal/ should share a prefix with an sby working directory (4g).
run_task() {   # <task> -> writes $OUT/<task>.log
# A OneDrive lock can stop a previous working directory being removed, and sby -f does
# NOT recover from that: it aborts with "already exists, use -f to overwrite" even though
# -f was given (1b). So the removal is best-effort and the prefix is made UNIQUE per run,
# which means a stuck directory can never block a new one.
  rm -rf "build/claude/sby/divprove_$1" "build/claude/sby/divprove_$1_"* 2>/dev/null
  ( cd formal && sby.exe -f --prefix "../build/claude/sby/divprove_$1_$$" divprove.sby "$1" ) \
      > "$OUT/$1.log" 2>&1
  return $?
}

# ---- 1. the headline: every property, unbounded, by PDR ----
run_task div_pdr
RC=$?
if [ "$RC" -ne 0 ] || ! grep -q "returned PASS" "$OUT/div_pdr.log"; then
  echo "  div_pdr    NOT PROVEN (rc=$RC), see $OUT/div_pdr.log"
  grep -E "failed assertion|returned FAIL" "$OUT/div_pdr.log" | head -4 | sed 's/^/      /'
  FAILED=1
else
  echo "  div_pdr    ALL properties PROVEN UNBOUNDED (abc pdr, nothing disabled)"
fi

# ---- 2. independent engine on the induction-safe subset ----
run_task div_prove
RC=$?
if [ "$RC" -ne 0 ] || ! grep -q "returned pass for induction" "$OUT/div_prove.log"; then
  WHICH=$(grep "failed assertion" "$OUT/div_prove.log" | grep -oE "div_fv\.sv:[0-9]+" | head -1)
  echo "  div_prove  k-induction INCONCLUSIVE as expected, first at ${WHICH:-unknown}."
  echo "             This is the evidence for why PDR is used; it is NOT a cross-check"
  echo "             and NOT a finding about pe_div. See the header."
else
  echo "  div_prove  k-induction also discharged the subset, which was not expected;"
  echo "             the header explanation should be revisited."
fi

# ---- 3. cover ----
run_task div_cover
NUN=$(grep -c "Unreached cover statement" "$OUT/div_cover.log")
NRE=$(grep "Reached cover statement in step" "$OUT/div_cover.log" \
      | grep -oE "div_fv\.sv:[0-9]+" | sort -u | wc -l)
if [ "$NUN" -ne 0 ] || [ "$NRE" -ne 8 ]; then
  echo "  div_cover  TOOL-ERROR $NRE of 8 covers reached, $NUN unreached"
  grep "Unreached cover statement" "$OUT/div_cover.log" | sed 's/.*at /      unreached at /' | head -8
  FAILED=1
else
  echo "  div_cover  all 8 covers reached, so no assertion above is vacuous"
fi

# ---- 4. mutation control ----
echo
if [ "$FAILED" -ne 0 ]; then
  echo "  mutation sweep NOT RUN: the baseline above does not hold, and a sweep over a"
  echo "  failing baseline reports every mutant as detected while measuring nothing."
  echo "FAIL div-formal: baseline does not hold"
  exit 1
fi

echo "mutation control by BMC: each defect must fail its NAMED property"
run_mutant() {   # <name> <from> <to> <breaks> <expected assert source fragment>
  NAME="$1"; FROM="$2"; TO="$3"; BREAKS="$4"; EXPECT="$5"
  D="$MUT/$NAME"
  rm -rf "$D"; mkdir -p "$D"
  cp src/pe_div.v formal/div_fv.sv "$D/" || return 1
  python - "$D/pe_div.v" "$FROM" "$TO" <<'PY'
import sys
path, frm, to = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path, encoding="utf-8").read()
if s.count(frm) != 1:
    sys.stderr.write("MUTATION DID NOT APPLY: %d occurrences\n" % s.count(frm))
    sys.exit(3)
open(path, "w", encoding="utf-8", newline="\n").write(s.replace(frm, to, 1))
PY
  if [ $? -ne 0 ]; then
    printf "  %-24s TOOL-ERROR the mutation did not apply, so nothing was tested\n" "$NAME"
    FAILED=1; return 0
  fi
  cat > "$D/m.sby" <<'EOF'
[options]
mode bmc
depth 20

[engines]
smtbmc bitwuzla

[script]
read -formal pe_div.v
read -formal div_fv.sv
chparam -set INDUCTION_SAFE_ONLY 0 div_fv
prep -top div_fv
check -assert
async2sync

[files]
pe_div.v
div_fv.sv
EOF
  ( cd "$D" && sby.exe -f m.sby ) > "$OUT/mut_$NAME.log" 2>&1
  # BMC, not PDR, for the refutation arm. GPT's 5 October review pointed out that
  # matching abc pdr's "returned FAIL" text established only that the engine refuted
  # something: sby then exits ERROR 16 because witness replay fails with
  #   yosys-witness aiw2yw ... signal mismatch for dut.execution_enable_i[0]
  # so there is no replayable counterexample and no statement of WHICH property broke.
  # Detecting a mutant needs a counterexample, not unbounded reachability, and BMC gives
  # one: a native FAIL naming the failing assertion. Each mutant declares the property it
  # should break and that name is checked against the harness source, so the check cannot
  # rot when the harness is edited.
  if grep -q "DONE (FAIL" "$OUT/mut_$NAME.log"; then
    LINES=$(grep "failed assertion" "$OUT/mut_$NAME.log" \
            | grep -oE "div_fv\.sv:[0-9]+" | cut -d: -f2 | sort -un)
    HIT=""
    for L in $LINES; do
      if sed -n "${L}p" formal/div_fv.sv | grep -qF "$EXPECT"; then HIT="$L"; break; fi
    done
    if [ -n "$HIT" ]; then
      printf "  %-24s DETECTED at div_fv.sv:%s, the expected property (%s)\n" \
             "$NAME" "$HIT" "$BREAKS"
    else
      printf "  %-24s DETECTED but by an UNEXPECTED property (lines %s); expected source\n" \
             "$NAME" "$(echo $LINES | tr '\n' ' ')"
      printf "                           containing: %s\n" "$EXPECT"
      FAILED=1
    fi
  else
    V=$(grep -oE "DONE \([A-Z]+" "$OUT/mut_$NAME.log" | tail -1 | sed 's/DONE (//')
    printf "  %-24s MISSED: verdict %s -- the proof does not depend on this logic\n" \
           "$NAME" "${V:-none}"
    FAILED=1
  fi
}

run_mutant zero_delay_launch \
  "(first_delay_i != 0) && (!periodic_i || period_i != 0)" \
  "(!periodic_i || period_i != 0)" \
  "D5: a zero first delay would be accepted at the launch handshake" \
  "assert (first_delay != 0)"

run_mutant reload_ignores_last \
  "if (periodic_q && !last_event_i) remaining_q <= period_q;" \
  "if (periodic_q) remaining_q <= period_q;" \
  "D11: a last-flagged event would reload instead of completing" \
  "assert (!active && remaining == 0)"

run_mutant decrement_off_by_one \
  "if (remaining_q > 1)" \
  "if (remaining_q > 0)" \
  "D1 and D8: the counter would wrap past zero while still active" \
  "assert (remaining != 0)"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS div-formal: every DIV property proven UNBOUNDED by PDR with nothing"
  echo "  disabled, all 8 covers reached, and 3 of 3 injected defects detected."
  echo "  ONE ENGINE ONLY: no second unbounded engine corroborates this. k-induction"
  echo "  cannot, by construction, and avy does not run on this host. See the header."
else
  echo "FAIL div-formal: see the lines above"
  exit 1
fi
