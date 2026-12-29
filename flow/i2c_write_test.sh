#!/bin/sh
# Independent I2C host-paced WRITE transaction check on a RESOLVED open-drain bus.
#
# WHY: the I2C write handoff asks Claude to "decode write transactions from
# resolved SDA/SCL, including address/data NACK, host pacing, delayed STOP and
# partial response semantics. Do not use GPT sequencer model as the wire oracle."
#
# Four transactions cover the documented response paths: address ACK then a data
# byte then STOP, an address NACK that stops by itself, an immediate STOP token, and
# a data NACK that stops by itself.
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
# The write program is 32 words; this runs it in a 48-word bank.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/i2cwrite
mkdir -p "$OUT"
# Clear stale per-run artifacts. Logs from an earlier configuration sitting in
# this directory once made a superseded failure look like a current result.
rm -f "$OUT"/*.log "$OUT"/*.vvp 2>/dev/null
FAILED=0

command -v iverilog.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/i2c_write_test.sh"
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
  python "$ASM" programs/i2c_write_proto.asm --out-dir "$DIR/i2c" --depth 48 --channel 0 --bank 1 --tag 0x500 --period "$H" --count 1 --width 8 --msb-first > "$DIR/gen.log" 2>&1 || return 1
  # The peer runs an ordinary UART TX program, so the I2C channel is never the only
  # thing executing.
  python "$ASM" programs/uart_tx_8n1_proto.asm --out-dir "$DIR/peer" --depth 48 --channel 1 --bank 1 --tag 0x501 --period 8 --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  return 0
}

# run_combo <latch>
run_combo() {
  LATCH="$1"
  TAG="l${LATCH}"
  VVP="$OUT/$TAG.vvp"
  DIR="$OUT/img"

  rm -f "$VVP"
  sim iverilog.exe -g2012 -s tb_claude_i2c_write \
      -Ptb_claude_i2c_write.DEPTH=48 \
      -Ptb_claude_i2c_write.USE_LATCHES="$LATCH" \
      -Ptb_claude_i2c_write.HALF="$H" \
      -o "$VVP" -c programmable-proto.f tests/tb_claude_i2c_write.sv \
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
  if grep -q "^PASS claude-i2c-write:" "$OUT/$TAG.normal.log"; then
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
  if grep -q "^PASS claude-i2c-write-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=detected
  elif grep -q "^FAIL claude-i2c-write-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=MISSED
  else
    echo "  $TAG: TOOL-ERROR no verdict in the negative control run"
    FAILED=1; return
  fi

  EVID=$(grep "^  evidence:" "$OUT/$TAG.normal.log" | head -1 | sed 's/^  evidence: //')
  if [ "$NORMAL" = pass ] && [ "$NEGCTL" = detected ]; then
    echo "  LATCH=$LATCH: write transaction contract holds; a broken bus IS detected"
    echo "      $EVID"
  else
    echo "  LATCH=$LATCH: contract=$NORMAL negative-control=$NEGCTL"
    [ "$NORMAL" = fail ] && grep "^FAIL" "$OUT/$TAG.normal.log" | head -4 | sed 's/^/        /'
    [ "$NEGCTL" = MISSED ] && echo "        breaking the resolved bus went undetected"
    FAILED=1
  fi
}

echo "independent I2C host-paced WRITE on a resolved open-drain bus"
echo "  my own bus model and decoder; oracles are the bytes the host supplied and"
echo "  the acknowledge bit this file drove. Covers address NACK, data NACK, an"
echo "  immediate STOP token, and a broken-bus control that MUST be detected."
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
  echo "PASS i2c-write: 2 combinations satisfy the write contract, 2 broken-bus controls fired"
else
  echo "FAIL i2c-write: at least one combination failed or one control missed"
  exit 1
fi
