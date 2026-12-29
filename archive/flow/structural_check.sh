#!/bin/sh
# Structural gate over EVERY delivered module, not just the newest one.
#
# Motivation: the UART TX handoff records a combinational feedback path in the
# earlier guard/queue wiring that simulation did not catch (timeout -> queue abort
# -> program readiness -> guard SAFE/timeout). It was found by flattened Yosys
# analysis. That failure mode is not specific to that wiring, so the check is
# applied to every module as a standing gate rather than a one-off.
#
# Per module: elaborate, flatten, then
#   check -assert                     structural problems (multiple drivers etc.)
#   scc -expect 0                     NO combinational loops
#   select -assert-none t:$dlatch ... NO inferred latches, except where intended
#
# Entry command for the structural group. Run from the repository root after
#   . flow/env.sh
set -e
mkdir -p build/claude
STATUS=0

ALL="src/pe_fifo.v src/pe_channel_queues.v src/pe_safe_drain.v src/pe_div.v \
     src/pe_cnt.v src/pe_edge.v src/pe_shift.v src/pe_pin_bank.v src/demo/pe_uart_tx_demo.v \
     src/pe_program_bank.v src/pe_program_store.v src/pe_storage_shift_benchmark.v \
     src/pe_program_store_local.v src/pe_activation.v src/bench/pe_activation_fixture.v \
     src/pe_image_loader.v src/pe_transfer_engine.v src/pe_channel.v \
     src/pe_image_store.v src/pe_input_sync.v src/demo/pe_uart_rx_demo.v \
     src/fpga/pe_reset_release.v src/fpga/pe_uart_echo_top.v \
     src/bench/pe_system_fixture.v"

# run <top> <expect_latches:0|1> [chparam...]
run() {
  TOP="$1"; EXPECT_LATCH="$2"; shift 2
  CHP="$*"
  TAG="$TOP$(echo "$CHP" | tr -cd 'A-Za-z0-9')"
  LOG="build/claude/struct_${TAG}.log"
  if [ "$EXPECT_LATCH" -eq 0 ]; then
    LATCH_CMD="select -assert-none t:\$dlatch t:\$adlatch t:\$_DLATCH_*;"
  else
    # Latches are intended here; assert they are PRESENT instead of absent, so a
    # silent loss of the intended latch storage is also caught.
    LATCH_CMD="select -assert-any t:\$dlatch t:\$_DLATCH_*;"
  fi
  if yosys.exe -p "
      read_verilog ${ALL};
      ${CHP}
      hierarchy -check -top ${TOP};
      proc; flatten; opt;
      check -assert;
      scc -expect 0;
      ${LATCH_CMD}
    " > "$LOG" 2>&1; then
    echo "  PASS  ${TOP} ${CHP}"
  else
    echo "  FAIL  ${TOP} ${CHP}"
    grep -E "ERROR|Found [0-9]+ SCC|Assert" "$LOG" | head -4 | sed 's/^/        /'
    STATUS=1
  fi
}

echo "--- leaf and integration modules (no latches expected) ---"
run pe_fifo            0
run pe_channel_queues  0
run pe_safe_drain      0
run pe_div             0
run pe_cnt             0
run pe_edge            0
run pe_shift           0
run pe_pin_bank        0
run pe_uart_tx_demo    0
run pe_uart_rx_demo    0
run pe_reset_release   0
run pe_uart_echo_top   0
run pe_image_loader    0
run pe_input_sync      0
run pe_transfer_engine 0
run pe_channel         0
run pe_activation      0
run pe_activation_fixture 0

echo "--- storage, flip-flop variants (no latches expected) ---"
run pe_program_store 0 "chparam -set DEPTH 32 -set USE_LATCHES 0 pe_program_store;"
run pe_program_store_local 0 "chparam -set DEPTH 16 -set USE_LATCHES 0 pe_program_store_local;"
run pe_image_store 0 "chparam -set PROGRAM_WORDS 16 -set USE_LATCHES 0 pe_image_store;"
run pe_system_fixture 0 "chparam -set DEPTH 16 -set USE_LATCHES 0 pe_system_fixture;"
run pe_system_fixture 0 "chparam -set DEPTH 16 -set USE_LATCHES 0 -set INPUT_SYNC 1 pe_system_fixture;"
run pe_program_store 0 "chparam -set DEPTH 16 -set USE_LATCHES 0 pe_program_store;"

echo "--- storage, latch variants (latches REQUIRED to be present) ---"
run pe_program_store 1 "chparam -set DEPTH 32 -set USE_LATCHES 1 pe_program_store;"
run pe_program_store_local 1 "chparam -set DEPTH 16 -set USE_LATCHES 1 pe_program_store_local;"
run pe_image_store 1 "chparam -set PROGRAM_WORDS 16 -set USE_LATCHES 1 pe_image_store;"
run pe_system_fixture 1 "chparam -set DEPTH 16 -set USE_LATCHES 1 pe_system_fixture;"
run pe_system_fixture 1 "chparam -set DEPTH 16 -set USE_LATCHES 1 -set INPUT_SYNC 1 pe_system_fixture;"
run pe_program_store 1 "chparam -set DEPTH 16 -set USE_LATCHES 1 pe_program_store;"

# NEGATIVE CONTROL. A gate that has never failed proves nothing. Re-introduce the
# exact defect the UART handoff describes (combinational timeout_event driving the
# queue abort instead of the registered error_o) into a TEMPORARY copy, and require
# this check to reject it. Production RTL is not modified.
#
# The mutant is DELETED first and its freshness verified, because an earlier version
# of this control reported PASS while silently reusing a stale mutant from a previous
# run. A negative control that can pass without a mutant is worthless.
echo "--- negative control: gate must reject the known loop ---"
MUT=build/mut/loop/pe_uart_tx_demo.v
rm -f "$MUT"
if ! python flow/make_loop_mutant.py > build/claude/struct_negbuild.log 2>&1; then
  echo "  >>> NEGATIVE CONTROL UNAVAILABLE: could not build mutant"
  sed 's/^/        /' build/claude/struct_negbuild.log | head -4
  STATUS=1
elif [ ! -s "$MUT" ]; then
  echo "  >>> NEGATIVE CONTROL UNAVAILABLE: mutant file missing after build"
  STATUS=1
elif cmp -s "$MUT" src/demo/pe_uart_tx_demo.v; then
  echo "  >>> NEGATIVE CONTROL UNAVAILABLE: mutant identical to production source"
  STATUS=1
else
  if yosys.exe -p "read_verilog src/pe_fifo.v src/pe_channel_queues.v src/pe_safe_drain.v src/pe_div.v src/pe_cnt.v src/pe_shift.v src/pe_pin_bank.v $MUT; hierarchy -check -top pe_uart_tx_demo; proc; flatten; opt; check -assert; scc -expect 0;" > build/claude/struct_negcontrol.log 2>&1; then
    echo "  >>> NEGATIVE CONTROL FAILED: gate ACCEPTED a design with a known loop"
    STATUS=1
  else
    echo "  PASS  gate rejects the reintroduced loop"
    # PAIRED POSITIVE CONTROL. Rejecting the mutant only means something if the
    # SAME command ACCEPTS the clean source. A gate that rejects everything --
    # because yosys is missing, a file moved, or the script is broken -- would
    # otherwise report this control as passed while every module above failed.
    # That exact combination was observed in this project: 30 modules FAILED and
    # the negative control still said PASS.
    if yosys.exe -p "read_verilog src/pe_fifo.v src/pe_channel_queues.v src/pe_safe_drain.v src/pe_div.v src/pe_cnt.v src/pe_shift.v src/pe_pin_bank.v src/demo/pe_uart_tx_demo.v; hierarchy -check -top pe_uart_tx_demo; proc; flatten; opt; check -assert; scc -expect 0;" > build/claude/struct_poscontrol.log 2>&1; then
      echo "  PASS  gate accepts the same design unmutated, so it discriminates"
    else
      echo "  >>> POSITIVE CONTROL FAILED: the gate rejects the CLEAN source too."
      echo "      The rejection above is therefore not evidence about the loop."
      sed 's/^/        /' build/claude/struct_poscontrol.log | tail -4
      STATUS=1
    fi
    grep -m1 -E "Found .* problems|Found .* SCC" build/claude/struct_negcontrol.log | sed 's/^/        /'
  fi
fi

echo
if [ "$STATUS" -eq 0 ]; then
  echo "PASS structural: no combinational loops, no unintended latches, all modules; loop mutant rejected and clean source accepted by the same gate"
else
  echo "FAIL structural"
  exit 1
fi
