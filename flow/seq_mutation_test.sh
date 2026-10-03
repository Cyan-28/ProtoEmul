#!/bin/sh
# Mutation check for the sequencer formal harness, formal/seq_fv.sv.
#
# PRODUCTION RTL IS NEVER MODIFIED. Each mutant is a temporary copy under
# build/seqmut/. src/prototype/pe_seq_proto.v is only ever read.
#
# DETECTION IS STRICT. A mutant counts as detected only when the prove task
# reports an explicit "DONE (FAIL". A compile error, a missing result, or a
# crashed solver is a TOOL-ERROR and is a failure of this script, NOT evidence
# that the harness works. An earlier mutation script in this project treated
# "anything other than PASS" as detection, which would have scored a syntax
# error as a catch.
#
# Run from the repository root after: . flow/env.sh
set -u
SRC=src/prototype/pe_seq_proto.v
mkdir -p build/seqmut
FAILED=0

# run_mutant <name> <sed-expr> <expectation: detect|scope> <description>
run_mutant() {
  NAME="$1"; EXPR="$2"; WANT="$3"; DESC="$4"
  DIR="build/seqmut/$NAME"
  rm -rf "$DIR"; mkdir -p "$DIR"

  sed "$EXPR" "$SRC" > "$DIR/pe_seq_proto.v"
  if cmp -s "$DIR/pe_seq_proto.v" "$SRC"; then
    echo "MUTANT $NAME: ERROR sed produced no change, the mutation is ineffective"
    FAILED=1; return
  fi
  cp formal/seq_fv.sv "$DIR/"
  sed -e "s|\.\./src/prototype/pe_seq_proto\.v|pe_seq_proto.v|" formal/seq.sby > "$DIR/seq.sby"

  # Only the 16-word prove task is run per mutant: it is the arm that carries the
  # legality and retirement properties, and it keeps the sweep quick enough to be
  # part of the suite.
  ( cd "$DIR" && sby.exe -f seq.sby seq16_prove > sby.log 2>&1 ) || true

  if [ ! -s "$DIR/sby.log" ]; then
    echo "MUTANT $NAME [$DESC]: TOOL-ERROR (no solver output)"
    FAILED=1; return
  fi
  if grep -qE "^ERROR|syntax error|Assert .* failed" "$DIR/sby.log"; then
    echo "MUTANT $NAME [$DESC]: TOOL-ERROR (tool refused the mutant, not a detection)"
    grep -E "^ERROR|syntax error" "$DIR/sby.log" | head -2 | sed "s/^/      /"
    FAILED=1; return
  fi

  GOT_FAIL=$(grep -c "DONE (FAIL" "$DIR/sby.log")
  GOT_PASS=$(grep -c "DONE (PASS" "$DIR/sby.log")
  if [ "$GOT_FAIL" -eq 0 ] && [ "$GOT_PASS" -eq 0 ]; then
    echo "MUTANT $NAME [$DESC]: TOOL-ERROR (no DONE verdict in the log)"
    FAILED=1; return
  fi

  if [ "$GOT_FAIL" -gt 0 ]; then RESULT=detected; else RESULT=undetected; fi

  # Name the first failing property, so a detection is tied to the property that
  # was supposed to catch it rather than to any failure at all.
  WHICH=$(grep -oE "seq_fv\.sv:[0-9]+" "$DIR/sby.log" | head -1)

  if [ "$WANT" = "detect" ]; then
    if [ "$RESULT" = detected ]; then
      echo "MUTANT $NAME [$DESC]: detected${WHICH:+ at $WHICH}"
    else
      echo "MUTANT $NAME [$DESC]: UNDETECTED - the harness has a gap here"
      FAILED=1
    fi
  else
    # Scope control: this mutant is EXPECTED to survive, because the property it
    # would violate is deliberately outside this harness. Requiring it to survive
    # pins the boundary: if it ever starts being detected, the scope statement in
    # the report is stale and must be revisited.
    if [ "$RESULT" = undetected ]; then
      echo "MUTANT $NAME [$DESC]: undetected AS EXPECTED (outside harness scope)"
    else
      echo "MUTANT $NAME [$DESC]: detected, but was expected to survive."
      echo "      The scope statement for this harness is now wrong; update it."
      FAILED=1
    fi
  fi
}

echo "mutation detection for formal/seq_fv.sv (production RTL untouched)"
echo

# ---------------------------------------------------------------------------
# BASELINE FIRST. A mutant counts as "detected" because the proof FAILS, so if
# the proof already fails on the UNMUTATED design then every mutant is reported
# detected and the sweep means nothing.
#
# That is not hypothetical: when pe_seq_proto.v gained the TRYPUSH encoding, my
# legality predicate went stale, the baseline proof began failing, and all seven
# control mutants duly reported "detected" at the same property line. The only
# reason it was caught is that the scope control -- the one mutant required to
# SURVIVE -- was also reported detected, which is impossible if the harness is
# sound. Checking the baseline makes that failure mode loud instead of lucky.
# ---------------------------------------------------------------------------
BASE=build/seqmut/_baseline
rm -rf "$BASE"; mkdir -p "$BASE"
cp "$SRC" "$BASE/pe_seq_proto.v"
cp formal/seq_fv.sv "$BASE/"
sed -e "s|\.\./src/prototype/pe_seq_proto\.v|pe_seq_proto.v|" formal/seq.sby > "$BASE/seq.sby"
( cd "$BASE" && sby.exe -f seq.sby seq16_prove > sby.log 2>&1 ) || true
if ! grep -q "DONE (PASS" "$BASE/sby.log"; then
  echo "TOOL-ERROR baseline: the UNMUTATED design does not pass seq16_prove."
  echo "  Every mutant below would be reported detected for the wrong reason, so"
  echo "  the sweep is aborted. Fix the harness or the design first."
  grep -oE "seq_fv\.sv:[0-9]+" "$BASE/sby.log" | sort -u | head -5 | sed "s/^/    failing property at /"
  echo "FAIL seq-mutation: baseline does not hold"
  exit 1
fi
echo "baseline: unmutated design passes seq16_prove, so a failure below is the mutation"
echo

# --- control-plane mutations, all must be caught -------------------------------
run_mutant no_trap \
  "/!legal) fault_q<=1;/ s|fault_q<=1;|fault_q<=0;|" \
  detect "illegal instruction no longer raises a trap"

run_mutant pop_without_grant \
  "s|4'h3: retire_o=pop_accept_i;|4'h3: retire_o=1'b1;|" \
  detect "POP retires without a queue grant"

run_mutant jmp_unbounded \
  "s|4'h9: legal=(instruction_i\[11:5\]==0 && instruction_i\[4:0\]<PROGRAM_WORDS);|4'h9: legal=(instruction_i[11:5]==0);|" \
  detect "JMP target no longer bounded to the bank"

run_mutant fault_not_latched \
  "s| && !fault_q;|;|" \
  detect "a trapped sequencer keeps offering channel effects"

run_mutant retire_ignores_veto \
  "s|if(execution_allowed_i) case(opcode)|if(1'b1) case(opcode)|" \
  detect "retirement ignores the execution permission veto"

run_mutant pc_free_runs \
  "s|else if(retire_o) begin|else if(1'b1) begin|" \
  detect "PC advances without a retirement"

# The former reserved_opcode_legal mutant flipped 'default: legal=0' to 1. As of
# the 29 September revision every 4-bit opcode has an explicit case, so default
# is unreachable and that mutation is EQUIVALENT: textually changed, semantically
# inert. The sweep reported it undetected, which was correct -- that is what an
# equivalent mutant looks like -- and it is replaced by two that reach real
# reserved encodings.
run_mutant opcode0_any_legal "s@4'h0: legal=(instruction_i==0 || odbit);@4'h0: legal=1;@" detect "every opcode-0 word becomes legal, not just NOP and ODBIT"

run_mutant setloop_zero_legal "s@instruction_i\[11:8\]==4'h1 && instruction_i\[7:0\]!=0@instruction_i[11:8]==4'h1@" detect "SETLOOP accepts a zero count, making the reserved f100 legal"

# --- TRYPUSH streaming semantics, all must be caught --------------------------
run_mutant trypush_blocks \
  "s@4'hc: retire_o=instruction_i\[0\] || push_accept_i;@4'hc: retire_o=push_accept_i;@" \
  detect "TRYPUSH blocks on a full FIFO instead of discarding"

run_mutant drop_never_flagged \
  "/push_drop_o=retire_o/ s@=retire_o.*@=1'b0;@" \
  detect "a discarded byte is never flagged, so loss is silent"

run_mutant overflow_not_sticky \
  "s@else if(push_drop_o) push_overflow_o<=1;@else push_overflow_o<=0;@" \
  detect "the overflow flag does not latch, so a host poll can miss a discard"

# --- opcode 7 dual form (XFER / PXFER) ----------------------------------------
# PXFER forbids an odd half-cycle count; the assembler rejects one outright. If
# the RTL accepted odd counts the two would disagree, which is exactly what the
# differential S8 exists to catch.
run_mutant pxfer_odd_count_legal "s@4'h7: legal=(instruction_i\[11:7\]==0 && (!instruction_i\[6\] || !instruction_i\[0\]));@4'h7: legal=(instruction_i[11:7]==0);@" detect "PXFER accepts an odd half-cycle count the assembler rejects"

# --- transfer mode selection --------------------------------------------------
run_mutant paired_mode_on_plain_xfer "s@assign paired_o=(opcode==4'h7 && instruction_i\[6\]);@assign paired_o=(opcode==4'h7);@" detect "plain XFER also selects paired transfer mode"

# --- ODBIT and SAMPLE, the I2C additions --------------------------------------
# The lead published the ODBIT contract for independent review before their own
# tests finished, and SAMPLE is undocumented so far. Both property groups passed
# on their first run, so each needs a mutant proving it can fail.
run_mutant odbit_drives_high "s@assign pin_data_o=odbit ? 4'b0 :@assign pin_data_o=odbit ? 4'b1111 :@" detect "ODBIT drives the line HIGH instead of only low or released"

run_mutant odbit_wrong_polarity "s@? 4'b0 : bit_pin)@? bit_pin : 4'b0)@" detect "ODBIT inverts the release polarity, driving on one instead of zero"

run_mutant odbit_wrong_pin_field "s@wire \[3:0\] bit_pin=4'b0001 << instruction_i\[1:0\];@wire [3:0] bit_pin=4'b0001 << instruction_i[3:2];@" detect "ODBIT selects the pin from the wrong instruction field"

run_mutant odbit_retires_without_grant "s@4'h0: retire_o=odbit ? pin_accept_i : 1'b1;@4'h0: retire_o=1'b1;@" detect "ODBIT retires without the pin grant"

run_mutant sample_ignores_ready "s@(sample_pin || sample_shift) ? input_ready_i :@(sample_pin || sample_shift) ? 1'b1 :@" detect "SAMPLE and SAMPLESHIFT retire before the synchronized input reports ready"

# --- SAMPLESHIFT and the SAMPLE reserved boundary ------------------------------
# Both property groups passed on their first run, so each needs a mutant that
# proves it can fail.
run_mutant sshift_wrong_direction "s@accumulator_q<={accumulator_q\[30:0\],input_levels_i\[instruction_i\[1:0\]\]}@accumulator_q<={input_levels_i[instruction_i[1:0]],accumulator_q[31:1]}@" detect "SAMPLESHIFT shifts right instead of left, so a received byte comes out reversed"

run_mutant sample_reserved_legal "s@wire sample_pin=(instruction_i\[15:2\]==14'h2c42);@wire sample_pin=(instruction_i[15:3]==13'h1621);@" detect "the reserved words b10c..b10f become legal SAMPLE encodings"

# --- scope control, expected to survive ---------------------------------------
# The harness checks the CONTROL plane: legality, retirement, containment, trap
# stickiness. It deliberately does not check accumulator arithmetic, so a shift
# in the wrong direction must survive. The GPT model comparison covers datapath
# values; this states the division of labour as a test rather than a claim.
run_mutant shl_becomes_shr \
  "s|accumulator_q << instruction_i\[4:0\]|accumulator_q >> instruction_i[4:0]|" \
  scope "SHL performs a right shift (datapath value, not control)"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS seq-mutation: 20 control mutants detected, 1 scope control survived as expected"
else
  echo "FAIL seq-mutation: at least one mutant was undetected, mis-scoped, or errored"
  exit 1
fi
