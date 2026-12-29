#!/bin/sh
# Mutation check: production RTL is never modified. Each mutant is a temporary
# copy under build/mut/. Every mutant must be DETECTED by simulation, formal, or
# both. An undetected mutant is a gap in the test suite.
# Entry command for the mutation group. Run from the repository root after
#   . flow/env.sh
set -e
mkdir -p build/mut
FAILED=0

run_mutant() {
  NAME="$1"
  SED_EXPR="$2"
  DESC="$3"
  DIR="build/mut/$NAME"
  rm -rf "$DIR"
  mkdir -p "$DIR"
  sed "$SED_EXPR" src/pe_safe_drain.v > "$DIR/pe_safe_drain.v"
  if cmp -s "$DIR/pe_safe_drain.v" src/pe_safe_drain.v; then
    echo "MUTANT $NAME: ERROR - sed produced no change, mutation is ineffective"
    FAILED=1
    return
  fi
  cp formal/guard_fv.sv "$DIR/"
  sed -e 's|\.\./src/pe_safe_drain\.v|pe_safe_drain.v|' formal/guard.sby > "$DIR/guard.sby"

  # Simulation detection, using the independent testbench.
  # Icarus MUST run with the OSS CAD Suite off PATH: the suite's lib directory
  # shadows the MSYS2 runtime DLLs and vvp.exe segfaults at startup, which looks
  # like a detection but is a tool error. See reports/claude-verification-status.md.
  SIM="undetected"
  ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"
    iverilog.exe -g2012 -s tb_claude_guard \
      -o "$DIR/guard.vvp" "$DIR/pe_safe_drain.v" tests/tb_claude_guard.sv \
      > "$DIR/sim_build.log" 2>&1
    vvp.exe "$DIR/guard.vvp" > "$DIR/sim.log" 2>&1 ) || true
  if [ ! -s "$DIR/sim.log" ]; then
    SIM="TOOL-ERROR(empty output)"
    FAILED=1
  elif grep -q "^PASS claude-guard" "$DIR/sim.log"; then
    SIM="undetected"
  elif grep -q "^FAIL: " "$DIR/sim.log"; then
    SIM="detected($(grep -c '^FAIL: ' "$DIR/sim.log") assertion failures)"
  else
    SIM="TOOL-ERROR(no PASS and no assertion failure)"
    FAILED=1
  fi

  # Formal detection: the induction proof must now fail.
  FRM="undetected"
  ( cd "$DIR" && sby.exe -f guard.sby > sby.log 2>&1 ) || true
  grep -q "DONE (PASS" "$DIR/sby.log" 2>/dev/null || FRM="detected"
  if grep -q "prove.*DONE (FAIL" "$DIR/sby.log" 2>/dev/null; then FRM="detected"; fi

  echo "MUTANT $NAME [$DESC]"
  echo "    simulation: $SIM    formal: $FRM"
  if [ "$SIM" = "undetected" ] && [ "$FRM" = "undetected" ]; then
    echo "    RESULT: UNDETECTED - test gap"
    FAILED=1
  else
    echo "    RESULT: detected"
  fi
}

run_mutant "m1_watchdog_gated" \
  's|remaining_q <= remaining_q - 1.b1;|if (execution_enable_i) remaining_q <= remaining_q - 1'"'"'b1;|' \
  "watchdog countdown gated by execution_enable"

run_mutant "m2_effect_during_capture" \
  's|assign execution_allowed_o = live \&\& !boundary_capture_o \&\& !timeout_o;|assign execution_allowed_o = live \&\& !timeout_o;|' \
  "old-program effect permitted on the capture edge"

run_mutant "m3_error_not_sticky" \
  's|ERROR: begin end|ERROR: begin if (commit_i) state_q <= RUN; end|' \
  "ERROR escapable by a commit request"

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS mutation: every mutant detected"
else
  echo "FAIL mutation: at least one mutant undetected or ineffective"
  exit 1
fi
