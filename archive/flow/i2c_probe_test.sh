#!/bin/sh
# Independent I2C write-address probe check on a RESOLVED open-drain bus.
#
# WHY: the I2C handoff asks Claude to "supply an independent resolved-bus decoder
# and verify stretching, response-before-STOP, reset recovery assumptions and STOP
# ownership through stored execution". This is that decoder, driven through the real
# loader, bank store and activation path into the programmable top.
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
#   +breakscl   a stretched run additionally hides ONLY the SCL hold, leaving the
#               acknowledge working. The broken-bus control alone can fail purely on
#               the acknowledge and say nothing about stretching, so this second,
#               SCL-specific control is what makes the stretching claim mean
#               something. The lead asked for exactly this.
#
# STRETCH is 80, not 6. At H=8 SCL is low for 38 clocks anyway, so a 6-clock hold expires before the controller releases
# SCL, so it stretches NOTHING: the earlier 6-clock runs reported forty holds and
# zero clocks held past the release. The bench now measures clocks held while the
# controller has let go, and fails if that is zero when stretching was requested.
# It is also longer than a whole 67-clock SCL cycle, so that with the hold hidden from the
# controller at least one of its clock pulses never reaches the wire.
#
# The probe program is 32 words; this runs it in a 48-word bank.
#
# Run from the repository root after: . flow/env.sh
set -u
OUT=build/claude/i2cprobe
mkdir -p "$OUT"
# Clear stale per-run artifacts. Logs from an earlier configuration sitting in
# this directory once made a superseded failure look like a current result.
rm -f "$OUT"/*.log "$OUT"/*.vvp 2>/dev/null
FAILED=0

command -v iverilog.exe >/dev/null 2>&1 || {
  echo "TOOL-ERROR: iverilog.exe is not on PATH. Source the toolchain first:"
  echo "  . flow/env.sh && bash flow/i2c_probe_test.sh"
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
  python "$ASM" programs/i2c_probe_proto.asm --out-dir "$DIR/i2c" --depth 48 --channel 0 --bank 1 --tag 0x400 --period "$H" --count 1 --width 8 --msb-first > "$DIR/gen.log" 2>&1 || return 1
  # The peer runs an ordinary UART TX program, so the I2C channel is never the only
  # thing executing.
  python "$ASM" programs/uart_tx_8n1_proto.asm --out-dir "$DIR/peer" --depth 48 --channel 1 --bank 1 --tag 0x401 --period 8 --count 10 >> "$DIR/gen.log" 2>&1 || return 1
  return 0
}

# run_combo <latch> <stretch>
run_combo() {
  LATCH="$1"; STRETCH="$2"
  TAG="l${LATCH}_s${STRETCH}"
  VVP="$OUT/$TAG.vvp"
  DIR="$OUT/img"

  rm -f "$VVP"
  sim iverilog.exe -g2012 -s tb_claude_i2c_probe \
      -Ptb_claude_i2c_probe.DEPTH=48 \
      -Ptb_claude_i2c_probe.USE_LATCHES="$LATCH" \
      -Ptb_claude_i2c_probe.HALF="$H" \
      -Ptb_claude_i2c_probe.PROBES=4 \
      -Ptb_claude_i2c_probe.STRETCH="$STRETCH" \
      -o "$VVP" -c programmable-proto.f tests/tb_claude_i2c_probe.sv \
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
  if grep -q "^PASS claude-i2c-probe:" "$OUT/$TAG.normal.log"; then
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
  if grep -q "^PASS claude-i2c-probe-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=detected
  elif grep -q "^FAIL claude-i2c-probe-negctl:" "$OUT/$TAG.negctl.log"; then
    NEGCTL=MISSED
  else
    echo "  $TAG: TOOL-ERROR no verdict in the negative control run"
    FAILED=1; return
  fi

  # Stretched runs get the SCL-specific control as well.
  SCLCTL=na
  if [ "$STRETCH" -gt 0 ]; then
    sim vvp.exe "$VVP" +breakscl $IMGS > "$OUT/$TAG.sclctl.log" 2>&1
  VVP_RC=$?
  if [ "$VVP_RC" -ne 0 ]; then
    echo "  $TAG: TOOL-ERROR simulator exited $VVP_RC, see $OUT/$TAG.sclctl.log"
    FAILED=1; return
  fi
    if grep -q "^PASS claude-i2c-probe-sclctl:" "$OUT/$TAG.sclctl.log"; then
      SCLCTL=detected
    elif grep -q "^FAIL claude-i2c-probe-sclctl:" "$OUT/$TAG.sclctl.log"; then
      SCLCTL=MISSED
    else
      echo "  $TAG: TOOL-ERROR no verdict in the SCL control run"
      FAILED=1; return
    fi
  fi

  EVID=$(grep "^  evidence:" "$OUT/$TAG.normal.log" | head -1 | sed 's/^  evidence: //')
  if [ "$NORMAL" = pass ] && [ "$NEGCTL" = detected ] && [ "$SCLCTL" != MISSED ]; then
    if [ "$STRETCH" -gt 0 ]; then
      echo "  LATCH=$LATCH stretch=$STRETCH: bus contract holds; broken bus AND hidden SCL hold both detected"
    else
      echo "  LATCH=$LATCH stretch=$STRETCH: bus contract holds; a broken bus IS detected"
    fi
    echo "      $EVID"
  else
    echo "  LATCH=$LATCH stretch=$STRETCH: contract=$NORMAL bus-control=$NEGCTL scl-control=$SCLCTL"
    [ "$NORMAL" = fail ] && grep "^FAIL" "$OUT/$TAG.normal.log" | head -4 | sed 's/^/        /'
    [ "$NEGCTL" = MISSED ] && echo "        breaking the resolved bus went undetected"
    [ "$SCLCTL" = MISSED ] && echo "        hiding only the SCL hold went undetected, so no stretching claim holds"
    FAILED=1
  fi
}

echo "independent I2C probe on a resolved open-drain bus (SDA and SCL pulled low or released)"
echo "  my own bus model and decoder; oracles are the host-accepted address byte and"
echo "  the acknowledge bit this file drove. Each combination also runs a broken-bus"
echo "  control that MUST be detected."
echo

if ! build_images; then
  echo "  TOOL-ERROR image generation failed, see $OUT/img/gen.log"
  exit 1
fi

# Both storage technologies, with and without target-driven clock stretching.
run_combo 0 0
run_combo 1 0
run_combo 0 80
run_combo 1 80

echo
if [ "$FAILED" -eq 0 ]; then
  echo "PASS i2c-probe: 4 combinations satisfy the bus contract; 4 broken-bus and 2 SCL-hold controls fired"
else
  echo "FAIL i2c-probe: at least one combination failed or one control missed"
  exit 1
fi
