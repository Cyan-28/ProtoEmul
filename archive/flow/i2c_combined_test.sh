#!/bin/sh
# Independent I2C COMBINED transfer check on a RESOLVED open-drain bus:
# write prefix, repeated START, read address, one received byte, explicit STOP.
#
# WHY: the combined handoff asks Claude to verify "one initial START, one repeated
# START, no intervening STOP, exact write prefix, read address, one target byte,
# controller NACK and one final STOP", plus "two ordered response bytes per transfer;
# no response for control commands".
#
# One code path in the program serves both directions, so this file switches role per
# transfer: it samples the controller byte and acknowledges on a write, and drives the
# byte and observes the controller NACK on the 0xff read. A decoder that assumed one
# direction would pass the writes and mis-read the transfer that matters.
#
# The bus is modelled the way I2C actually works: every participant may only pull a
# line LOW or release it, both lines are the AND of all drivers with a pull-up, and
# the RESOLVED value is fed back into the design's own input pins. The design reads
# the bus, not its own drive. That closed loop is what makes acknowledgement and
# clock stretching testable at all.
#
# EACH COMBINATION IS RUN TWICE:
#   normal      the resolved bus; must PASS
#   +breakbus   the design is fed its own drive instead of the bus, so this file's
#               pull-downs become invisible. Every acknowledge must then read as
#               NACK and the checks MUST notice. If that run passed, the bus loop
#               would not be load-bearing and the normal run would prove nothing.
#
# The combined program is 34 words and needs a 48-word bank.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/i2ccomb
mkdir -p "$OUT"
# Clear stale per-run artifacts. Logs from an earlier configuration sitting in
# this directory once made a superseded failure look like a current result.
rm -f "$OUT"/*.log "$OUT"/*.vvp 2>/dev/null
FAILED=0

command -v iverilog.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/i2c_combined_test.sh"
  exit 1
}

# Icarus must run with the OSS CAD Suite off PATH; its lib directory shadows the
# MSYS2 runtime DLLs and vvp.exe then segfaults, which looks like a result.
sim() { ( export PATH="$IVERILOG_BIN:$MSYS_RUNTIME:/usr/bin"; "$@" ); }

ASM=tools/assembler/proto_asm.py
H=8                 # the program's period, of which SCL is low for four and high for three

build_images() {
  DIR="$OUT/img"
  rm -rf "$DIR"; mkdir -p "$DIR"
  # Bank discipline: bank 0 is ACTIVE at reset and the loader refuses writes to the
  # active bank, so images stage in bank 1 and are promoted by commit.
  # I2C configuration per the program header: width 8, MSB first, count 1,
  # first delay = period = H.
  python "$ASM" programs/i2c_combined1_proto.asm --out-dir "$DIR/i2c" --depth 48 --channel 0 --bank 1 --tag 0x700 --period "$H" --count 1 --width 8 --msb-first > "$DIR/gen.log" 2>&1 || return 1
  # The peer runs an ordinary UART TX program, so the I2C channel is never the only
  # thing executing.
  python "$ASM" programs/uart_tx_8n1_proto.asm --out-dir "$DIR/peer" --depth 48 --channel 1 --bank 1 --tag 0x701 --period 8 --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  return 0
}

# run_combo <latch>
run_combo() {
  LATCH="$1"
  TAG="l${LATCH}"
  VVP="$OUT/$TAG.vvp"
  DIR="$OUT/img"

  rm -f "$VVP"
  sim iverilog.exe -g2012 -s tb_claude_i2c_combined \
      -Ptb_claude_i2c_combined.DEPTH=48 \
      -Ptb_claude_i2c_combined.USE_LATCHES="$LATCH" \
      -Ptb_claude_i2c_combined.HALF="$H" \
      -o "$VVP" -c programmable-proto.f tests/tb_claude_i2c_combined.sv \
      > "$OUT/$TAG.build.log" 2>&1
  IVL_RC=$?
  if [ "$IVL_RC" -ne 0 ] || [ ! -s "$VVP" ]; then
    echo "  $TAG: TOOL-ERROR compile failed (exit $IVL_RC), see $OUT/$TAG.build.log"
    FAILED=1; return
  fi

  IMGS="+i2c=$DIR/i2c/image.mem +peer=$DIR/peer/image.mem"

  sim vvp.exe "$VVP" $IMGS > "$OUT/$TAG.normal.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.normal.log"
    FAILED=1; return
  fi
  if [ ! -s "$OUT/$TAG.normal.log" ]; then
    echo "  $TAG: TOOL-ERROR empty simulation output"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-i2c-combined:" "$OUT/$TAG.normal.log"; then
    NORMAL=pass
  elif grep -q "^FAIL" "$OUT/$TAG.normal.log"; then
    NORMAL=fail
  else
    echo "  $TAG: TOOL-ERROR no verdict in the normal run"
    FAILED=1; return
  fi

  sim vvp.exe "$VVP" +breakbus $IMGS > "$OUT/$TAG.negctl.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.negctl.log"
    FAILED=1; return
  fi
  if grep -q "^PASS claude-i2c-combined-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=detected
  elif grep -q "^FAIL claude-i2c-combined-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=MISSED
  else
    echo "  $TAG: TOOL-ERROR no verdict in the negative control run"
    FAILED=1; return
  fi

  EVID=$(grep "^  evidence:" "$OUT/$TAG.normal.log" | head -1 | sed 's/^  evidence: //')
  if [ "$NORMAL" = pass ] && [ "$NEGCTL" = detected ]; then
    echo "  LATCH=$LATCH: combined transfer contract holds; a broken bus IS detected"
    echo "      $EVID"
  else
    echo "  LATCH=$LATCH: contract=$NORMAL negative-control=$NEGCTL"
    [ "$NORMAL" = fail ] && grep "^FAIL" "$OUT/$TAG.normal.log" | head -4 | sed 's/^/        /'
    [ "$NEGCTL" = MISSED ] && echo "        breaking the resolved bus went undetected"
    FAILED=1
  fi
}

echo "independent I2C COMBINED write + repeated START + read on a resolved bus"
echo "  one initial START, one repeated START with no STOP between, the exact write"
echo "  prefix, the read address, one target byte NACKed by the controller, one final"
echo "  STOP, and two responses per transfer with none for control tokens."
echo

if ! build_images; then
  echo "  TOOL-ERROR image generation failed, see $OUT/img/gen.log"
  exit 1
fi

# Both storage technologies.
run_combo 0
run_combo 1

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS i2c-combined: 2 combinations satisfy the combined transfer contract, 2 broken-bus controls fired"
else
  echo "FAIL i2c-combined: at least one combination failed or one control missed"
  exit 1
fi
