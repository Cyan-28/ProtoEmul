#!/bin/sh
# Sequencer formal proof with per-run provenance.
#
# WHY THIS WRAPPER EXISTS
# -----------------------
# Twice in this project a result was invalidated by the shared RTL changing
# underneath it: once for the prototype area table (section 4r.4) and once for
# this very proof, when pe_seq_proto.v gained the TRYPUSH encoding mid-session
# and my legality predicate silently went one revision stale. A proof is only
# evidence about the source it ran against, so the digest is recorded WITH the
# verdict and re-checked afterwards.
#
# It also enforces two things sby will not:
#   - both prove tasks must close by k-INDUCTION, not merely survive a bounded
#     run. sby reports DONE (PASS) either way.
#   - every cover statement must be reached at BOTH depths. sby truncates its
#     summary to five and prints "and N further traces", which reads like
#     unreached statements but is not.
#
# Run from the repository root after: . flow/env.sh
set -u
RTL=src/prototype/pe_seq_proto.v
HARNESS=formal/seq_fv.sv
ASM=tools/assembler/proto_asm.py
LOG=build/claude/sby_seq.log
mkdir -p build/claude

command -v sby.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: sby.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/seq_formal.sh"
  exit 1
}

digest() { sha256sum "$1" | cut -c1-16; }
D_RTL_BEFORE=$(digest "$RTL")
D_ASM_BEFORE=$(digest "$ASM")

echo "sequencer formal, with provenance"
echo "  RTL under proof : $RTL @ $D_RTL_BEFORE"
echo "  harness         : $HARNESS @ $(digest "$HARNESS")"
echo "  encoding source : $ASM @ $D_ASM_BEFORE"
echo "  (the harness legality predicate is derived from the assembler above, so a"
echo "   change to EITHER file can invalidate the differential property S8)"
echo

# OneDrive sync can hold a file inside a solver working directory, which makes
# "rm -rf" fail with "Device or resource busy". Chaining it with && once killed an
# otherwise healthy group and reported it as zero proofs. Retry briefly, then
# continue: sby -f overwrites what it needs, and a real problem still shows up as
# a nonzero exit below.
for _i in 1 2 3; do
  ( cd formal && rm -rf seq_*/ ) 2>/dev/null && break
  sleep 1
done
( cd formal && sby.exe -f seq.sby ) > "$LOG" 2>&1
RC=$?

FAILED=0
grep -E "DONE \(PASS|DONE \(FAIL|successful proof by" "$LOG"

N_PASS=$(grep -c "DONE (PASS" "$LOG")
N_IND=$(grep -c "successful proof by k-induction" "$LOG")
if [ "$RC" -ne 0 ] || [ "$N_PASS" -ne 6 ]; then
  echo "FAIL seq-formal: expected 6 DONE(PASS), got $N_PASS (rc=$RC)"
  grep -E "^ERROR|Assert .* failed|Unreached" "$LOG" | head -5 | sed "s/^/    /"
  FAILED=1
fi
if [ "$N_IND" -ne 2 ]; then
  echo "FAIL seq-formal: expected 2 k-induction proofs, got $N_IND."
  echo "      A bounded pass is not an unbounded result and must not be reported as one."
  FAILED=1
fi

N_WANT=$(grep -c "cover (" "$HARNESS")
for t in seq16_cover seq32_cover; do
  # An UNREACHED cover is the thing this check exists to catch, and it must be
  # tested for explicitly. The string "Unreached cover statement" CONTAINS
  # "reached cover statement", so an earlier revision of this loop counted
  # unreached statements as reached and reported "all 28 reached" while one was
  # unreachable. That is the same class of defect as a check that cannot fail.
  N_UNREACHED=$(grep "\[seq_${t}\]" "$LOG" | grep -c "Unreached cover statement")
  if [ "$N_UNREACHED" -ne 0 ]; then
    echo "FAIL seq-formal: $t has UNREACHED cover statements:"
    grep "\[seq_${t}\]" "$LOG" | grep "Unreached cover statement"       | grep -oE "seq_fv\.sv:[0-9]+" | sort -u | sed "s/^/      /"
    FAILED=1
    continue
  fi
  N_GOT=$(grep "\[seq_${t}\]" "$LOG" | grep -v "Unreached"           | grep -oE "seq_fv\.sv:[0-9]+" | sort -u | wc -l)
  if [ "$N_GOT" -ne "$N_WANT" ]; then
    echo "FAIL seq-formal: $t reached $N_GOT of $N_WANT cover statements"
    FAILED=1
  else
    echo "  $t: all $N_GOT cover statements reached"
  fi
done

D_RTL_AFTER=$(digest "$RTL")
D_ASM_AFTER=$(digest "$ASM")
if [ "$D_RTL_BEFORE" != "$D_RTL_AFTER" ] || [ "$D_ASM_BEFORE" != "$D_ASM_AFTER" ]; then
  echo "FAIL seq-formal: a source changed DURING the proof run."
  echo "      RTL $D_RTL_BEFORE -> $D_RTL_AFTER, assembler $D_ASM_BEFORE -> $D_ASM_AFTER"
  echo "      The verdict above is not evidence about either revision."
  exit 1
fi

echo
echo "  provenance: proof holds for $RTL @ $D_RTL_AFTER against the encoding in"
echo "              $ASM @ $D_ASM_AFTER, and for no other revision"
printf "rtl %s %s\nassembler %s %s\n" "$RTL" "$D_RTL_AFTER" "$ASM" "$D_ASM_AFTER" \
  > build/claude/seq-formal-provenance.txt

[ "$FAILED" -eq 0 ] || { echo "FAIL seq-formal"; exit 1; }
echo "PASS seq-formal: legality, retirement and containment proven unbounded at both depths"
