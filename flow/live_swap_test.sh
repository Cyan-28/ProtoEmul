#!/bin/sh
# The headline claim, tested across every storage variant.
#
# CLAIM: reprogramming one channel at a SAFE boundary does not disturb the peer
# channel that is already transmitting.
#
# METHOD: two instances of pe_programmable_proto with bit-identical channel-0
# stimulus. Instance A's channel 1 is reprogrammed and re-committed mid-run;
# instance B's never is. Channel 0's transmit wire and host handshake must agree
# between A and B on every cycle.
#
# EACH VARIANT IS RUN TWICE:
#   normal    the differential must find ZERO divergent cycles
#   +disturb  channel 0 of instance A is deliberately reset for three cycles, and
#             the differential MUST notice. A "no disturbance" result that cannot
#             detect a real disturbance proves nothing, and this project has
#             already been bitten by exactly that: a mutation sweep once reported
#             every mutant detected because the baseline was already failing.
#
# Both outcomes are required for a variant to pass. Production RTL is only read.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/liveswap
mkdir -p "$OUT"
# Clear stale per-run artifacts. Logs from an earlier configuration sitting in
# this directory once made a superseded failure look like a current result.
rm -f "$OUT"/*.log "$OUT"/*.vvp 2>/dev/null
FAILED=0

# The tools have no .exe on Linux, where GitHub runs this.
IVERILOG=iverilog.exe; VVPRUN=vvp.exe; PYTHON=${PYTHON:-python}
command -v iverilog.exe >/dev/null 2>&1 || { IVERILOG=iverilog; VVPRUN=vvp; }
command -v $IVERILOG >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/live_swap_test.sh"
  exit 1
}

# Icarus must run with the OSS CAD Suite off PATH: the suite's lib directory
# shadows the MSYS2 runtime DLLs and vvp.exe then segfaults at startup, which
# looks like a detection but is a tool error.
sim() { [ -n "${IVERILOG_BIN:-}" ] || { "$@"; return; }; ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"; "$@" ); }

# Bit period in system clocks. 8 gives a clean midpoint sample at 4.
PERIOD=8

build_images() {
  DEPTH="$1"; KIND="$2"; DIR="$OUT/img_${DEPTH}_${KIND}"
  rm -rf "$DIR"; mkdir -p "$DIR"
  # Bank discipline: at reset bank 0 is ACTIVE and the loader REJECTS writes to
  # the active bank, so the first image must be staged in bank 1 and promoted by
  # commit. After that promotion bank 0 becomes the staging bank, which is where
  # the swap image goes. This is the private-bank isolation rule, not a tooling
  # detail: every load was rejected until I obeyed it.
  "$PYTHON" tools/assembler/proto_asm.py programs/uart_tx_8n1_proto.asm --out-dir "$DIR/ch0" --depth "$DEPTH" --channel 0 --bank 1 --tag 0x100 --period $PERIOD --count 10 > "$DIR/gen.log" 2>&1 || return 1
  "$PYTHON" tools/assembler/proto_asm.py programs/uart_tx_8n1_proto.asm --out-dir "$DIR/ch1a" --depth "$DEPTH" --channel 1 --bank 1 --tag 0x200 --period $PERIOD --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  if [ "$KIND" = spi ]; then
    # The strong case: the peer changes PROTOCOL, not merely program, including
    # its configuration words. A UART image never drives local pin 3, so peer
    # chip-select activity after the swap witnesses the protocol change.
    "$PYTHON" tools/assembler/proto_asm.py programs/spi_master_mode0_proto.asm --out-dir "$DIR/ch1b" --depth "$DEPTH" --channel 1 --bank 0 --tag 0x202 --period 4 --count 16 --width 8 --msb-first >> "$DIR/gen.log" 2>&1 || return 1
  elif [ "$KIND" = trap ]; then
    # CROSS-CHANNEL FAULT ISOLATION. The swap target deliberately runs off the end
    # of its program into TRAP padding, so the peer sequencer traps immediately
    # after the swap. A broken program on one channel must not disturb the other,
    # nor leak fault or error status into it. The fixture lives under tests/
    # because programs/ belongs to the lead.
    "$PYTHON" tools/assembler/proto_asm.py tests/programs/trap_fallthrough_proto.asm --out-dir "$DIR/ch1b" --depth "$DEPTH" --channel 1 --bank 0 --tag 0x203 --period $PERIOD --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  else
    # The weaker case, kept as a regression: same protocol, different framing.
    "$PYTHON" tools/assembler/proto_asm.py programs/uart_tx_8n2_proto.asm --out-dir "$DIR/ch1b" --depth "$DEPTH" --channel 1 --bank 0 --tag 0x201 --period $PERIOD --count 11 >> "$DIR/gen.log" 2>&1 || return 1
  fi
  return 0
}

run_variant() {
  DEPTH="$1"; LATCH="$2"; KIND="$3"
  TAG="d${DEPTH}_l${LATCH}_${KIND}"
  DIR="$OUT/img_${DEPTH}_${KIND}"
  VVP="$OUT/$TAG.vvp"

  if ! build_images "$DEPTH" "$KIND"; then
    echo "  $TAG: TOOL-ERROR image generation failed, see $DIR/gen.log"
    FAILED=1; return
  fi

  rm -f "$VVP"
  sim $IVERILOG -g2012 -s tb_claude_live_swap \
      -Ptb_claude_live_swap.DEPTH="$DEPTH" \
      -Ptb_claude_live_swap.USE_LATCHES="$LATCH" \
      -Ptb_claude_live_swap.PERIOD="$PERIOD" \
      -o "$VVP" -c flow/programmable-proto.f tests/tb_claude_live_swap.sv \
      > "$OUT/$TAG.build.log" 2>&1
  IVL_RC=$?
  if [ "$IVL_RC" -ne 0 ] || [ ! -s "$VVP" ]; then
    echo "  $TAG: TOOL-ERROR compile failed (exit $IVL_RC), see $OUT/$TAG.build.log"
    FAILED=1; return
  fi

  IMGS="+ch0=$DIR/ch0/image.mem +ch1a=$DIR/ch1a/image.mem +ch1b=$DIR/ch1b/image.mem"
  # +spiswap enables the protocol-change assertions inside the bench.
  [ "$KIND" = spi ]  && IMGS="+spiswap $IMGS"
  [ "$KIND" = trap ] && IMGS="+faultpeer $IMGS"

  # --- arm 1: the claim ---
  sim $VVPRUN "$VVP" $IMGS > "$OUT/$TAG.normal.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.normal.log"
    FAILED=1; return
  fi
  EVID=$(grep "^  evidence:" "$OUT/$TAG.normal.log" | head -1 | sed 's/^  evidence: //')
  if [ ! -s "$OUT/$TAG.normal.log" ]; then
    echo "  $TAG: TOOL-ERROR empty simulation output"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-live-swap:" "$OUT/$TAG.normal.log"; then
    NORMAL=pass
  elif grep -q "^FAIL" "$OUT/$TAG.normal.log"; then
    NORMAL=fail
  else
    echo "  $TAG: TOOL-ERROR no PASS and no FAIL marker in the normal run"
    FAILED=1; return
  fi

  # --- arm 2: the negative control ---
  sim $VVPRUN "$VVP" +disturb $IMGS > "$OUT/$TAG.negctl.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.negctl.log"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-live-swap-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=detected
  elif grep -q "^FAIL claude-live-swap-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=MISSED
  else
    echo "  $TAG: TOOL-ERROR no verdict in the negative control run"
    FAILED=1; return
  fi

  if [ "$NORMAL" = pass ] && [ "$NEGCTL" = detected ]; then
    echo "  DEPTH=$DEPTH LATCH=$LATCH swap=$KIND: undisturbed, and a real disturbance IS detected"
    echo "      $EVID"
  else
    echo "  DEPTH=$DEPTH LATCH=$LATCH swap=$KIND: claim=$NORMAL negative-control=$NEGCTL"
    [ "$NORMAL" = fail ] && grep "^FAIL" "$OUT/$TAG.normal.log" | head -3 | sed 's/^/        /'
    [ "$NEGCTL" = MISSED ] && echo "        the differential did not notice a deliberate disturbance"
    FAILED=1
  fi
}

echo "live channel swap: peer reprogramming must not disturb a transmitting channel"
echo "  method: two instances, identical channel-0 stimulus, only one gets the swap"
echo "  each variant is also run with a deliberate disturbance that MUST be detected"
echo

# Three swap kinds:
#   uart  same protocol, different framing. Kept as a regression.
#   spi   the real competition case: the peer changes protocol outright.
#   trap  the peer is swapped to a program that immediately faults, testing that
#         a broken neighbour disturbs neither the wire nor the status of the
#         channel that keeps running.
for KIND in uart spi trap; do
  run_variant 16 0 "$KIND"
  run_variant 16 1 "$KIND"
  run_variant 32 0 "$KIND"
  run_variant 32 1 "$KIND"
done

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS live-swap: 12 combinations undisturbed (4 variants x UART, SPI and faulting swap targets), all 12 negative controls fired"
else
  echo "FAIL live-swap: at least one variant failed or one negative control missed"
  exit 1
fi
