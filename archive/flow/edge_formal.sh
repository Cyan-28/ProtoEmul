#!/bin/sh
# EDGE suppression and rearm, proven unbounded. Closes what section 11 item 9 recorded
# as not run: pe_edge had no formal harness at all.
#
# WHY IT IS WORTH PROVING
# -----------------------
# pe_edge observes already-synchronised pins, so none of this is about metastability.
# What matters is that the reporting gate and the history update have DIFFERENT
# conditions:
#     observe      = reset_n && sample_enable && valid_q && !rearm
#     history move = rearm || sample_enable
# A rearm updates the stored levels while suppressing output; sample_enable does both.
# The failure mode that matters is a transition straddling a rearm: if the history were
# not re-primed at the rearm, the first observation afterwards would report a transition
# the consumer was explicitly told to forget. ED8 is that property.
#
# CONTROLS
# --------
#  - COVER. Seven covers, pinned exactly, and three of them exist specifically to put a
#    real transition in front of each suppression property rather than letting it hold
#    over a quiet bus: a rearm coinciding with a transition, a transition before the
#    history is primed, and a transition while sampling is disabled.
#    The sweep already earned its place: it showed that ED8, meant to be THE rearm
#    discard property, was a TAUTOLOGY about the harness mirror and could never fail.
#    ED8 is withdrawn and the reason is recorded in the harness.
#  - MUTATION by BMC. Five defects, each declaring the property it must break, with the
#    named failing assertion checked back against the harness source (5a). The
#    suppression properties are written as implications precisely so each has unique
#    assertion text and a counterexample says which one broke.
#
# ONE ENGINE: the proof is abc pdr, needed because the harness mirrors previous_q from
# the ports and k-induction is unsound against a mirror (4b). The refutation arm is
# smtbmc, so the controls at least use a different implementation from the proof.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/edgeformal
MUT=build/claude/edgemut
mkdir -p "$OUT" "$MUT"
rm -f "$OUT"/*.log 2>/dev/null
FAILED=0

if ! command -v sby.exe >/dev/null 2>&1; then
  echo "SKIP edge-formal: sby.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/edge_formal.sh"
  exit 0
fi
if ! sby.exe --version >/dev/null 2>&1; then
  echo "SKIP edge-formal: sby is present but will not execute (Device Guard, see 1b)."
  exit 0
fi

SRCS="src/pe_edge.v formal/edge_fv.sv"
echo "EDGE suppression and rearm, PINS=4"
echo "  $(sby.exe --version 2>&1 | head -1)"
for f in $SRCS; do printf "  %-28s %s\n" "$f" "$(sha256sum "$f" | cut -c1-16)"; done
echo

run_task() {
  rm -rf "build/claude/sby/edge_$1" "build/claude/sby/edge_$1_"* 2>/dev/null
  ( cd formal && sby.exe -f --prefix "../build/claude/sby/edge_$1_$$" edge.sby "$1" ) \
      > "$OUT/$1.log" 2>&1
  return $?
}

# ---- the proof ----
run_task edge_pdr
RC=$?
if [ "$RC" -ne 0 ] || ! grep -q "returned PASS" "$OUT/edge_pdr.log"; then
  echo "  edge_pdr   NOT PROVEN (rc=$RC), see $OUT/edge_pdr.log"
  grep -E "failed assertion|returned FAIL" "$OUT/edge_pdr.log" | head -4 | sed 's/^/      /'
  FAILED=1
else
  echo "  edge_pdr   ED1-ED7 and ED9 PROVEN UNBOUNDED by reachability (ED8 withdrawn)"
fi

# ---- cover ----
run_task edge_cover
NUN=$(grep -c "Unreached cover statement" "$OUT/edge_cover.log")
NRE=$(grep "Reached cover statement in step" "$OUT/edge_cover.log" \
      | grep -oE "edge_fv\.sv:[0-9]+" | sort -u | wc -l)
if [ "$NUN" -ne 0 ] || [ "$NRE" -ne 7 ]; then
  echo "  edge_cover TOOL-ERROR $NRE of 7 covers reached, $NUN unreached"
  grep "Unreached cover statement" "$OUT/edge_cover.log" | sed 's/.*at /      unreached at /' | head -7
  FAILED=1
else
  echo "  edge_cover all 7 covers reached, including a rearm coinciding with a real"
  echo "             transition, a transition before priming, and one while disabled"
fi

# ---- mutation ----
echo
if [ "$FAILED" -ne 0 ]; then
  echo "  mutation sweep NOT RUN: the baseline above does not hold, and a sweep over a"
  echo "  failing baseline reports every mutant as detected while measuring nothing."
  echo "FAIL edge-formal: baseline does not hold"
  exit 1
fi

echo "mutation control by BMC: each defect must fail its NAMED property"
run_mutant() {   # <name> <from> <to> <breaks> <expected assert source fragment>
  NAME="$1"; FROM="$2"; TO="$3"; BREAKS="$4"; EXPECT="$5"
  D="$MUT/$NAME"
  rm -rf "$D"; mkdir -p "$D"
  for f in $SRCS; do cp "$f" "$D/" || return 1; done
  python - "$D/pe_edge.v" "$FROM" "$TO" <<'PY'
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
depth 14

[engines]
smtbmc bitwuzla

[script]
read -formal pe_edge.v
read -formal edge_fv.sv
prep -top edge_fv
check -assert

[files]
pe_edge.v
edge_fv.sv
EOF
  ( cd "$D" && sby.exe -f m.sby ) > "$OUT/mut_$NAME.log" 2>&1
  if grep -q "DONE (FAIL" "$OUT/mut_$NAME.log"; then
    LINES=$(grep "failed assertion" "$OUT/mut_$NAME.log" \
            | grep -oE "edge_fv\.sv:[0-9]+" | cut -d: -f2 | sort -un)
    HIT=""
    for L in $LINES; do
      if sed -n "${L}p" formal/edge_fv.sv | grep -qF "$EXPECT"; then HIT="$L"; break; fi
    done
    if [ -n "$HIT" ]; then
      printf "  %-24s DETECTED at edge_fv.sv:%s, the expected property (%s)\n" \
             "$NAME" "$HIT" "$BREAKS"
    else
      printf "  %-24s DETECTED but by an UNEXPECTED property (lines %s); expected source\n" \
             "$NAME" "$(echo $LINES | tr '\n' ' ')"
      printf "                           containing: %s\n" "$EXPECT"
      FAILED=1
    fi
    return 0
  fi
  V=$(grep -oE "DONE \([A-Z]+" "$OUT/mut_$NAME.log" | tail -1 | sed 's/DONE (//')
  printf "  %-24s MISSED: verdict %s -- no property constrains this logic\n" \
         "$NAME" "${V:-none}"
  FAILED=1
}

run_mutant rearm_does_not_suppress \
  "wire observe = reset_n_i && sample_enable_i && valid_q && !rearm_i;" \
  "wire observe = reset_n_i && sample_enable_i && valid_q;" \
  "ED1: a rearm would no longer suppress reporting on its own edge" \
  "assert (!rearm ||"
run_mutant reports_before_primed \
  "wire observe = reset_n_i && sample_enable_i && valid_q && !rearm_i;" \
  "wire observe = reset_n_i && sample_enable_i && !rearm_i;" \
  "ED2: edges would be reported before any history had been captured" \
  "assert (history_valid ||"
run_mutant reports_while_disabled \
  "wire observe = reset_n_i && sample_enable_i && valid_q && !rearm_i;" \
  "wire observe = reset_n_i && valid_q && !rearm_i;" \
  "ED3: edges would be reported while sampling is disabled" \
  "assert (sample_enable ||"
run_mutant rearm_keeps_stale_history \
  "else if (rearm_i || sample_enable_i) begin" \
  "else if (sample_enable_i) begin" \
  "ED6 and ED7: the DUT history diverges from the mirror, so a rearm no longer re-primes" \
  "assert (history_valid == m_valid)"
run_mutant falling_polarity \
  "assign falling_o = {PINS{observe}} & ~levels_i & previous_q;" \
  "assign falling_o = {PINS{observe}} & levels_i & previous_q;" \
  "ED6: a falling report would not correspond to a falling pin" \
  "assert (falling =="

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS edge-formal: ED1-ED7 and ED9 proven UNBOUNDED, all 7 covers reached, 5 of 5"
  echo "  injected defects detected by their NAMED property."
  echo "  ONE ENGINE for the proof: see the header. This is logic, not pad timing."
else
  echo "FAIL edge-formal: see the lines above"
  exit 1
fi
